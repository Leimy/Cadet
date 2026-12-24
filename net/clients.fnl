;; Each client begins on UDP port 40001. Only the request data differ.
(local c cadet)
(local n (c.network))
(assert (and n.peer.resident (not n.peer.failed) (not= n.boot n.peer.boot)))
(c.deposit :client 400 :setup)
(each [_ actor (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel actor :client 100 actor) :status))))
(for [i 1 12]
  (local body (.. n.boot "/" i (string.rep (string.char 0 255 10 42) 320)))
  (var r (c.udp (if (= (% i 2) 1) 7001 7000) body))
  (for [k 1 100 &until (not= :table (type r))]
    (assert (and (= r.status :pending) r.pending))
    (os.execute "sleep 0.02")
    (set r (c.udp)))
  (assert (= r (if (= (% i 2) 1) (string.upper body) body))))
(local after (c.network))
(assert (and (= 12 after.sent after.frames after.received)
             (= after.peer.boot n.peer.boot) (= n.boot (. (c.display) :boot))))
(print "PASS independent client" n.boot "12 matches on" n.peer.boot)
