;; Explicit maintenance operation on an idle, paired Preview 6 worker.
;; SSH only handles bundle deployment. The worker protocol has no update verb.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local bundle (require :net.bundle))
(local channel (require :linda.channel))
(local preview "2a576a777553be0c46fba439639d0f348b6e975c7da5b46bf526597aee4c250b")

(fn candidate []
  (local audit (p.run ["sh" "-ec" ". ./env.sh; kernel/initial/check-link.sh build/vz/kernel"]))
  (p.printf "%s" audit)
  ;; Reproduce only the kernel block of mac/pack.lua from the audited ELF.
  (local kernel (p.read "build/vz/kernel.img"))
  ((require :host.temporary)
    (fn [dir]
      (p.run ["sh" "-ec" ". ./env.sh; aarch64-elf-objcopy -O binary build/vz/kernel.elf \"$1\"" "roll" (.. dir "/kernel")])
      (assert (= kernel (p.read (.. dir "/kernel"))) "stale kernel.img")))
  (assert (<= 64 (length kernel) 0x20000))
  (local block (.. (kernel:sub 1 16) (string.pack "<I8" 0x1200000) (kernel:sub 25)
                   (string.rep "\0" (- 0x20000 (length kernel)))))
  (with-open [img (assert (io.open "build/vz/paired.img" :rb))]
    (assert (= block (img:read 0x20000)) "rebuild mac/board.sh before upgrading"))
  block)

(fn rollout [host]
  (fn hello [] (channel.connect host :status (fn [_ _ row] row)))
  (local original (hello))
  (local block (candidate))
  (local digest (string.match (p.run ["shasum" "-a" "256"] 10 nil block) "^%x+"))
  (assert (and (= 64 (length digest)) (not= digest preview)))
  (local id (s.hex (h.key)))
  (local script (string.gsub (p.read "mac/roll-station.sh") "'" "'\\''"))
  (fn remote [action ?pid ?input]
    (when ?pid (assert (and (math.tointeger ?pid) (> ?pid 1))))
    (local cmd (string.format "exec /bin/sh -c '%s' roll %s %s %s %s %d"
                              script action id preview digest (or ?pid 0)))
    (p.run (bundle.ssh host cmd) 45 nil ?input))
  (fn ready [updated]
    (local deadline (+ (h.now) 30000000000))
    (var (ok row) (pcall hello))
    (while (and (not ok) (< (h.now) deadline))
      (h.poll [] 300)
      (set (ok row) (pcall hello)))
    (assert ok row)
    (assert (and (= original.station row.station) (= row.workers 32) (= row.cpus 34)
                 (or (not updated) (not= row.instance original.instance))) "unexpected Station on rejoin")
    row)
  (p.printf "Staging %s on %s, backup ~/.cadet-worker/upgrade-%s/previous.app" digest host id)
  (remote :prepare nil block)
  (fn down []
    (local idle (hello))
    (assert (= original.instance idle.instance) "worker changed during rehearsal")
    (remote :replace idle.pid)
    (assert (not (pcall hello)) "expected Station offline"))
  (fn up [] (remote :start))
  (fn verify []
    (local row (ready true))
    (remote :verify row.pid)
    (p.printf "PASS new instance %s, same Station %s, %d CPUs, kernel %s, unchanged actors and VM helper"
              row.instance row.station row.cpus digest))
  (fn restore []
    (p.printf "Checking rollback on %s" host)
    (remote :restore)
    (ready false))
  {: down : up : verify : restore})
rollout
