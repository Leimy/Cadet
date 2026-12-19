(fn [deps other stuck]
  (while stuck nil)
  (local ready (band deps 7))
  (local owner (rshift deps 3))
  (if (not= (band ready 6) 0)
      (if (> owner 0) owner
          (not= (band ready 2) 0) 2
          3)
      other 4
      (band ready 1)))
