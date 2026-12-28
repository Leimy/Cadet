;; Run with ./spaces/repl.sh --fresh linda/packing.fnl
(local c cadet)
(c.new :packing)
(local t ((. (require :linda.tuples) :open) c :packing))

(fn packer [who]
  (fn []
    (local [_ _ capacity] (t.rd [:carton :widgets t.int]))
    (local [_ depot units] (t.in [:pick t.any t.int]))
    (local boxes (math.ceil (/ units capacity)))
    (print who :picked units :for depot :boxes boxes)
    (t.out [:packed depot units boxes who])))

(fn dispatch []
  (local [_ _ a x] (t.rd [:packed :east t.int t.int t.any]))
  (local [_ _ b y] (t.rd [:packed :west t.int t.int t.any]))
  (print (+ a b) :widgets :in (+ x y) :cartons)
  (assert (and (= 35 (+ a b)) (= 4 (+ x y)))))

(fn orders []
  (t.out [:pick :east 25])
  (t.out [:pick :west 10]))

;; Both packers can read this fact. They wait for work before orders arrive.
(t.out [:carton :widgets 10])
(t.run [dispatch (packer :nia) (packer :sol) orders])
(assert (not (t.rdp [:pick t.any t.any])))
(assert (t.rdp [:carton :widgets 10]))
