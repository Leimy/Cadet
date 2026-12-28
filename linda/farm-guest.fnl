;; One native worker guest. UART is the private control plane, all Station
;; requests and results go through its four ordinary network actors.
(local h (require :host))
(local p (require :host.probe))
(local relay (require :net.relay))
(local ticket -9)
(fn words [...] (string.pack (.. "<" (string.rep "I8" (select "#" ...))) ...))
(fn read [uart n]
  (assert (uart:ready 15000) "worker UART stalled")
  (local a [(string.unpack (.. "<" (string.rep "I8" n)) (uart:read (* 8 n)))])
  (table.remove a) a)
(fn boot [uart cpus]
  (local [online hz] (read uart 2))
  (assert (= online cpus))
  (each [i name (ipairs [:nic :ipv4 :udp :service])]
    (local elf (p.read (.. "build/net/initial/client-" name ".elf")))
    (local compressed (elf:gsub "%z+" (fn [zeros]
      (local n (length zeros))
      (.. (string.rep "\0\xff" (// n 255)) (if (= 0 (% n 255)) "" (string.char 0 (% n 255)))))))
    (uart:send (.. (words (length elf)) compressed))
    (p.same (read uart 1) [i]))
  (for [i 1 4]
    (uart:send (words ticket 0 i hz 0))
    (local sample (read uart 16))
    (assert (and (= ticket (. sample 2)) (< 0 (. sample (+ i 4))))))
  hz)
(fn network [uart wire link token]
  (local r (relay wire link token {:role :client :station true :resident true}))
  (fn request [data]
    (local start (h.now))
    (local n (. r.tx 1))
    (uart:send (.. (words ticket n 0 0 (+ 131073 (length data))) data))
    (local sample (read uart 16))
    (assert (= (. sample 13) n))
    (for [i 5 8] (assert (> (. sample i) 0) "network budget exhausted"))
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
  request)

(fn wave [uart hz indices]
  (local n (length indices))
  (uart:send (.. (words 1 n 0 0 0) (string.char (table.unpack indices))))
  (local row (read uart (+ 2 (* n 2))))
  (local elapsed (table.remove row))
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
  (values result (/ elapsed hz) (/ charged hz) latest earliest))
(fn guest [width link token run]
  (local cpus (math.max 4 (+ width 2)))
  (local (wire inherited) (h.pair))
  (local args (p.qemu :hvf true cpus))
  (tset args 3 "virt,gic-version=3,highmem=off,iommu=smmuv3")
  (p.extend args ["-serial" :stdio "-netdev" (.. "socket,id=link,fd=" (inherited:fd))
                  "-device" "virtio-net-pci,addr=1.0,netdev=link,mac=02:00:00:00:00:01,disable-legacy=on,vectors=0,iommu_platform=on"
                  "-kernel" "build/native/initial/kernel.img" "-device" "loader,file=build/linda/farm/farm.elf"])
  (each [i value (ipairs [3 47 4 0 3 16])]
    (p.extend args ["-device" (string.format "loader,addr=%#x,data=%d,data-len=8" (+ 0x400a0000 (* 8 (- i 1))) value)]))
  (with-open [conn wire pass inherited uart (h.spawn args inherited)]
    (pass:close)
    (local hz (boot uart cpus))
    (run (network uart conn link token) (fn [indices] (wave uart hz indices)))
    (uart:send (words 0 0 0 0 0))
    (read uart 40)
    (assert (= 0 (uart:wait 10)))))
guest
