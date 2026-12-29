;; Private farm Station. The Mac loads user programs and relays frames.
;; The guest owns the disks, the ticket guard and all grant decisions.
(local h (require :host))
(local p (require :host.probe))
(local stream (require :host.stream))
(fn words [...] (string.pack (.. "<" (string.rep "I8" (select "#" ...))) ...))
(fn row [...] (table.concat [...] "\t"))
(fn owner [_ cfg use]
  (local peer (os.getenv :CADET_PINNED_WORKER))
  (local pin (when peer
               (local channel (require :linda.channel))
               (channel.key (channel.pin peer))))
  (local (wire inherited) (h.pair))
  (local args [(if peer "build/vz/identity-machine" "build/vz/machine") (tostring cfg.cpus) "build/vz/station.img"
               cfg.env.CADET_STATION_VOLUME cfg.env.CADET_STATION_BOOK (tostring (inherited:fd))])
  (when pin
    (local disk (.. (os.getenv :HOME) "/.cadet-worker/runtime/identity.raw"))
    (local (kind size private) (h.info disk))
    (assert (and (= kind :file) (= size 1048576) private) "Missing private Station identity Space")
    (table.insert args disk)
    (table.insert args :open))
  (with-open [link wire pass inherited vm (h.spawn args pass)]
    (pass:close)
    (fn read [n]
      (assert (vm:ready 15000) "Station console timed out")
      (local fields [(string.unpack (.. "<" (string.rep "I8" n)) (vm:read (* n 8)))])
      (table.remove fields)
      fields)
    (local [magic cpus hz] (read 3))
    (assert (and (= magic (tonumber "43414445544e08" 16)) (= cpus (tonumber cfg.cpus)) (> hz 0)) (row magic cpus hz cfg.cpus))
    (local boot (band math.maxinteger (string.unpack "<I8" (h.key))))
    (vm:send (.. (words -3) (h.key)))
    (each [i name (ipairs [:nic :ipv4 :udp "sql/station" "sql/book-entry"])]
      (local elf (p.read (.. "build/vz/" name ".elf")))
      (assert (<= 1 (length elf) 65536))
      (when (and pin (= name :udp)) (vm:send (words 0)))
      (vm:send (.. (words (length elf)) (stream.compress elf)))
      (when (and pin (= name :udp))
        (p.same (read 1) [(tonumber "4341444554494431" 16)])
        (vm:send (.. pin (words 0))))
      (when (< i 5) (p.same (read 1) [i])))
    (vm:send (words (if (os.getenv :CADET_TEST_FARM) 2 0)))
    (p.same (read 4) [(tonumber "43414445544e02" 16) 0x43414445540f hz 183])
    (var frames 0)
    (fn mailbox [op]
      (vm:send (words -9 0 0 op 262144))
      (local [n] (read 1))
      (assert (<= 0 n 256))
      (if (> n 0) (string.sub (vm:read (* 8 (// (+ 7 n) 8))) 1 n) ""))
    (fn sample [want]
      (vm:send (words -9 want 0 0 0))
      (local r (read (+ 22 cpus)))
      (assert (and (= (. r 1) 0) (= (. r 2) -9) (= (. r 12) cpus) (<= frames (. r 13) (. r 14))))
      (set frames (. r 13))
      (for [i 1 4]
        (local j (+ 14 cpus (* 2 i)))
        (assert (and (> (. r (- j 1)) 0) (>= (. r j) (. r (+ i 4))))))
      r)
    (fn control [action]
      (if (= action :ready) (row :ready boot (vm:pid) cpus)
          (= action :volume) (mailbox 0)
          (= action :book)
          (let [bytes (mailbox 1)]
            (assert (= (length bytes) 184))
            (table.concat [(string.unpack (string.rep "<I8" 23) bytes)] " " 1 23))
          (= action :finish)
          (do
            (local last (sample 0))
            (vm:send (words 0 0 0 0 0))
            (local receipt (read 41))
            ;; Each final grant is partitioned into spent and returned ticks.
            (for [i 0 3]
              (local base (* i 10))
              (assert (= (. receipt (+ base 1)) (+ i 1)))
              (assert (= (. last (+ 16 cpus (* i 2))) (+ (. receipt (+ base 5)) (. receipt (+ base 6))))))
            (assert (and (> (. receipt 41) 1) (= 0 (vm:wait 10))))
            (row :closed boot (. last 14) frames))
          ;; The console sleeps on vsock. After admitting a whole request,
          ;; wait on the guest NIC interrupt and collect its TX completion.
          (= action :delivered) (sample (+ frames 1))
          (do
            (local op (. {:refuel 2 :refuel-interface 3 :refuel-service 4} action))
            (when op (mailbox op))
            (local r (sample 0))
            (if (= action :sample) (row :sample boot (. r 14) frames (. r 4) (- (. r (+ 22 cpus)) (. r 8)))
                (row :report boot (. r 14) frames (. r 4) hz (. r 5) (. r 6) (. r 7) (. r 8))))))
    (use link control)))
owner
