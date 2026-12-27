;; The owner holds the volume lock for the whole guest lifetime. Upgrade
;; closed legacy files in a disposable copy, never in the user's collection.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local temp (require :host.temporary))
(local magic (tonumber "3153465654444343" 16))
(local size 1048576)
(local limit 523776)
(local schema "PRAGMA page_size=1024;
CREATE TABLE IF NOT EXISTS items(name TEXT PRIMARY KEY,rev INTEGER NOT NULL,data BLOB NOT NULL,origin BLOB) WITHOUT ROWID;\n")
(fn sql [db text ?readonly]
  (local args ["/usr/bin/sqlite3" "-init" "/dev/null" "-batch" "-bail"])
  (when ?readonly (table.insert args "-readonly"))
  (table.insert args db)
  (local result (p.run args 15 nil (.. text "\n")))
  result)
(fn check [db]
  (assert (= (sql db "PRAGMA quick_check; PRAGMA foreign_key_check;" true) "ok\n") "damaged desktop database"))
(fn insert [name data ?origin]
  (assert (and (name:match "^[%w_.%-]+$") (<= 1 (length data) 65536)) (.. "invalid saved item " name))
  (when ?origin (assert (<= 1 (length ?origin) 65536) "invalid fork origin"))
  (string.format "INSERT INTO items VALUES('%s',1,x'%s',%s);\n" name (s.hex data)
                 (if ?origin (.. "x'" (s.hex ?origin) "'") "NULL")))
(fn from-ledger [source db]
  (each [_ suffix (ipairs ["" "-wal" "-journal"])]
    (local path (.. source suffix))
    (when (h.info path)
      (assert (= (h.info path) :file))
      (p.run ["cp" path (.. db suffix)])))
  (sql db "PRAGMA journal_mode=DELETE;")
  (check db)
  (assert (= "" (sql db "SELECT 1 FROM attempts WHERE space NOT GLOB ':display:*' LIMIT 1;" true)) "unrelated jobs on desktop ledger")
  (local updates ["BEGIN;"])
  (local rows (sql db "SELECT hex(space),revision,hex(chunk) FROM programs WHERE length(chunk)>0;" true))
  (each [row (rows:gmatch "[^\n]+")]
    (local (space rev image) (row:match "^(%x+)|(%d+)|(%x+)$"))
    (assert space "invalid desktop program")
    (local digest (assert (string.match (p.run ["shasum" "-a" "256"] 10 nil (s.unhex image)) "^%x+")))
    (assert (= 64 (length digest)))
    (table.insert updates (string.format "UPDATE programs SET chunk=x'%s' WHERE hex(space)='%s' AND revision=%s;" digest space rev)))
  (table.insert updates "COMMIT; PRAGMA page_size=1024; VACUUM;")
  (sql db (table.concat updates "\n"))
  (p.read db))
(fn valid [name] (and (<= (length name) 40) (name:match "^[a-z][a-z0-9%-]*$")))
(fn from-spaces [root db]
  (with-open [lock (h.lock (.. root "/.session"))]
    (local rows [schema "BEGIN;\n"])
    (local names (p.run ["find" root "-mindepth" "1" "-maxdepth" "1" "-print0"]))
    (each [path (names:gmatch "[^%z]+")]
      (local name (path:match "[^/]+$"))
      (local log (.. path "/space.log"))
      (local origin (.. path "/origin"))
      (if (or (name:match "^%.elf%-%w%w%w%w%w%w$") (name:match "^%.txt%-%w%w%w%w%w%w$"))
          (do (assert (= (h.info path) :file) "invalid saved object")
              (table.insert rows (insert name (p.read path))))
          (and (valid (string.gsub name "^ns_" "")) (or (= (h.info path) :dir) (= (h.info path) :link)) (h.info log))
          (do
            (assert (and (= (h.info path) :dir) (= (h.info log) :file) (or (not (h.info origin)) (= :file (h.info origin))))
                    "invalid saved Space")
            (local data (p.read log))
            (assert (= (data:find (.. "CadetSpace1 " name "\n") 1 true) 1) "invalid Space header")
            (table.insert rows (insert name (data:match "^(.*\n)") (and (h.info origin) (p.read origin)))))))
    (if (= (length rows) 2) ""
        (do (table.insert rows "COMMIT;") (sql db (table.concat rows)) (p.read db)))))
(fn save [target data]
  (local n (length data))
  (assert (<= n limit) "insufficient space on desktop volume")
  (local header (string.pack "<I8I8I8" magic n (bnot n)))
  (local tmp (assert (string.match (p.run ["mktemp" (.. target ".XXXXXXXX")]) "^(.+)\n$")))
  (local (ok err) (pcall (fn []
    (p.write tmp (.. header (string.rep "\0" 488) data (string.rep "\0" (- size n 512))))
    (h.sync tmp)
    (assert (os.rename tmp target))
    (h.sync (target:match "^(.+)/[^/]+$")))))
  (when (not ok) (os.remove tmp) (error err)))
(fn decode [image]
  (local (tag n inv) (string.unpack "<I8I8I8" image))
  (assert (and (= size (length image)) (= tag magic) (<= 0 n limit) (= inv (bnot n))) "invalid collection header")
  (image:sub 513 (+ 512 n)))
(fn clean [image]
  (assert (= (image:sub 524289 524800) (string.rep "\0" 512)) "unrecovered journal"))
(fn base [path collection]
  (local stem (string.gsub path "%.[^./]+$" ""))
  (if (not collection) stem (stem:match "/sponsors$") (string.gsub stem "/sponsors$" "/spaces") (.. stem ".spaces")))
(fn volume [legacy collection use]
  (local root (assert (legacy:match "^(.+)/[^/]+$")))
  (local stem (base legacy collection))
  (local target (.. stem ".raw"))
  (local marker (.. stem ".provisioned"))
  (assert (and (not= legacy target) (not= (h.info target) :link)) "expected dedicated desktop volume")
  (with-open [lock (h.lock (.. stem ".lock"))]
    (when (not (h.info target))
      (assert (not (h.info marker)) (.. "missing desktop " (if collection "Space volume" "ledger") ", restore " target))
      (temp (fn [dir]
        (local db (.. dir "/import.db"))
        (save target (if collection (from-spaces root db) (h.info legacy) (from-ledger legacy db) "")))))
    (local (kind n) (h.info target))
    (assert (and (= :file kind) (= size n)) "invalid desktop volume")
    (with-open [f (assert (io.open target :rb))]
      (assert (= magic (string.unpack "<I8" (f:read 8))) "missing volume header"))
    (when (not (h.info marker)) (p.write marker "") (h.sync root))
    (use target)))
(fn snapshot [legacy use]
  (local stem (base legacy false))
  (with-open [lock (h.lock (.. stem ".lock"))]
    (local image (p.read (.. stem ".raw")))
    (local data (decode image))
    (clean image)
    (assert (> (length data) 0))
    (temp (fn [dir]
      (local db (.. dir "/snapshot"))
      (p.write db data) (check db)
      (use (fn [text] (sql db text true)))))))
{: volume : snapshot : sql : check : save : decode : clean : insert : schema : valid}
