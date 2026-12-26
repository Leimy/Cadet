; Read a moving value
; Look at the bouncing balls. A Space holds named values. Here the simulation publishes the height of its first ball. Watch the frame number. Repeat this read with Up and Return.
(c.get :outputs :simulation)

; Make a price list
; Imagine a small document with three fields. A colon introduces a name in Fennel. Save seven units at six each. These changes live on the tour's temporary guest disk.
(do (c.new :prices) (c.put :prices :units 7) (c.put :prices :rate 6) (c.put :prices :note :draft) (c.show :prices))

; Give a clerk a working copy
; A fork remembers which version it came from. A binding tells the clerk where its local name :work points. The original stays open for edits.
(do (c.fork :prices :trial) (c.bind :clerk :work :trial) (c.bindings :clerk))

; Calculate a quote
; This Fennel function runs on the Mac. Its argument s gives it the bound Space. It leaves the price list alone. Expect a total of 42 in the fork.
(do (global quote-price (fn [s] (s.put :total (* (s.get :units) (s.get :rate))) (s.put :note :computed))) (c.run :clerk :work quote-price) (c.show :trial))

; What did 42 depend on?
; Each value below identifies an input version. Use c.reads for dependencies and c.history for a field’s past. Only reads through this tracked view count.
(c.reads :trial :total)

; Change the deal
; You delete the note and raise the rate to eight while the clerk still has its old copy. Compaction rolls the earlier edits into a snapshot. What should happen to the quote?
(do (c.remove :prices :note) (c.compact :prices) (c.put :prices :rate 8) (c.show :prices))

; Try to publish both changes
; Merge checks each field you select. Look for stale on the total and deleted on the note. Even though both copies were editable, publication can fail.
(c.merge :trial [:total :note])

; Redirect the same clerk
; Make a fresh fork. Change the binding and reuse the exact same calculation. Look for the new total of 56 and a note that belongs to the clerk.
(do (c.fork :prices :revised) (c.bind :clerk :work :revised) (c.run :clerk :work quote-price) (c.show :revised))

; Accept just the total
; Choose the total alone. Compare the published price list with the working copy. You can now inspect either one from Spaces.
(do (c.merge :revised [:total]) {:published (c.show :prices) :draft (c.show :revised)})

; Look inside Keel
; The clock and simulation run in separate guest address spaces. Keel checks grants and limits CPU time. The scheduler and drivers are user programs. Look for the sponsor and remaining microseconds.
(c.display :simulation)

; Restart a driver
; This step deliberately interrupts the guest console driver. Its supervisor starts a new execution. The prompt and your edits should survive. The tour uses its own guest.
(do (global old-driver (c.vsock)) (global old-boot (. (c.display) :boot)) (c.kill old-driver))

; Try the old handle again
; Expect stale. Reusing the old handle cannot stop the replacement. Check that the guest boot is unchanged and the quote is still 56. This tests one recovery path.
{:retry (c.kill old-driver) :same-boot (= old-boot (. (c.display) :boot)) :total (c.get :prices :total)}

; Measure your own Mac
; Time 101 warm display queries from the hosted shell through the guest and back. The middle sample is the median. The 96th is p95. This measures the entire request path, including other work.
(c.measure)
