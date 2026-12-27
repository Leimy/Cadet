;; In one-instruction TCG mode remove stopped blocks and compare actual
;; executed paths, including the controller's exception return.
(local p (require :host.probe))
(local s (require :host.suite))
(fn extract [section vector insns required]
  (local pcs [])
  (each [line (string.gmatch section "[^\n]+")]
    (if (string.match line "^Trace ")
        (table.insert pcs (tonumber (string.match line "%[%w+/(%w+)/") 16))
        (string.match line "^Stopped execution of TB chain before")
        (assert (= (table.remove pcs) (tonumber (string.match line "%[(%w+)%]") 16)))))
  (assert (= (. pcs 1) vector))
  (local seen {})
  (each [_ pc (ipairs pcs)] (assert (not (. seen pc)) "loop in trace") (tset seen pc true))
  (each [_ addr (ipairs required)] (assert (= 1 (s.occurrences pcs addr))))
  (local rows (icollect [_ pc (ipairs pcs)] (assert (. insns pc) pc)))
  (assert (string.find (. rows (length rows)) "eret"))
  rows)
(fn between [text first last]
  (local (_ pos) (string.find text first 1 true))
  (local finish (assert (string.find text last pos true)))
  (string.sub text (+ pos 1) (- finish 1)))
(fn compare [file t ?close]
  (local a t.addr)
  (local begin (string.format "...with ELR %#x\n" (if ?close a.cancel_return a.closed)))
  (local finish (string.format "Exception return from AArch64 EL1 to AArch64 EL0 PC %#x" (if ?close a.received a.closed)))
  (assert (= 1 (p.count t.log begin)))
  (local insns {})
  (each [line (string.gmatch (p.read (.. file ".dis")) "[^\n]+")]
    (local ip (string.match line "^%s*(%x+):%s+%x%x%x%x%x%x%x%x%s"))
    (when ip (tset insns (tonumber ip 16) line)))
  (local required [a.credit__revoke])
  (when ?close (table.insert required (assert (. a ?close))))
  (local path (extract (between t.log begin finish) 0x40080c00 insns required))
  (p.write (.. file ".path") (.. (table.concat path "\n") "\n"))
  (local core [])
  (var count 0)
  (when ?close
    (local irq (extract (between t.log "[IRQ]" "Exception return") 0x40080c80 insns [a.credit__charge]))
    (set count (length irq))
    (p.write (.. file ".irq") (.. (table.concat irq "\n") "\n"))
    ;; The second allowed PC range has four extra diagnostic instructions.
    (var skip nil)
    (each [i row (ipairs irq)]
      (when (and (not skip) (string.find row "<cleanup_busy>" 1 true)) (set skip i))
      (when (or (not skip) (>= i (+ skip 4))) (table.insert core row))))
  (p.printf "%s PASS %d SVC instructions, %d IRQ instructions" file (length path) count)
  (values path core))
(fn suite [dir opts cases steps run report ?close]
  (fn sample [engine name]
    (local file (.. "build/" dir "/" name))
    (local (words t a) (s.guest engine file {:timeout 6 :cpus (if (= name :smp) 2 1)
                                            :log (and (= engine :steps) (.. "build/" dir "/steps.trace"))}))
    (local row (run name words a t))
    (if (= engine :steps) (compare file t ?close) row))
  (if (= opts.engine :steps)
      (do
        (var reference nil)
        (var baseline nil)
        (each [_ name (ipairs steps)]
          (local (path core) (sample :steps name))
          (when reference (p.same path reference) (p.same core baseline))
          (set reference path) (set baseline core)))
      (s.samples opts cases sample report)))
suite
