;; One event loop per guest. Poll the NIC while waiting for commands or receipts.
(local h (require :host))
(local s (require :host.stream))
(local c (require :net.carrier))
(local eth (require :net.frame))
(local p (require :host.probe))
(fn relay [wire link token opts]
  (local incoming (c.assembly))
  (local r {:tx (if opts.station [0 0] []) :rx (if opts.station [0 0] []) :drop-at (and opts.drop 3)})
  (fn record [frame outgoing]
    (local trace (if outgoing r.tx r.rx))
    (local request (= outgoing (= opts.role :client)))
    (if opts.station (c.record trace frame request)
        (do (table.insert trace (eth.observe frame request (length trace) false)) (- (length trace) 1))))
  (fn send []
    (local prefix (wire:recv 4))
    (if (= prefix "") (set r.closed true)
        (let [n (string.unpack ">I4" (if (= (length prefix) 4) prefix (.. prefix (wire:read (- 4 (length prefix))))))]
          (assert (<= 60 n 1514))
          (local frame (wire:read n))
          (when opts.observe (opts.observe frame))
          (local index (record frame true))
          (each [_ packet (ipairs (if opts.station (c.pieces index frame) [frame]))]
            (c.put link opts.framed (if opts.resident (c.signed token :request packet) (.. token packet)))))))
  (fn receive []
    (local packet (c.get link opts.framed))
    (local bytes (if opts.resident (c.verified token :reply packet)
                     (= token (packet:sub 1 (length token))) (packet:sub (+ 1 (length token)))))
    (local frame (and bytes (if opts.station (c.accept incoming bytes) bytes)))
    (when frame
      (local index (record frame false))
      (if (= (+ index 1) r.drop-at) (set r.discarded true)
          (wire:send (string.pack ">s4" frame)))))
  (fn r.pump [fd] (if (= fd wire) (send) (= fd link) (receive)))
  (fn r.await [endpoint ?timeout]
    (local end-time (and ?timeout (+ (h.now) (* 1000000 ?timeout))))
    (var done false)
    (while (not done)
      (local left (if end-time (// (- end-time (h.now)) 1000000) -1))
      (when end-time (assert (> left 0) "receiver timed out"))
      (local inputs (if r.closed [] [wire link]))
      (when endpoint (table.insert inputs endpoint))
      (each [_ fd (ipairs (h.poll inputs left))]
        (if (= fd wire) (send) (= fd link) (receive) (set done true)))
      (when (and (not endpoint) r.discarded) (set done true))))
  (fn r.step [child command]
    (when (and (= command :discarded) (not r.discarded)) (r.await nil 5000))
    (when (not= command :ready) (child:send (.. command "\n")))
    (r.await child 20000)
    {:result (s.line child) :tx r.tx :rx r.rx})
  r)
relay
