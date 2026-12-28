;; One serialized desktop turn resolves names. Workers see only values.
(local g (dofile "mac/geometry.lua"))
(fn install [c exists label fresh]
  (fn sphere [name x y z radius material]
    (label name)
    (assert (not (exists name)) (.. name " already exists"))
    (g.pack {:kind :sphere : x : y : z : radius : material} name)
    (c.new name)
    (each [k v (pairs {: x : y : z : radius : material})] (c.put name k v))
    (c.put name :kind :sphere)
    name)
  (fn orrery []
    ;; Make a real desktop Space per sphere. Only create the two named
    ;; scenes when the starter is requested. Never replace a user's data.
    (local parent (fresh :rings))
    (local make ((. (require :fennel) :dofile) "mac/orrery.fnl"))
    (local links [])
    (each [i b (ipairs (make))]
      (table.insert links (sphere (fresh (.. "bead-" i)) b.x b.y b.z b.radius b.material)))
    (c.new parent)
    (each [key v (pairs {:stage :orbit :light 2 :camera 8 :objects :linked})] (c.put parent key v))
    ;; The ordinary desktop journal has an eight-event tail. Checkpoint
    ;; only the example being created, never a user's existing scene.
    (each [i name (ipairs links)]
      (when (= 0 (% (+ i 3) 8)) (c.compact parent))
      (c.put parent (string.format "object-%03d" i) name))
    (c.compact parent)
    (local core (fresh :silver-core))
    (c.fork (. links 1) core)
    (c.put core :material :ice)
    (c.fork parent :orrery)
    (c.put :orrery :object-001 core)
    (c.put :orrery :light 10))
  (fn pair [draft]
    (local cache {})
    (fn read [name]
      (label name)
      (assert (exists name) (.. "Missing object Space " name))
      (when (not (. cache name))
        (local b (c.show name))
        (g.pack b name)
        (tset cache name b))
      (. cache name))
    (fn slots [rows]
      (local keys [])
      (each [k (pairs rows)]
        (assert (not= k "object-") "Give each object slot a name after object-")
        (when (k:match "^object%-.+") (table.insert keys k)))
      (table.sort keys)
      keys)
    (fn settings [name]
      (local rows (c.show name))
      (assert (= rows.stage :orbit) (.. name " needs :stage :orbit"))
      (local keys (slots rows))
      (var count (length keys))
      (when (not rows.objects)
        (each [i (ipairs g.starter)]
          (when (not (. rows (.. "object-" i))) (set count (+ count 1)))))
      (assert (<= count g.limit) (.. name " has more than " g.limit " spheres"))
      (local objects (icollect [_ key (ipairs keys)] (read (. rows key))))
      (g.check {:light rows.light :camera rows.camera : objects} name))
    ;; Preview 5 had no links. The marker distinguishes a deliberately
    ;; empty scene from an old one, even after the last link is removed.
    (local defaults {})
    (fn prepare [name]
      (settings name)
      (when (not (c.get name :objects))
        ;; An old fork may already have an additional link. Preserve it
        ;; and any explicit replacements for the three implicit slots.
        (each [i b (ipairs g.starter)]
          (local key (.. "object-" i))
          (when (not (c.get name key))
            (when (not (. defaults i))
              (tset defaults i (sphere (fresh (.. "orbit-" b.material))
                                       b.x b.y b.z b.radius b.material)))
            (c.put name key (. defaults i))))
        (c.put name :objects :linked)))
    (when (and (= draft :orrery) (not (exists draft))) (orrery))
    (local demo (or (= draft :relit) (= draft :fourth)))
    (when (and demo (not (exists :scene)) (not (exists draft)))
      (c.new :scene)
      (c.put :scene :stage :orbit)
      (c.put :scene :camera 8)
      (c.put :scene :light 2))
    (when (and demo (not (exists draft)))
      (prepare :scene)
      (if (= draft :relit)
          (do (c.fork :scene draft)
              (c.put draft :light (if (= (c.get :scene :light) 10) 2 10)))
          (do
            (assert (and (< (length (. (settings :scene) :objects)) g.limit)
                         (not (c.get :scene :object-moon))) "Choose another scene fork and a free slot.")
            (local moon (sphere (fresh :orbit-moon) 2650 8450 0 1536 :lagoon))
            (c.fork :scene draft)
            (c.put draft :object-moon moon))))
    (assert (exists draft) "Enter the name of a saved scene fork.")
    (local parent (. (c.info draft) :parent))
    (assert parent (.. draft " must be a fork. Existing Spaces are left unchanged."))
    (settings draft)
    (prepare parent)
    (prepare draft)
    {:name draft : parent :rows [] :scene (g.encode (settings parent) (settings draft))})
  {: sphere : pair})
install
