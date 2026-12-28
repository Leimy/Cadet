;; Private worker bundle only. The normal desktop keeps its own application ELF.
(local h (require :host))
(local s (require :host.stream))
(local relay (require :net.relay))
(local carrier (require :net.carrier))
(local live (require :display.live))
(local temporary (require :host.temporary))
(local linda (require :linda.tuples))
(local records (dofile "spaces/records.lua"))
(local mount (assert (loadfile "spaces/shared.lua")))
(io.stdin:setvbuf :no)
(local target "build/net/initial/client-service.elf")
(assert (not (h.info target)) "use check-native.fnl to stage a private desktop")
(assert (os.rename "build/linda/worker.elf" target))

(fn command [name] (assert (= name (io.read :l)) (.. "expected " name)))
(fn run [d r wire link cfg]
  (local who cfg.name)
  (var grants 0)
  (var drop false)
  (var moved nil)
  (var completed 0)
  (fn fuel [actor]
    (set grants (+ grants 1))
    (local response (d.control (.. "grant " actor " compute 250 grant-" grants)))
    (assert (response:find "^funded ") response))
  (d.book 6 :compute 10000 :pool)
  (each [_ actor (ipairs [:nic :ipv4 :udp :application])] (fuel actor))

  ;; Drive the guest's serial owner and the private Ethernet carrier together.
  ;; A spent grant suspends the same request. Never resubmit it on refuel.
  (fn exchange [port data]
    (assert (= port 7002))
    (var answer (d.network 14 (+ 131072 (length data)) nil nil nil nil data))
    (local deadline (+ (h.now) 10000000000))
    (while (not (answer:find "^data "))
      (assert (< (h.now) deadline) (.. "worker timed out: " answer))
      (local actor (answer:match "^blocked 1 exhausted (%a+)"))
      (if actor (fuel actor)
          (do
            (assert (or (answer:find "^submitted") (answer:find "^blocked 1 pending")) answer)
            (each [_ fd (ipairs (h.poll [wire link] 2))]
              (when (and drop (= fd wire))
                ;; The VM has emitted its result. Leave that frame in the
                ;; carrier, kill only this VM and unwind its disk session.
                (d.crash)
                (error "tile worker lost"))
              (r.pump fd))))
      (set answer (d.network 15)))
    (s.unhex (answer:sub 6)))
  (local c {})
  (fn id [] (.. "req-" (s.hex (h.key))))
  (local parent (mount c exchange records (fn [row] row.value) (fn [] false) id (fn [] :user)))
  (local pool (linda.open c :shared))
  (fn finish [job]
    (local [tag i] job.tuple)
    (assert (and (= tag :tile) (<= 0 i 5) (= job.worker who)))
    ;; The native actor appends the escape sum to this result prefix.
    ;; A stock echo client cannot pass reduction.
    (set drop (and cfg.cut (= completed cfg.pause)))
    (local (status rev) (c.ticket-step :shared :finish job who (.. "sresult_i" i)))
    (assert (and (= :stored status) (> rev job.revision)) status)
    (set completed (+ completed 1)))
  (fn seed []
    (local root (parent.load))
    (assert (and (= root.id cfg.space) (= root.n 0)))
    (for [i 0 5]
      (local key (.. "tuple-" (+ i 1)))
      (local result (parent.commit root root key {:fork (.. "stile_i" i) :id (.. "tile-" i)}))
      (assert (= result (.. "stored " (+ 1 i))) result)
      (set root.n (+ 1 i))))
  (if (= who :local) (seed) (assert (= cfg.space (. (parent.load) :id))))
  (s.output {:state :ready :boot d.boot :cpus cfg.cpus})
  (command :go)
  (var more true)
  (while more
    (local (job status) (pool.reserve [:tile pool.int] who))
    (if job
        (do
          (finish job)
          ;; Test-only barrier so the outage always lands at 3/6.
          (when (= completed cfg.pause)
            (s.output {:state :paused : completed})
            (command :go)))
        (= status :missing) (set more false)
        (assert (= status :stale) status)))
  (assert (not cfg.cut) "remote worker never reached crash point")
  ;; The local worker supervises both healthy and failed runs identically.
  ;; Silence merely justifies a speculative move of the observed revision.
  ;; A racing finish may win. Never refresh the old handle and move it again.
  (when (= who :local)
    (each [_ j (pairs (pool.jobs))]
      (when (= :held j.phase)
        (assert (= :peer j.worker))
        (local deadline (+ (h.now) 750000000))
        (var waiting true)
        (while (and waiting (< (h.now) deadline))
          (h.poll [] 20)
          (set waiting (= j.revision (. (pool.inspect j.key) :revision))))
        (when waiting
          (local (mine status) (pool.handoff j who))
          (if mine
              (do (set moved {:old j.revision :new mine.revision :key mine.key})
                  (finish mine))
              (assert (or (= status :closed) (= status :stale)) status))))))
  (s.output {:state :done : completed : grants : moved :frames (. r.tx 1)})
  (when (= who :local)
    (command :reduce)
    (local sums [])
    (local counts {:peer 0 :local 0})
    (each [key j (pairs (pool.jobs))]
      (local [tag i total] j.tuple)
      (assert (and (= :done j.phase) (= tag :result) (= key (.. "tuple-" (+ i 1)))
                   (<= 0 i 5) (= :integer (math.type total)) (not (. sums (+ 1 i)))))
      (tset counts j.worker (+ 1 (. counts j.worker)))
      (tset sums (+ 1 i) total))
    (assert (= 6 (+ counts.peer counts.local)))
    (s.output {: sums : counts})))

(fn guest [dir link cfg]
  (local (wire child) (h.pair))
  (local token (s.unhex cfg.token))
  (link:connect cfg.address cfg.port)
  (link:send (carrier.signed token :request :hello))
  (assert (and (link:ready 3000) (= :ready (carrier.verified token :reply (link:recv 128)))) "no UDP path")
  (with-open [conn wire pass child]
    (local r (relay conn link token {:resident true :role :client :station true}))
    (local peer {:endpoint pass :resident true :host :station :boot cfg.boot :cpus 4 :counts (fn [] r)})
    (var lost false)
    (live.guest (.. dir "/sponsors.sqlite") {:peer peer :mode :hvf :cpus cfg.cpus}
      (fn [d]
        (local (ok err) (xpcall run debug.traceback d r conn link cfg))
        (if (and cfg.cut d.crashed (not ok) (err:find "tile worker lost")) (set lost true)
            (assert ok err))))
    (when lost
      (s.output {:state :lost})
      (command :deliver)
      ;; Replay the actual buffered Ethernet frame after transfer, with
      ;; no new computation or reconstruction of the old request.
      (r.pump conn)
      (assert (link:ready 5000))
      (local packet (assert (carrier.verified token :reply (link:recv 2048))))
      (local frame (assert (carrier.accept {:index (. r.rx 1) :parts {}} packet)))
      (carrier.record r.rx frame false)
      (local n (string.unpack ">I2" frame 39))
      (local reply (frame:sub 43 (+ 34 n)))
      (assert (reply:match "^CS1 %x+ closed$") reply)
      (s.output {:state :closed}))))
(local [server client] (s.addresses))
(with-open [link (h.udp client)]
  (s.output {: server : client :port (link:port)})
  (local cfg (h.json (assert (io.read :l))))
  (temporary (fn [dir] (guest dir link cfg))))
