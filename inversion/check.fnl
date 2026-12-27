;; Each nibble names one dispatch. 1..3 are compiler payers, 4 the competitor.
(local p (require :host.probe))
(local s (require :host.suite))
(local d (require :host.dispatch))
(local opts (s.config))
(local names [:plain :inherit :moved :low :drop :retain :late :latecut])
(local orders {:plain 0x114123 :inherit 0x111243 :moved 0x111342 :low 0x114123
               :drop 0x111412 :retain 0x111124 :late 0x11142 :latecut 0x111224})
(s.same-images "build/inversion" names
  (fn [img] (.. (string.sub img 1 12288) (string.sub img 12297 12300) (string.sub img 12305))))
(fn run [engine name ?trace]
  (local timed (= name :latecut))
  (local delayed (or timed (= name :late)))
  (local canceled (or delayed (= name :retain) (= name :drop)))
  (local (w t a) (s.guest engine (.. "build/inversion/" name)
                          {:cpus 4 :size 89 :quiet (not ?trace)
                           :log (and (not canceled) "build/inversion/trace.log")}))
  (local [gate hz owner order rejected irq cut medium last] [(table.unpack w 7 15)])
  (local [third request commit sgi scheduler mask holder before after pc] [(table.unpack w 64 73)])
  (local [epoch active pending tag at-irq received interrupted remaining offset release deadline
          preserved control second-cut checked milestone] [(table.unpack w 74)])
  (assert (and (> hz 0) (= order (. orders name)) (= owner 0) (= rejected 1) (= irq (if timed 2 1))
               (>= medium (// hz 125))))
  (local jobs (d.jobs order))
  (local n (length jobs))
  (assert (and (= epoch n) (= active pending 0) (= third (. w 3)) (= last (. w n))))
  (for [i (+ n 1) 6] (assert (= 0 (. w i))))
  (for [i 2 n] (assert (<= (. w (- i 1)) (. w i))))
  (assert (>= (- cut (. w 2)) (// hz 1000)))
  (if delayed
      (do
        (assert (and (< third request) (<= request commit) (< commit release) (<= release received checked)
                     (= tag 3) (= at-irq (if timed 4 5)) (= interrupted 2)
                     (> remaining 0) (<= remaining milestone) (= milestone (- 0x800000 256))
                     (s.loop-pc offset 0 8) (= control 1) (= preserved deadline) (< checked deadline)
                     (= (not= second-cut 0) timed) (= sgi scheduler mask holder after pc 0)))
        (when timed (assert (and (< (. w 4) release) (<= deadline second-cut) (< second-cut (. w 5))))))
      canceled
      (assert (and (= tag at-irq 3) (= received sgi) (= checked 0)
                   (< third request) (<= request commit sgi scheduler (. w 4))
                   (= mask 3) (= holder 1) (< 0 after before) (s.loop-pc pc 0 8)))
      (assert (= request commit sgi scheduler mask holder after pc tag received 0)))
  (local entries (d.clients w 16 hz))
  (local build-done (. entries 1 :finish))
  (each [i row (ipairs entries)]
    (assert (> row.batches 0))
    (if (and canceled (= i 3))
        (assert (and (= row.spent row.answer row.start 0) (= row.canceled 1)
                     (<= gate row.posted) (< row.posted third) (<= commit row.finish)
                     (or (not delayed) (< row.finish build-done))))
        (do
          (assert (and (= row.canceled 0) (> row.spent 0) (> row.posted 0)
                       (<= row.posted row.start) (< row.start row.finish)
                       (= row.answer (+ i 17 (s.triangle (if (or (= i 1) delayed) 0x800000 1024))))))
          (if (= i 1)
              (assert (and (< row.start gate) (<= gate cut) (< cut row.finish) (>= (- cut gate) (// hz 1000))))
              (assert (and (<= gate row.posted) (< row.posted build-done) (<= build-done row.start)
                           (<= row.spent (- row.finish row.start)))))
          ;; Reconstruct elapsed ticks from the individual dispatch intervals.
          (local starts (icollect [j job (ipairs jobs)] (when (= job i) (. w j))))
          (local ends (if (= i 1) [gate cut] []))
          (when (and (= i 1) canceled (not delayed)) (table.insert ends sgi))
          (when (and (= i 2) timed) (table.insert ends second-cut))
          (table.insert ends row.finish)
          (assert (and (<= row.start (. starts 1)) (= (length starts) (length ends))
                       (= row.spent (- (s.sum ends) (s.sum starts))))))))
  (when delayed
    (assert (and (<= build-done (. entries 2 :start)) (< (. entries 2 :start) release)
                 (<= release received checked) (< checked (. entries 2 :finish)))))
  (when t
    (local extra (if canceled 1 0))
    (d.activity t (+ irq extra)
                {:scheduler 1 :client 3 :spare 3 :received 3 :compiler 1 :cut 1 :refused 1
                 :receive_next (- 2 extra) :other 1 :withdrawn extra :reconsider (- n 2)})
    (assert (= (+ 1 irq extra (if delayed 1 0))
               (s.sum (icollect [_ k (ipairs [0 4 8])] (s.occurrences t.pcs (+ a.build_loop k)))))))
  (fn us [x] (/ (* x 1e6) hz))
  (if delayed [(us (- received commit)) (us (- checked received)) (if timed (us (- second-cut deadline)) 0)]
      canceled (icollect [_ x (ipairs [commit sgi scheduler (. w 4)])] (us (- x request)))
      (let [r (. entries (if (= name :moved) 3 2))]
        [(/ (* (- r.finish r.posted) 1000) hz) (us r.spent) (/ (* (. entries 1 :spent) 1000) hz)
         (/ (* medium 1000) hz) (s.sum (icollect [_ e (ipairs entries)] e.batches))
         (if (<= (math.max (. entries 2 :posted) (. entries 3 :posted)) cut) 1 0)])))
(when (= opts.engine :tcg)
  (each [_ name (ipairs [:inherit :drop :retain :late :latecut])] (run opts.engine name true)))
(local extra {})
(s.samples opts names
  (fn [engine name]
    (local row (run engine name))
    (tset extra name (if (= 4 (length row)) (math.max (or (. extra name) 0) (. row 4))
                         (+ (or (. extra name) 0) (or (. row 6) 0))))
    row)
  (fn [name row]
    (local fmt (if (= 3 (length row)) "withdrawal to IRQ %.3f us handler %.3f us deadline preserved, lag %.3f us"
                   (= 4 (length row)) "claim %.3f us IRQ %.3f us EL0 %.3f us dispatch %.3f us max %.3f us"
                   "response %.3f ms own %.3f us build %.3f ms medium %.3f ms batches %g posted by IRQ %d"))
    (when (= (length row) 6) (table.remove row))
    (table.insert row (. extra name))
    (p.printf (.. "%-8s PASS order %x " fmt) name (. orders name) (table.unpack row))))
