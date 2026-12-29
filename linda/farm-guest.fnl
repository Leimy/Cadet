;; Private serial control (vsock on Apple). Station requests and results
;; go through the four guest network actors.
(local h (require :host))
(local p (require :host.probe))
(local relay (require :net.relay))
(local carrier (require :net.carrier))
(local stream (require :host.stream))
(local ticket -9)
(fn words [...] (string.pack (.. "<" (string.rep "I8" (select "#" ...))) ...))
(fn read [uart n]
  (assert (uart:ready 15000) "worker console stalled")
  (local a [(string.unpack (.. "<" (string.rep "I8" n)) (uart:read (* 8 n)))])
  (table.remove a) a)
(fn boot [uart cpus vz]
  (local [online hz] (read uart 2))
  (assert (= online cpus))
  (each [i name (ipairs [:nic :ipv4 :udp :service])]
    (local elf (p.read (.. (if vz "build/vz/" "build/net/initial/") "client-" name ".elf")))
    (local compressed (stream.compress elf))
    (uart:send (.. (words (length elf)) compressed))
    (p.same (read uart 1) [i]))
  (for [i 1 4]
    (uart:send (words ticket 0 i hz 0))
    (local sample (read uart 16))
    (assert (and (= ticket (. sample 2)) (< 0 (. sample (+ i 4))))))
  hz)
