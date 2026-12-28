;; One private Station survives all the worker failures within a trial.
(local h (require :host))
(local s (require :host.stream))
(local p (require :host.probe))
(local temporary (require :host.temporary))
(local client (require :net.client))
(local bundle (require :net.bundle))
(local opts ((require :net.options) {:trials :value}))
(local trials (assert (math.tointeger (or opts.trials 3))))
(assert (and (<= 1 trials 10) (= opts.accel :hvf)) "use 1..10 trials on Apple silicon with HVF")
;; Regenerate independently with ./fnl linda/reference.fnl
(local expected [81438243 81220362 81268611 81289290 81269653 81226555])
(local here (bundle.package {:initial true :tiles true}))
(local there (if opts.host (bundle.package {:initial true :tiles true :portable opts.portable}) here))
(fn message [proc] (h.json (s.line proc 4096 60000)))
(fn expect [proc state]
  (local result (message proc))
  (assert (= state result.state) (.. "expected " state))
  result)
(fn node [root station name cut run]
  (local peer (= name :peer))
  (local host (and peer opts.host))
  (local bytes (if peer there here))
  (local entry (bundle.bootstrap (length bytes) "linda/node.fnl"))
  (local args (if host (bundle.ssh host (.. "export CADET_SHARED=1; " entry))
                  ["env" "-u" "SSH_CONNECTION" "CADET_SHARED=1" "sh" "-c" entry]))
  (with-open [proc (h.spawn args) conn (h.socket (.. root "/control"))]
    (proc:send bytes)
    (local hello (message proc))
    (set hello.action :attach)
    (s.send conn hello)
    (local route (message conn))
    (assert route.token "no Station route")
    (local cpus (if peer opts.peer-cpus opts.cpus))
    (s.send proc {:address hello.server :token route.token :port route.port :boot station.boot
                  :space station.space : name : cpus :cut (and peer cut) :pause (and cut (if peer 1 2))})
    (local ready (expect proc :ready))
    (assert (and (= cpus ready.cpus) (not= station.boot ready.boot)))
    (run proc)
    (s.stop proc)
    (s.send conn {:action :detach})
    (assert (= :detached (. (message conn) :status)))))
(fn trial [mode]
  (var seconds nil)
  (temporary (fn [root]
    (local cfg {: root :accel :hvf})
    (local (server station) (client.start cfg))
    (local cut (= mode :loss))
    (fn measure [a ?b]
      (local start (h.now))
      (when ?b (?b:send "go\n"))
      (a:send "go\n")
      (when cut
        ;; Stop at three commits, then let only the peer claim the fourth.
        ;; The local worker gets no hint which ticket to recover.
        (assert (= 3 (+ (. (expect a :paused) :completed) (. (expect ?b :paused) :completed))))
        (?b:send "go\n")
        (expect ?b :lost)
        (assert (= 13 (. (client.manage cfg :status) :cursor)))
        (a:send "go\n"))
      (local left (expect a :done))
      (local right (and ?b (not cut) (expect ?b :done)))
      (set seconds (/ (- (h.now) start) 1e9))
      (if cut
          (let [moved (assert left.moved)]
            (assert (and (= 13 moved.old) (= 18 moved.new)))
            (?b:send "deliver\n")
            (expect ?b :closed)
            (p.printf "PASS remote VM lost at 3/6, %s moved %d -> %d, delayed UDP result closed"
                      moved.key moved.old moved.new))
          (assert (not left.moved)))
      (a:send "reduce\n")
      (local result (message a))
      (p.same result.sums expected)
      (assert (= left.completed result.counts.local))
      (when ?b (assert (and (> result.counts.local 0) (> result.counts.peer 0))))
      (when right (assert (= right.completed result.counts.peer)))
      (local state (client.manage cfg :status))
      (assert (and (= state.boot station.boot) (= state.cursor (if cut 19 18))))
      (p.printf "PASS %s %.3fs, tiles here %d peer %d, six exact sums, cursor %d" mode seconds
                result.counts.local result.counts.peer state.cursor))
    (fn test []
      (node root station :local cut (fn [a]
        (if (= mode :solo) (measure a)
            (node root station :peer cut (fn [b] (measure a b)))))))
    (local (ok err) (xpcall test debug.traceback))
    (client.finish cfg server)
    (assert ok err)))
  seconds)
(p.printf "Station here, worker guests %d and %d vCPUs on localhost and %s" opts.cpus opts.peer-cpus (or opts.host :localhost))
(local solo [])
(local duo [])
(for [i 1 trials]
  (table.insert solo (trial :solo))
  (table.insert duo (trial :duo)))
(local a (p.median solo))
(local b (p.median duo))
(p.printf "%d trial(s), median one %.3fs, two %.3fs, %.2fx" trials a b (/ a b))
(trial :loss)
