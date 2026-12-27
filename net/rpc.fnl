;; A single guest CS1 request. Loss injection discards the actual UDP reply.
(local h (require :host))
(local s (require :host.stream))
(fn submit [d text ?lose]
  (local tag (.. "CS1 " (s.hex (h.key)) " "))
  (local data (.. tag text))
  (when ?lose (d.peer.drop (+ 1 (. (d.peer.counts) :rx 1))))
  (var answer (d.network 14 (+ (length data) 131072) nil nil nil nil data))
  (fn collect-reply []
    (if ?lose
        (do (assert (d.peer.wait (fn [stats] stats.discarded) 5000))
            (assert (string.match (d.network 15) "^blocked 1")) :lost)
        (let [deadline (+ (h.now) 5000000000)]
          (while (not (answer:find "^data "))
            (assert (< (h.now) deadline) answer)
            (h.poll [] 5) (set answer (d.network 15)))
          (local response (s.unhex (answer:sub 6)))
          (assert (= (response:sub 1 (length tag)) tag))
          (response:sub (+ 1 (length tag))))))
  collect-reply)
(fn rpc [d text ?lose] ((submit d text ?lose)))
{: submit : rpc}
