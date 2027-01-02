;; Fennel bindings for the guest's website and REPL Spaces.
;; The guest owns all state, validates versions and returns the served head.
(local format "<I8I8I8I8I8c32c32c1024I8")
(local statuses [:ok :denied :missing :stale :conflict :exists :invalid :io-error :damaged])
(fn name [s]
  (assert (and (= :string (type s)) (<= 1 (length s) 32) (s:match "^[%w_-]+$")) "expected a short Space name")
  s)
(fn connect [exchange ?desktop]
  (fn send [op space ?expected ?body ?child ?environment ?parent]
    (assert (or (not ?desktop) ?environment) "choose :repl or its fork, or switch to Mac for desktop tools")
    (local text (or ?body ""))
    (assert (and (= :string (type text)) (<= (length text) 1024)) "expected text")
    (local (head bytes)
      (exchange (string.pack format op (or ?expected 0) (or ?parent 0) 0 (length text)
                             (name space) (if ?child (name ?child) "") text (if ?environment 1 0))))
    (local (code revision base _ size label branch body selected) (string.unpack format bytes))
    (assert (and (<= 0 code 8) (<= 0 size (if ?environment 1024 320))))
    (local result {:status (. statuses (+ code 1)) : head})
    (when (and (= code 0) (> revision 0))
      (set result.name (label:gsub "%z+$" ""))
      (set result.revision revision)
      (if ?environment
          (do
            (set result.payload (body:sub 1 size))
            (set result.branch (branch:gsub "%z+$" ""))
            (set result.selected (= selected 1)))
          (set result.index (body:sub 1 size)))
      (when (> base 0) (set result.base base)))
    result)
  (fn show [space] (send 3 space))
  (fn current [space]
    (local row (show space))
    (assert row.revision (.. space " is " row.status))
    row.revision)
  (fn save [space html ?expected]
    (assert (= (type html) :string))
    (send 4 space (or ?expected (current space)) html))
  (fn publish [space html ?expected]
    (assert (= space :site))
    (save space html ?expected))
  (fn text [space key ?html ?expected]
    (assert (= key :index) "the site Space has one key, :index")
    (if ?html (save space ?html ?expected) (. (show space) :index)))
  (fn fork [parent child] (send 2 parent (current parent) nil child))
  (fn merge [child keys ?expected]
    (assert (and (= (length keys) 1) (= (. keys 1) :index)) "select [:index]")
    (send 5 child (or ?expected (current child))))
  (local mount (if ?desktop {:head 1 :status :ok} (send 0 :site)))
  (assert (and (= mount.status :ok) (> mount.head 0)) (.. "Cannot mount site. " mount.status))
  (values {: show : text : publish : fork : merge} mount.head send))
connect
