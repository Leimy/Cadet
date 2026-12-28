;; Read the persistent desktop collection in a single REPL turn. Only
;; these four bounded values travel to the image Station, never code.
(fn [c exists draft]
  (fn settings [name]
    (assert (= :orbit (c.get name :stage)) (.. name " needs :stage :orbit"))
    (fn number [field minimum]
      (local n (math.tointeger (c.get name field)))
      (assert (and n (<= minimum n 12))
              (.. name " needs an integer " field " from " minimum " to 12"))
      n)
    (.. (number :light 0) "_" (number :camera 7)))
  (when (and (= draft :relit) (not (exists :scene)) (not (exists draft)))
    (c.new :scene)
    (c.put :scene :stage :orbit)
    (c.put :scene :camera 8)
    (c.put :scene :light 2))
  (when (and (= draft :relit) (exists :scene) (not (exists draft)))
    (settings :scene)
    (c.fork :scene draft)
    (c.put draft :light (if (= (tonumber (c.get :scene :light)) 10) 2 10)))
  (assert (exists draft) "Enter the name of a saved scene fork.")
  (local parent (. (c.info draft) :parent))
  (assert parent (.. draft " must be a fork. Existing Spaces are left unchanged."))
  {:name draft : parent :rows [] :scene (.. (settings parent) "_" (settings draft))})
