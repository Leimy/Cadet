;; One prebooted worker guest, one paired desktop, one job at a time.
;; No command, executable, route address or budget comes from the client.
(local h (require :host))
(local s (require :host.stream))
(local p (require :host.probe))
(local api (require :linda.channel))
(local carrier (require :net.carrier))
(local guest (require :linda.farm-guest))
(local delivery (require :linda.delivery))
(h.private)
(local [_ _ address] (s.words (assert (os.getenv :SSH_CONNECTION) "use the foreground SSH session")))
(local secret (api.key "pair"))
(local station (s.hex (h.key)))
;; Foreground session only. Closing the terminal or typing Return retires
;; the standby. An active transfer can finish before the next accept.
(fn stop [] (> (length (h.poll [0] 0)) 0))
(fn serve [listener]
  (local cfg {:projections "../projections" :vz true :framed true :resident true :name :peer :width 32 :total 40})
  (var (owner channel link replay pid-used) (values nil nil nil nil nil))
  (local id delivery.id)
  (var tracking false)
  (fn offer [fd pid]
    (local c (api.channel fd secret true))
    (local request (c.receive 4000))
    (local action request.action)
    (assert (or (= action :status) (= action :paint) (= action :sum) (= action :merge)))
    (local (here client) (h.addresses fd))
    (local recovery (= action :merge))
    (when recovery (set link (h.udp here)))
    ;; A reconnect is scoped to one pair of IDs. Never enumerate the
    ;; other projections or trust a client-supplied disk path.
    (var publication nil)
    (when (and (= action :status) request.projection)
      (assert (and (id request.space) (id request.projection)))
      (set publication (or (delivery.offer (.. cfg.projections "/" request.projection) request) :missing)))
    (c.send {:state :available :rejoinVersion 2 : publication :paintVersion 7 :mergeVersion 2 :rays 4 : station : pid
             :workers 32 :cpus 34 :port (when recovery (link:port))})
    (when (not= action :status)
      (when (not recovery)
        (assert (listener:ready 5000))
        (set link (listener:accept))
        (local [_ source] [(h.addresses link)])
        (assert (= client source)))
      (local job (c.receive 5000))
      (assert (id job.space))
      (set tracking (= true job.track))
      (when tracking (assert (or recovery (and (= action :paint) (not job.volatile)))))
      (if recovery
          (do
            ;; Only a saved child of this service, never a supplied path.
            ;; Its SQLite actor independently checks the parent and pool.
            (assert (and (id job.projection) (not= job.projection job.space)
                         (math.tointeger job.port) (<= 1024 job.port 65535)))
            (local dir (.. cfg.projections "/" job.projection))
            (local (kind _ private) (h.info dir))
            (local (file size) (h.info (.. dir "/shared.raw")))
            (when (not (and (= kind :dir) private (= file :file) (= size 1048576)))
              (c.send {:state :missing})
              (error "unknown projection"))
            (when tracking (assert (delivery.offer dir job) "no matching delivery"))
            (link:connect client job.port)
            (when (not (and (link:ready 3000)
                            (= :open (carrier.verified c.token :reply (carrier.get link false)))))
              (c.send {:state :unreachable})
              (error "no UDP invitation from parent"))
            (set replay {:vz true :resident true :image true :resume true :name :peer
                         :projections cfg.projections :projection job.projection :space job.space
                         :width 8 :total 40}))
          (do
            (set cfg.socket link)
            (set cfg.space job.space)
            (set cfg.image (= action :paint))
            (set cfg.volatile (= true job.volatile))))
      (set channel c)))
  (fn cfg.accept [pid]
    (p.printf "Ready %s guest %d" station pid)
    (p.write "../ready" station)
    (while (and (not channel) (not (stop)))
      (when (listener:ready 1000)
        (local fd (listener:accept))
        (local ok (pcall offer fd pid))
        (if (and ok channel) (set owner fd)
            (do (fd:close) (when link (link:close) (set link nil))))))
    (os.remove "../ready")
    (when (and channel (not replay))
      (carrier.put link true (carrier.signed channel.token :request :hello))
      (assert (and (link:ready 3000) (= :ready (carrier.verified channel.token :reply (carrier.get link true))))
              "no direct carrier")
      (set pid-used pid)
      channel.token))
  (fn attach-saved [pid]
    (set pid-used pid)
    (local ok (pcall carrier.put link false (carrier.signed channel.token :request :hello)))
    (when (not (and ok (link:ready 3000) (= :ready (carrier.verified channel.token :reply (carrier.get link false)))))
      (channel.send {:state :unreachable})
      (error "no UDP route to parent"))
    channel.token)
  (fn execute [_ _ policy]
    (fn command [action] (assert (= action (. (channel.receive 30000) :action))))
    ;; Phase 3 opens the saved projection on replay. Only a new render
    ;; reads the scene and acquires reservations.
    (policy.run 3)
    (when (and tracking (not replay)) (delivery.mark cfg.disk-root cfg :pending))
    (channel.send {:state :ready :pid pid-used :projection (when (or tracking replay) (. (or replay cfg) :projection))})
    (command :go)
    (local result (policy.run 4))
    (channel.send result)
    (when (not (or replay cfg.image))
      (command :control)
      (policy.run 5)
      (channel.send {:state :computed})
      (command :report)
      (channel.send {:state :control :sums (policy.sums)}))
    (p.printf "Completed %s, %d tiles, peak %d" (. (or replay cfg) :space) result.tiles result.peak))
  (fn run []
    ;; A VZ disk is selected before power-on. Retire the empty standby
    ;; before opening the existing volume under its exclusive owner lock.
    (guest cfg nil nil execute)
    (when replay
      (set replay.accept attach-saved)
      (guest replay link nil execute)))
  ;; Closing a job drops its session key and UDP route with it.
  (local (ok reason) (pcall run))
  (when owner
    (when (and replay (not ok)) (pcall channel.send {:state :failed}))
    (when ok
      (fn confirm []
        (channel.send {:state :retired})
        (local ack (channel.receive 5000))
        (when tracking
          (local job (or replay cfg))
          (assert (and (= ack.action :closed) (delivery.same job ack)))
          (delivery.mark job.disk-root job :settled)
          (channel.send {:state :settled :projection job.projection :space job.space})))
      ;; Loss before acknowledgement leaves a pending offer. Loss of
      ;; SETTLED is resolved by the next authenticated status exchange.
      (pcall confirm))
    (owner:close))
  (when link (link:close))
  (when (not ok)
    (os.remove "../ready")
    (io.stderr:write (.. "Worker stopped: " (tostring reason) "\n"))
    ;; Fail visibly on a bad boot instead of looping through new VMs.
    (assert channel reason)))
(with-open [guard (h.lock "../running.lock") listener (h.tcp address api.port true)]
  (while (not (stop))
    (serve listener))
  (os.remove "../ready")
  (p.printf "Stopped %s" station))
