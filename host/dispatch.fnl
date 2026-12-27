(local p (require :host.probe))
(local s (require :host.suite))
;; Both four-CPU probes report three 16-word client accounts.
(fn clients [words first hz]
  (fcollect [i 1 3]
    (let [base (+ first (* 16 (- i 1)))
          [key available held spent wakes identity used _ state answer posted start finish batches canceled cpu]
          [(table.unpack words base (+ base 15))]]
      (assert (and (= key wakes 1) (= identity cpu i) (= held 0) (= state 3)
                   (= spent used) (= (+ available spent) (// hz 4))) i)
      {: spent : answer : posted : start : finish : batches : canceled})))
(fn activity [t irqs counts]
  (p.same (icollect [cpu (string.gmatch t.log "%[IRQ%] on CPU (%d+)")] cpu) (fcollect [i 1 irqs] "0"))
  (assert (= 4 (p.count t.log "handled as PSCI call")))
  (local cpus (collect [cpu (string.gmatch t.log "%[SVC%] on CPU (%d+)")] cpu true))
  (for [i 0 3] (assert (. cpus (tostring i))) (tset cpus (tostring i) nil))
  (assert (not (next cpus)))
  (each [key n (pairs counts)] (assert (= n (s.occurrences t.pcs (assert (. t.addr key)))) key)))
(fn jobs [code] (icollect [x (string.gmatch (string.format "%x" code) "%d")] (tonumber x)))
{: clients : activity : jobs}
