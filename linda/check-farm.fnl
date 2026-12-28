;; Wall times use the laptop's monotonic clock. Never subtract timestamps
;; from different hosts. One fresh authoritative Space per trial.
(local h (require :host))
(local s (require :host.stream))
(local p (require :host.probe))
(local temporary (require :host.temporary))
(local client (require :net.client))
(local bundle (require :net.bundle))
(local report (require :host.report))
(local opts ((require :net.options) {:trials :value :only :value :scalar true :batch-only true :loss true :disconnect true :guest true :hosted true}))
(assert (not (and opts.loss opts.disconnect)) "choose one loss scenario")
(local failure (or opts.loss opts.disconnect))
(local trials (assert (math.tointeger (or opts.trials 1))))
(assert (and (<= 1 trials 10) (= opts.accel :hvf)) "use 1..10 trials with HVF")
(assert (not (and opts.scalar opts.batch-only)))
(local pipeline (not (or opts.scalar opts.batch-only)))
(local resident (and pipeline (not opts.hosted)))
(when opts.guest
  (assert resident "guest mode requires pipelining and excludes --hosted"))
(when failure
  (assert (and opts.host pipeline (or (not opts.only) (= opts.only "40")))
          "use a peer and pipelining for loss tests"))
(local widths (if failure [40] opts.only [(or (math.tointeger opts.only) (error "use --only 1, 8 or 40"))]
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
(fn await-input [root proc state]
  ;; Renew only spent accounts through the Station's existing bookkeeper.
  (local deadline (+ (h.now) 90000000000))
  (while (not (proc:ready 300))
    (assert (< (h.now) deadline) (.. "timeout awaiting " state))
    (when (not resident) (station root :refuel))))
(fn expect [root proc state]
  (await-input root proc state)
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
    (s.send proc {:address hello.server :token route.token :port route.port :space sid : name : width : total
                  : resident : pipeline :scalar opts.scalar
                  :loss (and failure (or (not resident) (= name :peer))) :disconnect (and opts.disconnect (= name :peer))})
    (expect root proc :ready)
    (run proc)
    (s.stop proc)
    (s.send conn {:action :detach})
    (assert (= :detached (. (message conn) :status)))))
(fn describe [name x]
  (if resident
      (p.printf "  %s %d tiles, %d waves, peak %d, %d requests, guest %.3fs, Station waits %.3fs, Fennel charged %.3fms, workers %.3fs"
                name x.tiles x.waves x.peak x.requests x.time x.waiting (* 1000 x.policy) x.charge)
      (do
        (p.printf "  %s %d tiles, %d waves, %d overlapping, claim %.3fs wave wall %.3fs publish %.3fs, guest waves %.3fs charged %.3fs"
                  name x.tiles x.waves x.peak (/ x.take 1e9) (/ x.compute 1e9) (/ x.finish 1e9) x.guest x.charge)
        (p.printf "    %.3fs observed overlap between communication and all workers" (/ x.overlap 1e9))
        (p.printf "    %d requests, client submit %.3fs, relay round trips %.3fs (mean %.2fms), client collect %.3fs"
                  x.requests (/ x.submit 1e9) (/ x.waited 1e9) (/ x.waited 1e6 x.requests) (/ x.collect 1e9)))))
(fn service [sample]
  (local account sample.ledger.accounts.application)
  (- (+ account.spent account.held) (* 1e6 sample.remaining_ms.application)))
;; Bound the first worker intervals using the laptop's send and receive
;; times and durations from the guest, allowing one 100 us tick of error.
(fn overlap [root start a ?b]
  (local reports {})
  (var renewal (+ start 300000000))
  (var latest 0)
  (var earliest math.huge)
  (local pending (if ?b [a ?b] [a]))
  (while (> (length pending) 0)
    (assert (< (- (h.now) start) (if resident 90000000000 10000000000)) "worker timed out")
    ;; This wave can now be waiting for a reservation while it computes.
    (when (and (not resident) (>= (h.now) renewal))
      (station root :refuel)
      (set renewal (+ (h.now) 300000000)))
    (for [i (length pending) 1 -1]
      (local proc (. pending i))
      (when (proc:ready 1)
        (local x (message proc))
        (tset reports proc x)
        ;; Resident workers report first-wave offsets relative to GO
        ;; at the very end. No host intervention during the first wave.
        (assert (= (if resident :done :first) x.state))
        (local span (* 1e9 (if resident x.time x.span)))
        (local first (if resident (* 1e9 x.first) (* 1e5 (+ x.latest 1))))
        (local last (if resident (* 1e9 x.last) (* 1e5 (- x.earliest 1))))
        (set latest (math.max latest (+ (- (h.now) span) first)))
        (set earliest (math.min earliest (+ start last)))
        (table.remove pending i))))
  (values (math.max 0 (/ (- earliest latest) 1e6)) (. reports a) (. reports ?b)))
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
  (p.printf "Starting %s with %s coordination" (workers width) (if resident :guest :hosted))
  (var (seconds fixed) (values nil nil))
  (temporary (fn [root]
    (local cfg {: root :accel :hvf :farm resident})
    (local (server initial) (client.start cfg))
    (fn measure [a ?b]
      (local before (station root :status))
      (assert (= 240 before.cursor))
      (local start (h.now))
      (when ?b (?b:send "go\n"))
      (a:send "go\n")
      (var (common left right) (values nil nil nil))
      (when (and resident (not failure)) (set (common left right) (overlap root start a ?b)))
      (when (and resident failure)
        ;; Neither the UART nor the Station console is touched between GO
        ;; and DONE. The survivor gets no crash notification or lost keys.
        (set left (message a))
        (assert (= :done left.state))
        (set seconds (/ (- (h.now) start) 1e9))
        (assert (= left.moves (if opts.disconnect 48 16)))
        (if opts.disconnect
            (do (assert (and (?b:ready 5000) (= "" (?b:recv 1))))
                (p.printf "PASS remote guest and relay gone, survivor reclaimed %d" left.moves))
            (do
              (assert (= :lost (. (message ?b) :state)))
              (local cursor (. (station root :status) :cursor))
              (assert (= cursor (+ 720 left.moves)))
              (?b:send "deliver\n")
              (local delayed (message ?b))
              (assert (and (= :fenced delayed.state) (= delayed.rows 16)
                           (= cursor (. (station root :status) :cursor))))
              (p.printf "PASS guest reclaimed %d, all 16 late finishes closed at %d" left.moves cursor))))
      (when (not resident)
        (expect root a :claimed)
        (when ?b (expect root ?b :claimed))
        (local fire (h.now))
        (when ?b (?b:send "fire\n"))
        (a:send "fire\n")
        (set common (overlap root fire a ?b)))
      (when (and failure (not resident))
        (if opts.disconnect
            (do (await-input root ?b :disconnect)
                (assert (= "" (?b:recv 1)) "expected control connection EOF"))
            (assert (= 48 (. (expect root ?b :lost) :published))))
        (expect root a :drained)
        (a:send "recover\n")
        (local reclaimed (expect root a :reclaimed))
        (assert (= (if opts.disconnect 48 16) reclaimed.rows))
        (local cursor (. (station root :status) :cursor))
        (assert (= cursor 720))
        (if opts.disconnect
            (p.printf "PASS peer disconnected, moved 16 unfinished and 32 prefetched tickets")
            (do
              (?b:send "deliver\n")
              (assert (= 16 (. (expect root ?b :fenced) :rows)))
              (assert (= cursor (. (station root :status) :cursor)))
              (p.printf "PASS guest killed after 16/32 publications, 16 delayed finishes stale at %d" cursor)))
        (a:send "resume\n"))
      (when (not resident)
        (set left (expect root a :done))
        (set right (and ?b (not failure) (expect root ?b :done))))
      (when (not seconds) (set seconds (/ (- (h.now) start) 1e9)))
      (local after (station root :status))
      (assert (and (= after.boot initial.boot) (= (+ 720 left.moves) after.cursor)))
      (when (not failure)
        (assert (= (- after.frames before.frames) (+ left.requests (if right right.requests 0))))
        (set fixed (control a ?b width))
        (when resident (assert (= 0 left.moves (if right right.moves 0)))))
      (a:send "reduce\n")
      (local result (expect root a :checked))
      (p.same result.sums expected)
      (assert (= left.tiles result.totals.local))
      (when failure (assert (and (= 48 result.totals.peer) (= 192 left.tiles))))
      (when (and resident failure)
        ;; Check the identities too. Correct sums alone would miss a
        ;; redundant takeover of a completed peer ticket.
        (local seen {})
        (each [_ key (ipairs left.reclaimed)]
          (assert (and (< (- 192 left.moves) key 193) (not (. seen key))))
          (tset seen key true))
        (for [i 1 240]
          (local rev (. result.log i))
          (assert (= (< rev 0) (> i 192)))
          (assert (= (not (not (. seen i))) (> rev (- 720 left.moves)))))
        (local path (.. "build/linda/farm/" (if opts.disconnect :disconnect :loss) ".json"))
        (p.write path (report.json {: seconds :revisions result.log :sums result.sums
                                    :reclaimed left.reclaimed :cursor after.cursor
                                    :late (if opts.disconnect 0 16)}))
        (p.printf "  Verified recovery trace saved to %s" path))
      (describe :local left)
      (when right
        (assert (= right.tiles result.totals.peer))
        (describe opts.host right))
      (when common (p.printf "  First wave overlap bound %.1fms" common))
      (p.printf "  Station application charged %.3fs, cursor %d"
                (/ (- (service after) (service before)) 1e9) after.cursor)
      (when fixed (p.printf "  Fixed control %.3fs" fixed))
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
    (when fixed (table.insert (. controls w) fixed))))
(fn summary [data w]
  (local median (p.median (. data w)))
  (if (= 1 (length widths)) (string.format "%.3fs" median)
      (string.format "%.3fs, %.2fx vs %d" median
                     (/ (p.median (. data (. widths 1))) median) (. widths 1))))
(each [_ w (ipairs widths)]
  (p.printf "Median of %d, %s %s" trials (workers w) (summary times w))
  (when (not failure)
    (p.printf "  Fixed control %s, shared wall time %+.1f%%"
              (summary controls w)
              (* 100 (- (/ (p.median (. times w)) (p.median (. controls w))) 1)))))
