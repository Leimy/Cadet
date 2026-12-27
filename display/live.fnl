;; Fennel checkout transport for the same Lua protocol used by Cadet.app.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local v (require :display.volume))
(local install (require :display.install))
(local temporary (require :host.temporary))
(local open-controller (assert (loadfile "mac/live.lua")))
(local empty-row (string.rep "\0\0\0\xff" 384))
(fn raster [frame]
  (local rows (fcollect [i 1 240] empty-row))
  (each [word (string.gmatch frame (string.rep "." 8))]
    (local n (string.unpack "<I8" word))
    (when (not= n 0)
      (local x (band n 511)) (local y (band (rshift n 9) 255))
      (local right (band (rshift n 17) 511)) (local bottom (band (rshift n 26) 255))
      (assert (and (= 0 (rshift n 61) (band (rshift n 34) 3)) (< x right) (<= right 384)
                   (< y bottom) (<= bottom 240)) "invalid surface bounds")
      (local ink (string.pack "<I4" (bor 0xff000000 (band (rshift n 36) 0xffffff))))
      (local width (- right x))
      (fn paint [j left pixels]
        (local row (. rows (+ j 1)))
        (local start (* 4 left))
        (tset rows (+ j 1) (.. (row:sub 1 start) pixels (row:sub (+ start 1 (length pixels))))))
      (if (= 1 (rshift n 60))
          (let [radius (// width 2)]
            (assert (and (= width (- bottom y)) (= 0 (% width 2)) (<= width 40)) "invalid disc")
            (for [dy (- radius) (- radius 1)]
              (local a (+ (* 2 dy) 1))
              (local span (// (+ 1 (math.floor (math.sqrt (- (* width width) (* a a))))) 2))
              (paint (+ y radius dy) (- (+ x radius) span) (string.rep ink (* 2 span)))))
          (let [pixels (string.rep ink width)] (for [j y (- bottom 1)] (paint j x pixels))))))
  (table.concat rows))
(fn now [] (/ (h.now) 1e9))
(fn valid-ms [n max] (and n (n:match "^%d+$") (<= 1 (tonumber n) max)))
(fn display [link opts images cpus]
  (local d (open-controller {:startup {} : cpus :peer opts.peer :automatic (> (or opts.automatic 0) 0)
                            :clock_ms (fn [] (// (h.now) 1000000)) :send (fn [data] (link:send data))
                            :receive (fn [n] (if (= n 0) "" (link:read n)))}))
  (local a d.actors)
  (set d.images images)
  (when d.automatic (set d.due (now)))
  (fn d.crash [] (link:crash d.pid) (set d.crashed true))
  (fn d.frame [i]
    (local actor (. a i))
    (when (not= actor.frame actor.previous)
      (set actor.pixels (and actor.frame (raster actor.frame)))
      (set actor.previous actor.frame))
    actor.pixels)
  (fn d.views []
    (collect [_ i (ipairs [1 2 3])] (let [surface (. a i :surface)]
                        (when (and (not= surface "") (d.frame i)) (values surface [(d.state i) (d.frame i)])))))
  (fn d.tick [?seconds ?epoch]
    (local start (now))
    (local epoch (or ?epoch (os.time)))
    (local t (os.date "*t" epoch))
    (local seconds (or ?seconds (+ (* t.hour 3600) (* t.min 60) (math.min 59 t.sec))))
    (assert (and (<= 0 seconds 86399) (<= 0 epoch) (< epoch (lshift 1 44))))
    (var mask 0) (var running false)
    (for [i 1 3]
      (when (not= (. a i :surface) "")
        (set mask (+ mask (lshift 1 (- i 1))))
        (when (> (. a i :left) 0) (set running true))))
    (d.exchange 4 (+ (lshift epoch 20) seconds (* mask 86400)))
    (var fast false)
    (for [i 1 3]
      (local actor (. a i))
      (when (and (not= actor.surface "") (> actor.left 0) (or (= actor.kind 0) (= actor.kind 2))) (set fast true)))
    (set d.due (if d.blocked (+ (now) 0.2)
                   (and running (> (. a 0 :left) 0)) (+ start (if fast (/ 1 60) 0.5)))))
  (fn d.control [text]
    (local parts (s.words text))
    (local [op name third fourth] parts)
    (local n (length parts))
    (local reserved {:nic true :ipv4 true :udp true :application true :display true :user true :sqlite true})
    (var valid (and op (or (not name) (v.valid name))))
    (each [_ word (ipairs parts)]
      (when (not (or (v.valid word) (word:match "^%d%d?%d?$"))) (set valid false)))
    (if (not (and valid
                  (match op
                    :start (and (= n 2) (not (. reserved name)))
                    :status (= n 1)
                    :epoch (= n 2)
                    :compact (= n 3)
                    (where (or :reserve :surrender)) (and (= n 5) (valid-ms third 250))
                    (where (or :give :grant)) (and (<= 5 n 8) (valid-ms fourth 250))
                    :inspect (and (<= 2 n 3) (> (or (. d.ports name) 0) 0) (= name (. a (. d.ports name) :name)))
                    :space (and (= n 2) (or (= name :outputs) (= name :station)))
                    (where (or :kill :present :hide :restart)) (>= n 2)
                    _ false))) :invalid
        (let [result (d.request text)]
          (when (or (= op :start) (= op :grant) (= op :give) (= op :kill) (= op :hide) (= op :restart) (= op :present))
            (set d.due (now)))
          result)))
  (fn d.book [op ?payer ?ms ?ref ?epoch ?actor ?target]
    (d.request (table.concat [:book op (or ?payer :user) (or ?ms 0) (or ?ref "-") (or ?epoch 1) (or ?actor :user) (or ?target 0)] " ")))
  (fn d.totals [payer]
    (collect [k v (string.gmatch (d.book 7 payer) "([%w_]+)=(%d+)")] k (tonumber v)))
  (fn d.collection [packet] (d.request :volume packet))
  (fn d.respond [conn ?funding ?line]
    (local text (or ?line (s.line conn 256 5000)))
    (local [op first second ms ref epoch actor target] (s.words text))
    (if (= op :volume)
        (let [n (math.tointeger (text:match "^volume (%d%d%d?%d?)$"))]
          (assert (<= 80 n 4048))
          (conn:send (d.collection (conn:read n))))
        (let [reply
              (if (= op :book)
                  (if (and (= 8 (length (s.words text))) (first:match "^%d+$") (or (<= 6 (tonumber first) 11) (= first "14"))
                           (v.valid second) (v.valid actor) (or (= ref "-") (v.valid ref))
                           (ms:match "^%d+$") (<= (tonumber ms) 1000000000) (epoch:match "^%d+$")
                           (math.tointeger epoch) (> (math.tointeger epoch) 0) (target:match "^[0-6]$"))
                      (d.request text) :invalid)
                  (and (= op :funding) ?funding) (do (?funding.reply (text:sub 9)) :ok)
                  (= text :startup) (d.request text)
                  (= text :network) (d.network 9)
                  (= text :collect-udp) (d.network 15)
                  (= op :udp)
                  (let [(port digits) (text:match "^udp (700[012]) (%d%d?%d?%d?)$")
                        n (tonumber digits)]
                    (if (and n (<= n 1472) (or (not= port "7002") (and d.peer d.peer.resident)))
                        (d.network 14 (+ n (lshift (- (tonumber port) 7000) 16)) nil nil nil nil (if (> n 0) (conn:read n) ""))
                        :invalid))
                  (d.control text))
              wait (reply:match "^submitted (%d+)$")]
          (if (and d.peer wait) (d.peer.notify conn (tonumber wait))
              (conn:send (.. reply "\n"))))))
  d)
(fn compile [body dir]
  (local unit (assert (body:match "([^/]+)%.adb$")))
  (local function-args ["./display/live-build.sh" "--space" unit dir (.. dir "/2.adb")])
  (p.write (.. dir "/2.unit") unit)
  (each [_ extension (ipairs ["adb" "ads"])]
    (local file (string.gsub body "%.adb$" (.. "." extension)))
    (when (or (= extension :adb) (h.info file))
      (local bytes (p.read file))
      (assert (<= 1 (length bytes) 65536))
      (p.write (.. dir "/2." extension) bytes)
      (when (= extension :ads) (table.insert function-args (.. dir "/2.ads")))))
  (p.run function-args 180))
(fn guest [ledger opts use]
  (local cpus (math.tointeger (or opts.cpus (os.getenv :CADET_CPUS) 4)))
  (assert (<= 4 cpus 36))
  (v.volume ledger false (fn [disk]
    (v.volume ledger true (fn [collection]
      (temporary (fn [dir]
        (when opts.program (compile opts.program dir))
        (install collection (and opts.program dir))
        (local args ["env" "-u" "CADET_DESKTOP_FD"])
        (when opts.cwd (p.extend args ["-C" opts.cwd]))
        (p.extend args [(.. "CADET_BOOT_MS=" (or opts.automatic 0)) (.. "CADET_COLLECTION_DISK=" collection)])
        (local pass (and opts.peer opts.peer.endpoint))
        (when pass (table.insert args (.. "CADET_DESKTOP_FD=" (pass:fd))))
        (p.extend args ["build/storage/store" :display disk (or opts.mode :hvf) (tostring cpus)])
        (with-open [link (h.spawn args pass)]
          (when pass (pass:close))
          (assert (link:ready 15000) "desktop did not boot")
          (local d (display link opts dir cpus))
          (local (ok err) (xpcall use debug.traceback d))
          (pcall link.finish link)
          (local result (link:wait 12))
          (assert ok err)
          (assert (= (not= result 0) (or d.crashed false)) "unexpected display shutdown status")))))))))
{: guest : raster : now}