(fn network [uart wire link token framed ?observe]
  (local r (relay wire link token {: framed :observe ?observe :role :client :station true :resident true}))
  (fn delay [n cut]
    ;; Hold the actual Ethernet frame in the private NIC socket. Close
    ;; only this worker guest, leaving the relay available.
    (assert (wire:ready 5000))
    (uart:close)
    (cut)
    (r.pump wire)
    (assert (link:ready 5000))
    (local packet (assert (carrier.verified token :reply (link:recv 2048))))
    (local frame (assert (carrier.accept {:index n :parts {}} packet)))
    (carrier.record r.rx frame false)
    (local size (string.unpack ">I2" frame 39))
    (values (frame:sub 43 (+ 34 size)) 0 0 0))
  (fn receive [n start data]
    (local deadline (+ (h.now) 8000000000))
    (var sent nil)
    (while (= (. r.rx 1) n)
      (assert (< (h.now) deadline) (.. "no Station reply to " data))
      (each [_ fd (ipairs (h.poll [wire link] 250))]
        (when (= fd wire) (set sent (h.now)))
        (r.pump fd)))
    (local received (h.now))
    (var reply nil)
    (while (not reply)
      (assert (< (h.now) deadline) "guest did not collect UDP reply")
      (uart:send (words ticket n 0 0 -1))
      (when (= (+ n 1) (. (read uart 16) 13))
        (local [size] (read uart 1))
        (assert (<= 38 size 1472))
        (set reply (string.sub (uart:read (* 8 (// (+ size 7) 8))) 1 size))))
    (values reply (- sent start) (- received sent) (- (h.now) received)))
  (fn request [data ?cut]
    (local start (h.now))
    (local n (. r.tx 1))
    (uart:send (.. (words ticket n 0 0 (+ 131073 (length data))) data))
    (local sample (read uart 16))
    (assert (= (. sample 13) n))
    (for [i 5 8] (assert (> (. sample i) 0) "network budget exhausted"))
    (if ?cut (delay n ?cut) (receive n start data)))
  (fn crash [prefetch]
    ;; The peer sends two takes, a finish, optionally another take,
    ;; then its first half. Let the guest receive all five/four replies.
    (local target (+ (. r.tx 1) (if prefetch 5 4)))
    (while (< (. r.rx 1) target)
      (local inputs (h.poll [wire link] 10000))
      (assert (> (length inputs) 0) "peer did not reach split publication")
      (each [_ fd (ipairs inputs)] (r.pump fd)))
    (assert (= target (. r.tx 1)))
    (local reply (delay target (fn []
      (when prefetch (os.exit 0))
      (stream.output {:state :lost})
      (assert (= "deliver" (io.read :l))))))
    (var rows 0)
    (each [status (string.gmatch (reply:sub 38) "[^;]+")]
      (assert (= status :closed) status)
      (set rows (+ rows 1)))
    (assert (= 16 rows))
    (stream.output {:state :fenced : rows}))
  (values request r crash))

(fn wave [uart hz indices ?during]
  (local n (length indices))
  (local begin (h.now))
  (uart:send (.. (words 1 n 0 0 0) (string.char (table.unpack indices))))
  (p.same (read uart 1) [n])
  (local from (h.now))
  (when ?during (?during))
  (local to (h.now))
  (uart:send (words 2 0 0 0 0))
  (local row (read uart (+ 4 (* n 2))))
  (local received (h.now))
  (local joining (table.remove row))
  (local dispatched (table.remove row))
  (local elapsed (table.remove row))
  (assert (<= 0 dispatched joining elapsed))
  (local base (table.remove row))
  (local result [])
  (var (latest earliest charged) (values 0 32768 0))
  (for [i 1 n]
    (local v (. row (- (* 2 i) 1)))
    (local ticks (. row (* 2 i)))
    (local cpu (band 63 (rshift v 27)))
    (local first (% (- (rshift v 33) base) 32768))
    (local last (% (- (rshift v 48) base) 32768))
    (assert (and (= cpu (+ i 1)) (< first last) (< 0 ticks hz)))
    (set latest (math.max latest first))
    (set earliest (math.min earliest last))
    (set charged (+ charged ticks))
    (table.insert result (band v 0x7ffffff)))
  (assert (and (= 0 (% hz 10000)) (<= earliest (+ 1 (/ elapsed (/ hz 10000))))))
  ;; Intersect the host's communication window with the conservative
  ;; interval in which all children were inside their numerical routines.
  (local left (math.max from (+ (- received (* 1e9 (/ elapsed hz))) (* 1e5 (+ latest 1)))))
  (local right (math.min to (+ begin (* 1e5 (- earliest 1)))))
  (values result (/ elapsed hz) (/ charged hz) latest earliest (math.max 0 (- right left))))
;; One start and one report per timed run. The Mac pumps Ethernet frames
;; without interpreting the ticket payload or sending any wave commands.
(fn resident [uart r hz cfg crash]
  (local fault (if (and cfg.loss (= cfg.name :peer)) (if cfg.disconnect 2 1) 0))
  (fn run [op]
    (local old (. r.tx 1))
    (if (= op 3)
        (let [elf (p.read (if cfg.resume "build/vz/reconcile.elf"
                              cfg.vz "build/vz/policy-entry.elf" "build/linda/farm/policy-entry.elf"))]
          (local durable (and cfg.image (not cfg.volatile) cfg.projection))
          (local extra (if durable (let [entry (p.read "build/vz/sql/projection-entry.elf")]
                                      (.. cfg.projection (string.pack "<I2" (length entry)) (stream.compress entry))) ""))
          (uart:send (.. (words 3 cfg.width cfg.total (length elf)
                                 (if durable (if cfg.resume 5 4) cfg.image 3 fault))
                         (stream.compress elf) cfg.space extra)))
        (uart:send (words op 0 0 0 0)))
    (if (and (= op 4) (> fault 0))
        (do (crash cfg.disconnect) :lost)
        (do
          (r.await uart 60000)
          (local [status] (read uart 1))
          (when (= status -1) (error (.. "policy actor stopped " (. (read uart 1) 1) " in phase " op " after " (. r.tx 1) " requests")))
          (assert (= status (if (= op 3) 1 (+ op 1))) (.. "bad phase " status))
          (local [span requests waiting policy tiles waves peak charge overlap first last] (read uart 11))
          (assert (= (+ old requests) (. r.tx 1) (. r.rx 1)))
          (when (> op 3)
            (assert (and (or cfg.image (and (= peak cfg.width) (< 0 first last span))) (<= waiting span))
                  (string.format "peak %d/%d, first wave %d..%d, elapsed %d" peak cfg.width first last span))
            (assert (if (= op 5) (= requests 0) (or cfg.resume (> requests 0)))))
          (local n (if (= op 4) (. (read uart 1) 1) 0))
          (assert (<= 0 n 240))
          (local reclaimed (if (> n 0) (read uart n) []))
          (local trace [])
          (local spans [])
          (local packed (if (and cfg.image (= op 4)) (. (read uart 1) 1) 0))
          (local batches (% packed 256))
          (local merges (band 255 (rshift packed 8)))
          (local stored (band 255 (rshift packed 16)))
          (local duplicates (band 255 (rshift packed 24)))
          (local fenced (band 255 (rshift packed 32)))
          (local retried (rshift packed 56))
          (when (and cfg.resume (= op 4))
            (assert (and (= 0 tiles waves charge n) (= (+ 1 batches retried) requests)
                         (<= retried 32) (= 1 (band 255 (rshift packed 48)))
                         (<= 0 merges batches (+ stored duplicates fenced) 240)
                         (= (band 255 (rshift packed 40)) (+ stored duplicates fenced)))
                    "unexpected work during projection replay"))
          (when (and cfg.image (= op 4) (not cfg.resume))
            (assert (= tiles (+ stored duplicates fenced))))
          (assert (<= 0 merges batches (if cfg.resume 240 tiles)))
          (when (and cfg.image (= op 4) (> tiles 0))
            (assert (<= tiles 240))
            (each [_ v (ipairs (read uart tiles))]
              (local lane (band 63 (rshift v 8)))
              (local start (band 0x1ffffff (rshift v 14)))
              (local finish (rshift v 39))
              (assert (and (<= 1 lane cfg.width) (<= start finish) (<= finish (+ 1 (* 10000 (/ span hz))))))
              (table.insert trace [(band v 255) lane start finish])))
          (when (and cfg.image (= op 4))
            (local m (. (read uart 1) 1))
            (assert (<= 0 m batches))
            (when (> m 0)
              (each [_ v (ipairs (read uart m))]
                (table.insert spans [(rshift v 50) (band 0x1ffffff v) (band 0x1ffffff (rshift v 25))]))))
          {:state :done :engine (when cfg.resume :spark) : retried : stored : duplicates : fenced :projection (and cfg.image (not cfg.volatile) cfg.projection) : merges : spans : batches : trace : tiles : waves : peak : requests :moves n : reclaimed
           :time (/ span hz) :waiting (/ waiting hz) :policy (/ policy hz)
           :charge (/ charge hz) :common (/ overlap hz) :first (/ first hz) :last (/ last hz)})))
  (fn sums []
    (uart:send (words 6 0 0 0 0))
    (local [n] (read uart 1))
    (assert (<= 1 n 240))
    (read uart n))
  {: run : sums})
(fn qemu [cfg cpus inherited]
  (local args (p.qemu :hvf true cpus))
  (tset args 3 "virt,gic-version=3,highmem=off,iommu=smmuv3")
  (p.extend args ["-serial" :stdio "-netdev" (.. "socket,id=link,fd=" (inherited:fd))
                  "-device" "virtio-net-pci,addr=1.0,netdev=link,mac=02:00:00:00:00:01,disable-legacy=on,vectors=0,iommu_platform=on"
                  "-kernel" "build/native/initial/kernel.img" "-device" "loader,file=build/linda/farm/farm.elf"])
  (when cfg.resident (p.extend args ["-device" "loader,file=build/linda/farm/policy.elf"]))
  (each [i value (ipairs [3 47 4 0 3 16])]
    (p.extend args ["-device" (string.format "loader,addr=%#x,data=%d,data-len=8" (+ 0x400a0000 (* 8 (- i 1))) value)]))
  args)
(fn guest [cfg link token run]
  (local cpus (math.max 4 (+ cfg.width 2)))
  (when (and cfg.vz cfg.projections)
    (local id (or cfg.projection (stream.hex (h.key))))
    (assert (and (= (length id) 32) (id:match "^%x+$")))
    (local root (.. cfg.projections "/" id))
    (if cfg.resume (assert (= :file (h.info (.. root "/shared.raw"))))
        (do (p.run ["mkdir" "-p" cfg.projections]) (p.run ["mkdir" root])))
    (set cfg.projection id)
    (set cfg.disk-root root))
  (fn boot-worker []
    (local (wire inherited) (h.pair))
    (when cfg.disk-root (set cfg.volume ((require :net.shared) cfg.disk-root false)))
    (local args (if cfg.vz
                    ["build/vz/machine" (tostring cpus) "build/vz/farm.img" "-" (or cfg.volume "-") (tostring (inherited:fd))]
                    (qemu cfg cpus inherited)))
    (with-open [conn wire pass inherited uart (h.spawn args inherited)]
      (pass:close)
      (local hz (boot uart cpus cfg.vz))
      ;; The resident peer parks here after boot, before accepting a Space.
      (local route (if cfg.accept (cfg.accept (uart:pid)) token))
      (local outcome
        (when route
          (local (request r crash) (network uart conn (or cfg.socket link) route cfg.framed cfg.observe))
          (run request (fn [indices ?during] (wave uart hz indices ?during))
               (and cfg.resident (resident uart r hz cfg crash)))))
      (when (not= :lost outcome)
        (uart:send (words 0 0 0 0 0))
        (read uart 40)
        (assert (= 0 (uart:wait 10))))))
  (if cfg.disk-root
      (with-open [lock (h.lock (.. cfg.disk-root "/running.lock"))] (boot-worker))
      (boot-worker))
  ;; A prebooted checksum worker or an unused standby never opened its disk.
  (when (and cfg.accept cfg.disk-root (or (not cfg.image) cfg.volatile) (not cfg.resume))
    (assert (os.remove cfg.volume))
    (assert (os.remove (.. cfg.disk-root "/shared.provisioned")))
    (assert (os.remove (.. cfg.disk-root "/running.lock")))
    (assert (os.remove cfg.disk-root))))
guest
