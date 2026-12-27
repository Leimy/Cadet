;; Drawterm's input reads stay outstanding while the renderer uses tag 1.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local json (. (require :host.report) :json))
(local {: slice : editor} (require :display.editor))
(local panel (require :display.panel))
(local painter (require :display.painter))
(local live (require :display.live))
(local screen (require :net.screen))
(local temporary (require :host.temporary))
(local valid (. (require :display.volume) :valid))
(fn inputs [desk]
  (local events [])
  (local reply desk.reply)
  (fn arm [fid] (desk.send 116 (string.pack "<I4I8I4" fid 0 (if (= fid 4) 49 256)) fid))
  (fn event [fid kind data]
    (assert (and (or (= fid 4) (= fid 5)) (= 117 kind) (>= (length data) 5)
                 (= (- (length data) 4) (string.unpack "<I4" data))) "bad input device read")
    (table.insert events [fid (data:sub 5)])
    (arm fid))
  (fn filtered []
    (var (fid kind data) (reply))
    (while (or (= fid 4) (= fid 5)) (event fid kind data) (set (fid kind data) (reply)))
    (values fid kind data))
  (set desk.reply filtered)
  (fn desk.resize []
    (each [_ fid (ipairs [3 2])] (desk.rpc 120 (string.pack "<I4" fid))) (desk.attach))
  (each [_ [id name] (ipairs [[4 :mouse] [5 :kbd]])] (desk.open id (.. "dev/" name) 0) (arm id))
  (values events (fn [] (event (reply)))))
(fn has [xs name]
  (accumulate [found false i x (ipairs xs)] (or found (and (= x name) i))))
(fn panes [d stored]
  (if (not d) stored
      (let [names [:watch :lab] routes (fcollect [i 1 3] (. d.actors i :surface))]
        (each [i name (ipairs routes)]
          (when (and (not= name "") (not (has names name)))
            (local free (icollect [j current (ipairs names)] (when (not (has routes current)) j)))
            (tset names (if (has free i) i (or (. free 1) (+ 1 (length names)))) name)))
        names)))
(fn expand [text]
  (var col 0)
  (local expanded (text:gsub "([^\t]*)\t" (fn [part]
    (set col (+ col (utf8.len part)))
    (local n (- 4 (% col 4))) (set col (+ col n))
    (.. part (string.rep " " n)))))
  expanded)
