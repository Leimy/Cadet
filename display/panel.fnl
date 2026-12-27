;; The panel can only use offers returned by the owner's Fennel session.
(local s (require :host.stream))
(local fmt string.format)
(local [ink muted teal green paper line mint white amber rust]
       [0x163538 0x486365 0x104646 0x08765E 0xFDFCF4 0xDCEBE4 0xA6F1C7 0xF8FFF5 0xFFD094 0x853D20])
(fn ms [n]
  (local text (fmt "%d.%03d" (// n 1000000) (% (// n 1000) 1000)))
  (string.gsub (string.gsub text "0+$" "") "%.$" ""))
(fn panel [t]
  (local d t.display)
  (local f {:open false :buttons {} :actor "" :payer "" :message "" :count 0 :available 0 :held 0 :spent 0
            :deposit false :done false :amount 50})
  (fn empty [i] (or (= :unfunded (d.state i)) (= :exhausted (d.state i))))
  (fn preferred []
    (local n (if (= f.actor :display) 250 50))
    (local available (// f.available 1000000))
    (if (> available 0) (math.min available n) n))
  (fn f.send [op]
    (local key (if (= op :view) f.actor f.offer))
    (when (and (not f.pending) key)
      (set f.pending op) (set f.offer nil)
      (set f.message (if (or (= op :deposit) (= op :grant)) "Waiting for receipt…" "Checking credit…"))
      (t.shell:send (fmt "%c%s %s %d\n" 30 op key (if (= op :view) f.generation f.amount)))))
  (fn f.reply [reply]
    (when f.pending
      (local op f.pending) (set f.pending nil)
      (local fields (s.words reply))
      (local [status offer payer count available held spent] fields)
      (if (not= 7 (length fields))
          (set f.message (match status
                           :unbound "Select the desktop ledger in the REPL."
                           :stale "Selection changed. Choose the actor again."
                           _ "Check the ledger in the REPL before retrying."))
          (do
            (set f.offer offer) (set f.payer payer)
            (set f.count (tonumber count)) (set f.available (tonumber available))
            (set f.held (tonumber held)) (set f.spent (tonumber spent))
            (set f.done (or (= status :funded) (= status :ok) (= status :duplicate)))
            (set f.message (match status
                             :ready ""
                             :funded (fmt "Granted %d ms to :%s." f.amount f.actor)
                             :ok (fmt "Added %d ms to :%s." f.amount payer)
                             :stale "Offer stale. Review the updated balance."
                             :duplicate "Already recorded. No extra charge."
                             _ (.. "Ledger returned " status)))
            (when (and (not f.deposit) (or (= op :view) (= op :next) (= op :prev))) (set f.amount (preferred)))))))
  (fn select-actor [slot]
    (set f.actor (. d.actors slot :name))
    (set f.generation (+ 1 (. d.actors slot :gen)))
    (set f.payer "") (set f.deposit false) (set f.done false)
    (set f.amount (if (= slot 0) 250 50))
    (f.send :view))
  (fn f.click [x y]
    (var action nil)
    (each [k [a b w height] (pairs f.buttons)]
      (when (and (>= x a) (< x (+ a w)) (>= y b) (< y (+ b height))) (set action k)))
    (if (= action :close) (do (set f.open false) true)
        f.pending f.open
        (or (= action :open) (= action :open-banner))
        (do (set f.open true)
            (var slot nil)
            (for [i 0 3 &until slot] (when (empty i) (set slot i)))
            (select-actor (or slot 0)) true)
        (not f.open) false
        (do (if (and action (action:match "^row")) (select-actor (tonumber (action:sub -1)))
                (or (= action :prev) (= action :next) (= action :refresh)) (if f.offer (f.send action) (select-actor 0))
                (or (= action :grant) (= action :deposit))
                (do (set f.deposit (= action :deposit)) (set f.amount (if f.deposit 500 (preferred)))
                    (set f.done false) (set f.message ""))
                (tonumber action) (do (set f.amount (tonumber action)) (set f.done false) (set f.message ""))
                (= action :apply) (f.send (if f.deposit :deposit :grant)))
            true)))
  (fn f.layout [width height]
    (set f.buttons {})
    (local items [])
    (fn box [x y w h fill] (table.insert items [x y w h fill 0 0 ""]))
    (fn text [x y title ?fg ?pt ?limit]
      (var pt (or ?pt 14))
      (var label title)
      (when ?limit
        (set pt (math.min pt (math.max 10 (math.floor (/ ?limit (* (math.max 1 (utf8.len title)) 0.61))))))
        (local n (math.floor (/ ?limit (* pt 0.61))))
        (when (> (utf8.len title) n) (set label (.. (title:sub 1 (- (utf8.offset title n) 1)) "…"))))
      (table.insert items [x y 0 0 0 (or ?fg ink) pt label]))
    (fn button [key x y w h title ?fill ?fg ?enabled]
      (local on (not= ?enabled false))
      (when on (tset f.buttons key [x y w h]))
      (table.insert items [x y w h (if on (or ?fill line) line) (if on (or ?fg ink) muted) 13 title]))
    (local paused (empty 0))
    (button (if f.open :close :open) (- width 118) 8 102 30 (if f.open :Done :Funding) (if paused amber mint) teal)
    (when (and paused (< width t.desk.w)) (set f.buttons.open-banner [width 0 416 46]))
    (when f.open (box 0 46 width (- height 46) paper))
    (local small (or (< width 340) (< height 552)))
    (when (and f.open small) (text 15 65 "Enlarge the window for funding." rust))
    (when (and f.open (not small))
      (local w (math.min 600 (- width 32)))
      (local x (// (- width w) 2))
      (local right (+ x w))
      (text x 62 "CPU funding" teal 22)
      (button :refresh (- right 86) 61 86 29 :Refresh line ink (not f.pending))
      (text (+ x 12) 105 :ACTOR muted 12)
      (when (>= w 486) (text (- right 335) 105 :SURFACE muted 12))
      (text (- right 193) 105 :STATE muted 12)
      (text (- right 85) 105 "CPU LEFT" muted 12)
      (local step (math.min 45 (// (- height 432) 4)))
      (var y 127)
      (var selected nil)
      (for [i 0 3]
        (local a (. d.actors i))
        (when (not a.dead)
          (local state (d.state i))
          (local active (and (= a.name f.actor) (= (+ 1 a.gen) f.generation)))
          (box x y w (- step 3) (if active 0xD3F1DF 0xEEF4EB))
          (when active (set selected i) (box x y 4 (- step 3) green))
          (when (not f.pending) (tset f.buttons (.. "row" i) [x y w (- step 3)]))
          (local top (+ y (// (- step 20) 2)))
          (text (+ x 12) top (.. ":" a.name) ink 14 (- w (if (>= w 486) 358 218)))
          (when (>= w 486)
            (text (- right 335) top (if (= i 0) "all surfaces" (= a.surface "") :hidden (.. ":" a.surface)) muted 13 130))
          (text (- right 193) top state (if (= state :active) green rust) 13)
          (text (- right 85) top (if d.blocked "…" (fmt "%.2f ms" (/ (* a.left 1000) d.hz))) ink 13)
          (set y (+ y step))))
      (set y (+ y 12))
      (local ready (and (not= f.offer nil) (not= selected nil)))
      (box x y w 102 teal)
      (button :prev (+ x 9) (+ y 8) 34 28 "‹" mint teal (and ready (> f.count 1)))
      (button :next (- right 43) (+ y 8) 34 28 "›" mint teal (and ready (> f.count 1)))
      (table.insert items [(+ x 44) (+ y 7) (- w 88) 30 teal white 13 (if (= f.payer "") :Payer (.. "Payer   :" f.payer))])
      (each [j key (ipairs [:available :held :spent])]
        (local left (+ x 14 (// (* (- j 1) (- w 12)) 3)))
        (text left (+ y 50) (string.upper key) mint 12)
        (text left (+ y 70) (if (= f.payer "") "—" (.. (ms (. f key)) " ms")) white 14 (- (// (- w 12) 3) 10)))
      (set y (+ y 118))
      (each [j key (ipairs [:grant :deposit])]
        (local on (= f.deposit (= j 2)))
        (button key (+ x (* (- j 1) (+ (// w 2) 2))) y (- (// w 2) 2) 33 (if (= j 1) "Grant to actor" "Deposit to payer")
                (if on teal line) (if on white ink) ready))
      (set y (+ y 43))
      (each [j n (ipairs (if f.deposit [50 100 250 500 1000] [1 10 50 100 250]))]
        (button (tostring n) (+ x (// (* (- j 1) (+ w 5)) 5)) y (// (- w 20) 5) 32 (.. n " ms")
                (if (= n f.amount) mint line) ink ready))
      (set y (+ y 45))
      (local enough (>= f.available (* f.amount 1000000)))
      (local paused-child (and (not= selected 0) paused))
      (local allowed (or f.deposit (and ready (not paused-child) (empty selected) enough)))
      (local hint (if (not selected) "Actor changed. Select a row again."
                      f.deposit "Adds credit. Grant it separately."
                      paused-child "Fund :display to resume drawing."
                      (not (empty selected)) "This actor still has a grant."
                      (not enough) "Choose less or deposit credit first."
                      "CPU time is charged while running."))
      (button :apply x y w 40 (fmt "%s %d ms to :%s" (if f.deposit :Deposit :Grant) f.amount (if f.deposit f.payer f.actor))
              green white (and ready allowed (not f.done)))
      (text x (+ y 52) (if (= f.message "") hint f.message) (if f.done green muted) 13 w))
    items)
  f)
panel
