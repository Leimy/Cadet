;; Disposable local Station unless a host is supplied explicitly.
(local h (require :host))
(local p (require :host.probe))
(local c (require :net.client))
(local t (require :display.harness))
(local v (require :display.volume))
(local opts ((require :net.options) {:legacy true :reboot true}))
(set opts.resident true)
(fn manage [action] (c.manage opts action))
(fn run [test]
  (t.temporary (fn [dir]
    (var proc nil)
    (local legacy (.. dir "/shared.sqlite"))
    (var original nil)
    (when opts.legacy
      (assert (not opts.host) "legacy fixture is local only")
      (v.sql legacy "CREATE TABLE identity(id TEXT PRIMARY KEY);
        INSERT INTO identity VALUES('1234567890abcdef1234567890abcdef');
        CREATE TABLE tip(key TEXT PRIMARY KEY,rev INTEGER UNIQUE NOT NULL,operation TEXT NOT NULL,value TEXT);
        INSERT INTO tip VALUES('old',19,'old-value','5'),('retired',24,'gone',NULL);")
      (set original (p.read legacy)))
    (when (not opts.host)
      (set opts.root dir)
      (local (owner first) (c.start opts))
      (set proc owner)
      (when original (assert (and (= first.space "1234567890abcdef1234567890abcdef") (= first.cursor 24)))))
    (fn restart [saved]
      (assert (= 0 saved.clients))
      (if proc
          (do (c.finish opts proc)
              (local (owner report) (c.start opts))
              (set proc owner) report)
          (do (assert (and opts.reboot (= :stopped (. (manage :stop) :status))))
              ((. (require :net.bundle) :start) opts.host saved.cpus opts.accel true))))
    (local (ok err) (xpcall test debug.traceback dir (and (or proc opts.reboot) restart)))
    (when proc (c.finish opts proc))
    (assert ok err)
    (when original (assert (= original (p.read legacy))) (print "PASS migrated legacy database unchanged")))))
(fn clients [dir names online use]
  (local desktops [])
  (fn open [i]
    (if (> i (length names)) (use desktops)
        (let [root (t.dir (.. dir "/" (. names i)))]
          (fn boot [?peer]
            (t.session root {:mode opts.accel :cpus 4 :peer ?peer} (fn [d]
              (set d.root root)
              (each [_ other (ipairs desktops)] (assert (not= d.boot other.boot)))
              (table.insert desktops d)
              (open (+ i 1)))))
          (if online (c.attach opts boot) (boot)))))
  (open 1))
{: opts : manage : run : clients}
