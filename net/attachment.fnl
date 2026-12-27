;; Desktop relay in a separate process. Its control pipe can only observe
;; counters and issue test operations. Ethernet frames use an inherited fd.
(local h (require :host))
(local s (require :host.stream))
(local c (require :net.carrier))
(local relay (require :net.relay))
(local bundle (require :net.bundle))
(local opts (h.json (assert (. arg 1))))
(local resident opts.resident)
(local wire (h.inherited opts.fd))
(io.stdin:setvbuf :no)
(fn connect []
  (if (not resident) (bundle.deploy {:host opts.host :initial true :station true :portable opts.portable :accel opts.accel})
      (and opts.root opts.host) (h.spawn (bundle.isolated opts :attach))
      opts.root (h.spawn ["env" "-u" "SSH_CONNECTION" "build/policy/host-fnl" "net/resident.fnl" :attach "--root" opts.root])
      (h.spawn (bundle.ssh opts.host "cd \"$HOME/.cadet-station/runtime\" && build/policy/host-fnl net/resident.fnl attach"))))
(fn handshake [proc link dst port]
  (if resident
      (do
        (proc:send (.. (link:port) "\n"))
        (local route (h.json (s.line proc)))
        (assert route.port "no free Station routes")
        (link:connect dst route.port)
        (local token (s.unhex route.token))
        (var ready false)
        (for [i 1 3 &until ready]
          (link:send (c.signed token :request :hello))
          (set ready (and (link:ready 1000) (= :ready (c.verified token :reply (link:recv 128))))))
        (assert ready "no UDP path to the Station")
        (values token route))
      (do
        (link:connect dst port)
        (local token (h.key))
        (s.send proc [(link:port) (s.hex token) false opts.cpus true :station])
        (values token (h.json (s.line proc))))))
(with-open [proc (connect)]
  (local [src dst port] (h.json (s.line proc)))
  (assert dst "Station offline. Start it with ./fnl net/stationctl.fnl")
  (with-open [link (h.udp src)]
    (local (token route) (handshake proc link dst port))
    (local r (relay wire link token {:role :client :station true : resident}))
    (s.output route)
    (var running true)
    (var heartbeat (+ (h.now) 30000000000))
    (while running
      (local fds (if r.closed [0] [wire link 0]))
      (local delay (if resident (math.max 0 (// (- heartbeat (h.now)) 1000000)) -1))
      (each [_ fd (ipairs (h.poll fds delay))]
        (if (not= fd 0) (r.pump fd)
            (let [cmd (io.read :l)]
              (if (not cmd) (set running false)
                  (= cmd :counts) (s.output {:tx r.tx :rx r.rx :discarded (or r.discarded false)})
                  (cmd:match "^drop %d+$") (do (set r.drop-at (tonumber (cmd:sub 6))) (set r.discarded false) (s.output {:ok true}))
                  (do
                    (assert (or (= cmd :sample) (= cmd (if resident :detach :finish))))
                    (proc:send (.. cmd "\n"))
                    (s.output (h.json (s.line proc)))
                    (set running (= cmd :sample)))))))
      (when (and running resident (>= (h.now) heartbeat))
        (proc:send "alive\n") (set heartbeat (+ (h.now) 30000000000)))))
  (s.stop proc))
