;; Only inspect a copy of the guest ledger after the VM shuts down.
(local p (require :host.probe))
(local f (require :host.fixture))
(local host (require :host))
(fn sql [db query ?write]
  (local cmd ["sqlite3" "-batch" "-bail" "-init" "/dev/null"])
  (when (not ?write) (table.insert cmd "-readonly"))
  (local result (p.run (p.extend cmd [db query])))
  result)
(fn inspect [dir guest]
  (local hosted (.. dir "/sponsors.sqlite"))
  (local db (if guest (.. dir "/inspect.db") hosted))
  (when guest
    (f.missing hosted)
    (local raw (p.read (.. dir "/sqlite.raw")))
    (assert (= (string.sub raw 1572865 1573376) (string.rep "\0" 512)) "active journal")
    (p.write db (string.sub raw 1049089 1572864)))
  (assert (= "ok\n" (sql db "PRAGMA integrity_check")))
  (fn query [q] (sql db q)))
(fn command [path op ...] ["build/storage/store" op path ...])
(fn store [path op ...]
  (local out (p.run (command path op ...) 10))
  (string.match out "^%S+"))
(fn abort [path message op ...]
  (local (_ _ status err) (host.run (command path op ...) 10))
  (assert (and (not= status 0) (or (not message) (string.find err message 1 true))) err))
(fn race [commands]
  ;; Launch the whole group before observing any response.
  (local children [])
  (local (ok result)
    (xpcall (fn []
              (each [_ cmd (ipairs commands)] (table.insert children (host.spawn cmd)))
              (icollect [_ c (ipairs children)]
                (do (assert (c:ready 10000))
                    (var code "")
                    (var ch (c:read 1))
                    (while (not (string.match ch "%s"))
                      (set code (.. code ch))
                      (set ch (c:read 1)))
                    (assert (= 0 (c:wait 10)))
                    code))) debug.traceback))
  (each [_ c (ipairs children)] (c:close))
  (assert ok result)
  result)
{: sql : inspect : command : store : abort : race}
