;; Wall times use the laptop's monotonic clock. Never subtract timestamps
;; from different hosts. One fresh authoritative Space per trial.
(local h (require :host))
(local s (require :host.stream))
(local p (require :host.probe))
(local temporary (require :host.temporary))
(local client (require :net.client))
(local bundle (require :net.bundle))
(local opts ((require :net.options) {:trials :value :only :value}))
(local trials (assert (math.tointeger (or opts.trials 1))))
(assert (and (<= 1 trials 10) (= opts.accel :hvf)) "use 1..10 trials with HVF")
(local widths (if opts.only [(or (math.tointeger opts.only) (error "use --only 1, 8 or 40"))]
                  opts.host [1 8 40] [1 8]))
(each [_ w (ipairs widths)]
  (assert (or (= w 1) (= w 8) (and (= w 40) opts.host))
          "use --only 1, 8 or 40 and supply a peer host for 40"))
(fn workers [width] (.. width (if (= width 1) " worker" " workers")))
(local expected (icollect [v (string.gmatch (p.read "linda/farm-sums.txt") "%d+")] (tonumber v)))
(assert (= 240 (length expected)))
(local here (bundle.package {:initial true :farm true}))
(local there (and opts.host (bundle.package {:initial true :farm true :portable opts.portable})))
(fn message [proc] (h.json (s.line proc 8192 90000)))
(fn station [root action]
  (with-open [conn (h.socket (.. root "/control"))]
    (s.send conn {: action})
    (message conn)))
(fn expect [root proc state]
  ;; Renew only spent accounts through the Station's existing bookkeeper.
  (local deadline (+ (h.now) 90000000000))
  (while (not (proc:ready 300))
    (assert (< (h.now) deadline) (.. "timeout awaiting " state))
    (station root :refuel))
  (local result (message proc))
  (assert (= state result.state) (.. "expected " state))
  result)
(fn node [root sid name width total run]
  (local host (and (= name :peer) opts.host))
  (local bytes (if host there here))
  (local entry (bundle.bootstrap (length bytes) "linda/farm-node.fnl"))
  (local args (if host (bundle.ssh host (.. "export CADET_SHARED=1; " entry))
                  ["env" "-u" "SSH_CONNECTION" "CADET_SHARED=1" "sh" "-c" entry]))
  (with-open [proc (h.spawn args) conn (h.socket (.. root "/control"))]
    (proc:send bytes)
    (local hello (message proc))
    (set hello.action :attach)
    (s.send conn hello)
    (local route (message conn))
    (assert route.token "no Station route")
    (s.send proc {:address hello.server :token route.token :port route.port :space sid : name : width : total})
    (expect root proc :ready)
    (run proc)
    (s.stop proc)
    (s.send conn {:action :detach})
    (assert (= :detached (. (message conn) :status)))))
(fn describe [name x]
  (p.printf "  %s %d tiles, %d waves, %d overlapping, claim %.3fs compute %.3fs publish %.3fs, guest waves %.3fs charged %.3fs"
            name x.tiles x.waves x.peak (/ x.take 1e9) (/ x.compute 1e9) (/ x.finish 1e9) x.guest x.charge)
  (p.printf "    %d requests, client submit %.3fs, relay round trips %.3fs (mean %.2fms), client collect %.3fs"
            x.requests (/ x.submit 1e9) (/ x.waited 1e9) (/ x.waited 1e6 x.requests) (/ x.collect 1e9)))
(fn service [sample]
  (local account sample.ledger.accounts.application)
  (- (+ account.spent account.held) (* 1e6 sample.remaining_ms.application)))
