;; Fixture and Drawterm client for a local or remote Station.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local r (require :host.report))
(local bundle (require :net.bundle))
(fn local-command [root action ?accel] [(if (= ?accel :vz) "build/policy/host-fnl" "./fnl") "net/resident.fnl" action "--root" root])
(fn manage [opts action]
  (local args (if (and opts.host opts.root) (bundle.isolated opts action)
                  opts.root (local-command opts.root action opts.accel)
                  (bundle.ssh opts.host (.. "cd \"$HOME/.cadet-station/runtime\" && build/policy/host-fnl net/resident.fnl " action))))
  (h.json (p.run args 35)))
(fn start [opts ?starved]
  (local args (if ?starved ["env" "CADET_TEST_STARVE=1"] opts.farm ["env" "CADET_TEST_FARM=1"] []))
  (when opts.paired
    (assert (and (= opts.accel :vz) opts.farm))
    (table.insert args (.. "CADET_PINNED_WORKER=" opts.paired)))
  (p.extend args (local-command opts.root :serve opts.accel))
  (local proc (h.spawn (p.extend args ["--accel" opts.accel])))
  (values proc (h.json (s.line proc))))
(fn finish [opts proc]
  (assert (= :stopped (. (manage opts :stop) :status)))
  (assert (= 0 (proc:wait 10))))
(fn attach [opts use]
  (local (endpoint child) (h.pair))
  (local config {:fd (child:fd) :root opts.root :host opts.host :resident (or opts.resident false)
                :cpus (or opts.peer-cpus 4) :accel opts.accel :portable opts.portable})
  (with-open [wire endpoint pass child
              proc (h.spawn ["build/policy/host-fnl" "net/attachment.fnl" (r.json config)] pass)]
    (pass:close)
    (local [state id pid online] (s.words (. (h.json (s.line proc)) :result)))
    (assert (and (= :ready state) (or opts.resident (= (tonumber online) config.cpus))))
    (local peer {:endpoint wire :resident opts.resident :host (or opts.host :loopback)
                 :pid (tonumber pid) :cpus (tonumber online) :boot (string.format "b%024x" (math.tointeger id))})
    (fn rpc [cmd] (proc:send (.. cmd "\n")) (h.json (s.line proc)))
    (fn peer.counts [] (rpc :counts))
    (fn peer.drop [n] (assert (. (rpc (.. "drop " n)) :ok)))
    (fn peer.wait [predicate ms]
      (local deadline (+ (h.now) (* ms 1000000)))
      (var done (predicate (peer.counts)))
      (while (and (not done) (< (h.now) deadline))
        (h.poll [] 5) (set done (predicate (peer.counts))))
      done)
    (fn peer.notify [conn n]
      (peer.wait (fn [stats] (>= (. stats.rx 1) n)) 350)
      (conn:send "submitted\n"))
    (fn sample []
      (local report (rpc :sample))
      (local [tag boot received frames irq spent] (s.words report.result))
      (assert (and (= tag :sample) (= id boot)))
      {:received (tonumber received) :frames (tonumber frames) :irq (tonumber irq)
       :spent (tonumber spent) :tx report.tx :rx report.rx})
    (local initial (sample))
    (fn peer.verify [count]
      (local after (sample))
      (local counters (peer.counts))
      (assert (and (>= after.received after.frames (+ initial.frames count))
                   (= (. counters.rx 1) (. counters.tx 1) count) (> after.irq initial.irq) (> after.spent initial.spent)))
      (p.same counters.rx after.tx) (p.same counters.tx after.rx)
      (p.printf "PASS %s boot %s answered %d, IRQ %d, service ticks +%d, CRCs %08x/%08x"
                peer.host peer.boot count after.irq (- after.spent initial.spent) (. after.rx 2) (. after.tx 2)))
    (use peer)
    (when (not opts.abandon)
      (if opts.resident
          (let [report (rpc :detach)] (assert (and (= report.status :detached) (= report.boot peer.boot))))
          (let [[closed boot] (s.words (. (rpc :finish) :result))] (assert (and (= :closed closed) (= id boot))))))
    (s.stop proc)))
{: attach : start : finish : manage}