(fn rows [t height columns]
  (local lines (icollect [line (string.gmatch (.. t.text "\n") "([^\n]*)\n")] (expand line)))
  (local last (length lines))
  (local before (+ (utf8.len (. lines last)) t.pos))
  (tset lines last (.. (. lines last) t.line))
  (local visible [])
  (var cursor 0)
  (each [i value (ipairs lines)]
    (when (= i last) (set cursor (+ (length visible) (// before columns))))
    (local command (or (= (value:sub 1 3) ">> ") (= (value:sub 1 3) ".. ")))
    (for [start 0 (math.max 0 (- (utf8.len value) 1)) columns]
      (table.insert visible [(slice value start (+ start columns)) command (if command (value:sub 4) "")])))
  (when (and (= before (utf8.len (. lines last))) (> before 0) (= 0 (% before columns)))
    (table.insert visible ["" true ""]))
  (local total (math.max 0 (- (length visible) height)))
  (set t.scroll (math.min total t.scroll))
  (local start (- total t.scroll))
  (set t.visible (fcollect [i (+ start 1) (+ start height)] (. visible i)))
  (local row (- cursor start))
  (local active (or (and (. t.visible (+ row 1)) (. t.visible (+ row 1) 1)) ""))
  (local pos (% before columns))
  {:rows t.visible :cursorRow row :before (slice active 0 pos) :after (slice active pos)
   :thumb (+ 46 (// (* (math.max 0 (- t.desk.h 106)) start) (math.max 1 total)))})
(fn short [name] (if (> (length name) 10) (.. (name:sub 1 9) "…") name))
(fn labels [t state names]
  (local d t.display)
  (set state.meter "")
  (set state.surfaces [])
  (each [_ name (ipairs names)]
    (local entry (. t.surfaces name))
    (local status (if entry (. entry 1) ""))
    (var label (.. ":" name))
    (when (and d (or (= status :active) (= status :paused)))
      (each [_ a (pairs d.actors)]
        (when (= name a.surface)
          (set label (string.format ":%s  %s  %.3f ms" (short name) (short a.sponsor) (/ (* a.left 1000) d.hz))))))
    (table.insert state.surfaces [label status]))
  (when d
    (local status (d.state 0))
    (set state.meter (.. "display  " (if (= status :active)
                                           (string.format "%.1f ms" (/ (* (. d.actors 0 :left) 1000) d.hz)) status)))
    (set state.needsDisplay (or (= status :exhausted) (= status :unfunded))))
  (while (< (length state.surfaces) 2) (table.insert state.surfaces [(.. "Surface " (+ 1 (length state.surfaces))) ""])))
(fn terminal [desk shell paper listener mode d]
  (local t (editor {: desk : shell : paper : listener : mode :display d :surfaces {} :visible []}))
  (local (events pull) (inputs desk))
  (local cell (string.unpack "<I4" (paper:read 4)))
  (local order [])
  (when d (set t.funding (panel t)))
  (fn t.panes [] (panes d order))
  (fn t.mouse [data]
    (if (= (data:sub 1 1) "r") (do (desk.resize) true)
        (let [[px py b] (s.words (data:sub 2)) x (- (tonumber px) desk.x) y (- (tonumber py) desk.y)
              buttons (tonumber b) down (> (band buttons 1) 0) pressed (and down (not t.down))
              row (. t.visible (+ 1 (// (- y 59) 21)))]
          (set t.down down)
          (if (and t.funding pressed (t.funding.click x y)) true
              (and t.funding t.funding.open) false
              (> (band buttons 24) 0) (do (set t.scroll (math.max 0 (+ t.scroll (if (> (band buttons 8) 0) 3 -3)))) true)
              (and pressed (< x t.split) row (not= "" (. row 3))) (do (t.replace (. row 3)) true)
              false))))
  (fn t.paint [?save]
    (local w desk.w) (local height desk.h)
    (set t.split (if (and (>= w 770) (>= height 586)) (- w 416) w))
    (local state (rows t (math.max 1 (// (- height 94) 21)) (math.max 4 (// (- t.split 50) cell))))
    (set state.w w) (set state.h height) (set state.mode mode) (set state.save (or ?save false))
    (set state.controls (if t.funding (t.funding.layout t.split height) []))
    (set state.funding (or (and t.funding t.funding.open) false))
    (local names (t.panes))
    (labels t state names)
    (paper:send (string.pack "<s4" (json state)))
    (each [_ name (ipairs names)] (when (. t.surfaces name) (paper:send (. t.surfaces name 2))))
    (local n (* w height 4))
    (local pixels (table.concat (fcollect [i 0 (- n 1) 16777216] (paper:read (math.min 16777216 (- n i))))))
    (local (ok err) (pcall desk.present pixels))
    (when (not ok)
      (if (or (err:find "outside") (err:find "deleted")) (desk.resize) (error err))))
  (fn surface []
    (with-open [link (listener:accept)]
      (if d (do (d.respond link t.funding) (set t.surfaces (d.views)))
          (let [[name theme] (s.words (s.line link 64))]
            (assert (and (valid name) (. painter.themes theme)))
            (when (not (. t.surfaces name))
              (when (= 2 (length order)) (tset t.surfaces (table.remove order 1) nil))
              (table.insert order name))
            (tset t.surfaces name [theme (link:read 368640)])
            (t.paint)
            (link:send "\6")))))
  (var fragment "")
  (fn output [data]
    (var bytes (.. fragment data))
    (set fragment "")
    (local parts [])
    (var (n pos) (utf8.len bytes))
    (while (not n)
      (table.insert parts (bytes:sub 1 (- pos 1)))
      (if (and (< (- (length bytes) pos) 3) (>= (bytes:byte pos) 194))
          (do (set fragment (bytes:sub pos)) (set bytes ""))
          (do (table.insert parts "�") (set bytes (bytes:sub (+ pos 1)))))
      (set (n pos) (utf8.len bytes)))
    (local text (.. t.text (table.concat parts) bytes))
    (set t.text (slice text (math.max 0 (- (utf8.len text) 65536)))))
  (fn t.step [?timeout]
    (local limit (if (and d d.due) (math.min (or ?timeout math.huge) (math.max 0 (- d.due (live.now)))) ?timeout))
    (local ready (h.poll [desk.link shell listener] (if (next events) 0 limit (math.ceil (* 1000 limit)) -1)))
    (var dirty false)
    (when (has ready listener) (surface) (set dirty (not= nil d)))
    (when (and d d.due (>= (live.now) d.due))
      (d.tick) (set t.surfaces (d.views)) (set dirty true))
    (when (has ready shell)
      (local data (shell:recv 65536))
      (if (= "" data) (set t.running false) (do (output data) (set dirty true))))
    (when (has ready desk.link) (pull))
    (while (next events)
      (local [fid bytes] (table.remove events 1))
      (if (= fid 5) (do (t.keyboard bytes) (set dirty true))
          (t.mouse bytes) (set dirty true)))
    (when (and dirty t.running) (t.paint)))
  (fn t.wait [predicate ?timeout]
    (local deadline (+ (live.now) (or ?timeout 8)))
    (while (and t.running (not (predicate)) (< (live.now) deadline)) (t.step 0.2))
    (assert (predicate) (.. "desktop timed out\n" (t.text:sub -1600))))
  (fn t.prompt [?value]
    (local tail (or ?value ">> "))
    (t.wait (fn [] (= tail (t.text:sub (- (length tail))))) 15))
  (fn t.enter [text ?prompt]
    (t.replace text) (t.keyboard "r\r\0R\r\0") (t.prompt ?prompt))
  (t.paint)
  t)
(fn session [opts use]
  (temporary (fn [tmp]
    (local endpoint (.. tmp "/display"))
    (local root (or opts.root (.. tmp "/collection")))
    (p.run ["mkdir" "-p" "-m" "700" root])
    (fn window [?display]
      (with-open [listener (h.socket endpoint true)]
        (local env ["env" "TERM=dumb"])
        (when opts.shell-env (p.extend env opts.shell-env))
        (when opts.cpus (table.insert env (.. "CADET_CPUS=" opts.cpus)))
        (when opts.resident (table.insert env "CADET_SHARED=1"))
        (if ?display
            (p.extend env [(.. "CADET_LIVE=" endpoint) (.. "CADET_IMAGES=" ?display.images)
                           (.. "CADET_DESKTOP_PHYSICS_MS=" opts.automatic)])
            (table.insert env (.. "CADET_DISPLAY=" endpoint)))
        (p.extend env ["sh" "-c" "exec build/spaces/cadet \"$1\" 2>&1" "terminal" root])
        (screen.window (painter.drawterm) (fn [desk]
          (with-open [paper (h.spawn ["build/display/paper"]) shell (h.spawn env)]
            (local t (terminal desk shell paper listener (if opts.root :saved :temporary) ?display))
            (local (ok err) (xpcall use debug.traceback t))
            (each [_ child (ipairs [shell paper])]
              (pcall child.finish child) (pcall child.wait child 3))
            (when (and (not ok) (or opts.check (not (err:find "short child read")))) (error err)))))))
    (fn start []
      (if opts.live
          (do
            (set opts.automatic (if opts.program 150 opts.check 20 50))
            (set opts.mode (or opts.mode (os.getenv :CADET_ACCEL) :hvf))
            (fn boot [?peer] (set opts.peer ?peer) (live.guest (.. root "/sponsors.sqlite") opts window))
            (if opts.host
                ((. (require :net.client) :attach)
                 {:host opts.host :accel opts.mode :resident opts.resident
                  :peer-cpus opts.peer-cpus :portable opts.portable} boot)
                (boot)))
          (window)))
    (if (and opts.root opts.live)
        (with-open [lock (h.lock (.. root "/.desktop"))] (start))
        (start)))))
{: session : terminal}