;; Bound the first worker intervals using the laptop's send and receive
;; times and durations from the guest, allowing one 100 us tick of error.
(fn overlap [start a ?b]
  (var latest 0)
  (var earliest math.huge)
  (local pending (if ?b [a ?b] [a]))
  (while (> (length pending) 0)
    (assert (< (- (h.now) start) 10000000000) "first wave timed out")
    (for [i (length pending) 1 -1]
      (local proc (. pending i))
      (when (proc:ready 1)
        (local x (message proc))
        (assert (= :first x.state))
        (set latest (math.max latest (+ (- (h.now) (* 1e9 x.span)) (* 1e5 (+ x.latest 1)))))
        (set earliest (math.min earliest (+ start (* 1e5 (- x.earliest 1)))))
        (table.remove pending i))))
  (math.max 0 (/ (- earliest latest) 1e6)))
(fn control [a ?b width]
  (local start (h.now))
  (when ?b (?b:send "control\n"))
  (a:send "control\n")
  (assert (= :computed (. (message a) :state)))
  (when ?b (assert (= :computed (. (message ?b) :state))))
  (local seconds (/ (- (h.now) start) 1e9))
  (fn verify [proc offset lanes]
    (proc:send "report\n")
    (local result (message proc))
    (assert (= :control result.state))
    (local sums [])
    (for [base offset 239 width]
      (for [i 1 lanes] (table.insert sums (. expected (+ base i)))))
    (p.same sums result.sums))
  (verify a 0 (math.min width 8))
  (when ?b (verify ?b 8 32))
  seconds)
(fn trial [width]
  (p.printf "Starting %s" (workers width))
  (var (seconds fixed) (values nil nil))
  (temporary (fn [root]
    (local cfg {: root :accel :hvf})
    (local (server initial) (client.start cfg))
    (fn measure [a ?b]
      (local before (station root :status))
      (assert (= 240 before.cursor))
      (local start (h.now))
      (when ?b (?b:send "go\n"))
      (a:send "go\n")
      (expect root a :claimed)
      (when ?b (expect root ?b :claimed))
      (local fire (h.now))
      (when ?b (?b:send "fire\n"))
      (a:send "fire\n")
      (local common (overlap fire a ?b))
      (local left (expect root a :done))
      (local right (and ?b (expect root ?b :done)))
      (set seconds (/ (- (h.now) start) 1e9))
      (local after (station root :status))
      (assert (and (= after.boot initial.boot) (= 720 after.cursor)))
      (assert (= (- after.frames before.frames) (+ left.requests (if right right.requests 0))))
      (set fixed (control a ?b width))
      (a:send "reduce\n")
      (local result (expect root a :checked))
      (p.same result.sums expected)
      (assert (= left.tiles result.totals.local))
      (describe :local left)
      (when right
        (assert (= right.tiles result.totals.peer))
        (describe opts.host right))
      (p.printf "  First wave overlap bound %.1fms, Station application charged %.3fs, fixed control %.3fs"
                common (/ (- (service after) (service before)) 1e9) fixed)
      (p.printf "PASS %s, %.3fs, %d requests, %d flushes, all 240 sums verified"
                (workers width) seconds (- after.frames before.frames) (- after.disk.flushes before.disk.flushes)))
    (fn test []
      (node root initial.space :local (math.min 8 width) width (fn [a]
        (if (= width 40) (node root initial.space :peer 32 width (fn [b] (measure a b))) (measure a)))))
    (local (ok err) (xpcall test debug.traceback))
    (client.finish cfg server)
    (assert ok err)))
  (values seconds fixed))
(local times {1 [] 8 [] 40 []})
(local controls {1 [] 8 [] 40 []})
(for [i 1 trials]
  (each [_ w (ipairs widths)]
    (local (seconds fixed) (trial w))
    (table.insert (. times w) seconds)
    (table.insert (. controls w) fixed)))
(each [_ w (ipairs widths)]
  (local median (p.median (. times w)))
  (p.printf "Median of %d, %s %.3fs, %.2fx vs %d" trials (workers w) median
            (/ (p.median (. times (. widths 1))) median) (. widths 1))
  (local fixed (p.median (. controls w)))
  (p.printf "  Fixed control %.3fs, %.2fx vs %d" fixed
            (/ (p.median (. controls (. widths 1))) fixed) (. widths 1)))
