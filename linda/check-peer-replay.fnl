;; Cut the render connection at the first committed proposal. The fault
;; lives here in a disposable client, never in the paired worker service.
(local api (require :linda.projections))
(local channel (require :linda.channel))
(local carrier (require :net.carrier))
(local h (require :host))
(local s (require :host.stream))
(local temp (require :host.temporary))
(local host (assert (. arg 1) "supply a paired worker host"))
(h.private)

(fn interrupt [root space]
  (var (proposal pid) (values nil nil))
  (channel.connect host :paint
    (fn [fd c hello]
      (set pid hello.pid)
      (with-open [owner (h.socket (.. root "/control"))
                  wire (h.tcp host channel.port)
                  link (h.udp "127.0.0.1")]
        ;; Forward the original authenticated paint frames unchanged until
        ;; the first merge. Withhold its final fragment and close the stream.
        (s.send owner {:action :attach :server "127.0.0.1" :client "127.0.0.1"
                       :port (link:port) :datagram true :workerKey (s.hex c.token)})
        (local route (h.json (s.line owner)))
        (link:connect "127.0.0.1" route.port)
        (assert (and (link:ready 3000) (= :open (carrier.verified c.token :reply (link:recv)))))
        (c.send {: space})
        (local assembly (carrier.assembly))
        (while (not proposal)
          (local inputs (h.poll [wire link fd] 15000))
          (assert (> (length inputs) 0) "no committed merge from worker")
          (each [_ input (ipairs inputs)]
            (if (= input fd)
                (do (assert (= :ready (. (c.receive 3000) :state))) (c.send {:action :go}))
                (= input link) (carrier.put wire true (link:recv 2048))
                (let [packet (carrier.get wire true)
                      body (assert (carrier.verified c.token :request packet))
                      frame (and (not= body :hello) (carrier.accept assembly body))]
                  (if (and frame (= (frame:sub 80 85) "merge "))
                      (set proposal (frame:sub 80))
                      (link:send packet))))))
        (s.send owner {:action :detach})
        (assert (= :detached (. (h.json (s.line owner)) :status))))))
  (local (child key base) (proposal:match "^merge %x+ (%x+) peer %d+ %d+ %a+ (%d+),(%d+),peer"))
  (assert child proposal)
  {: pid : child : key : base})

(fn test [root]
  (local lost
    (api.station root
      (fn [state _ read status path]
        (read (fn [rpc]
          (for [i 1 240]
            (assert (= (.. "stored " i)
                       (rpc (.. "commit " state.space " " (- i 1) " " (- i 1) " tuple-" i
                                " 0-0 seed-" i " srect_i" (- i 1))))))
          (assert (= "stored 241" (rpc (.. "commit " state.space " 240 240 image 0-0 layout mandelbrot_640_480_32_40_row_ocean62"))))))
        (local job (interrupt path state.space))
        (set job.cursor (+ 1 (. (status) :cursor)))
        (read (fn [rpc]
          (assert (= (.. "stored " job.cursor)
                     (rpc (.. "batch " state.space " move " job.key "," job.base ",peer,local"))))))
        job)))
  (assert (= lost.child (. (api.children root) :peer)))
  (local first (api.remote host root))
  (assert (and (= first.projection lost.child) (not= lost.pid first.pid)
               (= first.before lost.cursor) (> first.stored 0) (= first.duplicates 0)
               (= first.fenced 1) (> first.requests 0) (= first.rendered 0)))
  (local retry (api.remote host root))
  (assert (and (not= retry.pid first.pid) (= retry.stored retry.rendered 0)
               (= retry.duplicates first.stored) (= retry.fenced 1)
               (= first.after retry.before retry.after)))
  (assert (not (h.info (.. root "/projections"))))
  (print "PASS remote crash, new guests, UDP recovery, displaced ticket and stable retry"
         lost.child lost.pid first.pid retry.pid first.stored first.fenced first.before first.after retry.after))
(temp test)
