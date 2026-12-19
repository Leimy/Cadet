;; Only use a fresh, disposable collection for the guest fixture.
(assert (= 0 (. (cadet.info :main) :cursor)))
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.define :main :total "(fn [s] (* (s.get :units) (s.get :rate)))")
(cadet.compact :main)
(cadet.fork :main :guest)
(fn save [path text]
  (local out (assert (io.open (.. "build/formula/" path) :w)))
  (assert (out:write text))
  (assert (out:close)))
(save "total.fnl" (. (cadet.formula :guest :total) :source))
(save "inputs.h" (string.format "#define UNITS %d\n#define RATE %d\n"
                                (cadet.get :guest :units) (cadet.get :guest :rate)))
