;; Seed two ordinary Spaces. Recompute uses the stored source from here on.
(fn [c prices draft]
  (c.new prices)
  (c.put prices :units 7)
  (c.put prices :rate 6)
  (c.put prices :note :draft)
  ;; Keep the example's range check in the recipe. Dividing back catches
  ;; a wrapped product. A nil return leaves the old result untouched.
  (c.define prices :total "(fn [s] (let [a (s.get :units) b (s.get :rate) n (* a b)] (when (and (>= a 0) (>= b 0) (or (= a 0) (= b (// n a)))) n)))" :manual)
  (c.fork prices draft)
  (c.fund draft :total :billing 5000)
  (assert (= 42 (. (c.recompute draft :total) :last)))
  (c.put draft :memo :private)
  (c.put draft :note :computed)
  (c.remove prices :note)
  (c.compact prices)
  (c.put prices :rate 8)
  draft)
