;; Only the script's own queries run here. Never open a guest block image.
(local p (require :host.probe))
(local host (require :host))
(local null {})
(fn query [sql]
  (assert (= (length arg) 1) "pass the path to sponsors.sqlite")
  (local rows (p.run ["sqlite3" "-batch" "-readonly" "-init" "/dev/null" "-json" (. arg 1) sql]))
  (if (= rows "") [] (host.json rows)))
(fn first [sql] (. (query sql) 1))
(fn json [v]
  (if (or (= v nil) (= v null)) "null"
      (= (type v) :string)
      (.. "\"" (string.gsub v "[%c\"\\<]" (fn [c] (string.format "\\u%04x" (string.byte c)))) "\"")
      (= (math.type v) :float) (string.format "%.17g" v)
      (not= (type v) :table) (tostring v)
      (or (. v 1) (not (next v))) (.. "[" (table.concat (icollect [_ x (ipairs v)] (json x)) ",") "]")
      (.. "{" (table.concat (icollect [k x (pairs v)] (.. (json k) ":" (json x))) ",") "}")))
(fn render [file vars]
  (local text (string.gsub (p.read file) "@(%a+)@" (fn [key] (assert (. vars key)))))
  (io.write text))
{: query : first : json : null : render}
