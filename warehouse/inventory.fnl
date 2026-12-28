;; Trusted owner of one Station lot and one non-cloned laptop disk.
;; Only the returned clerk closure is needed at the sales counter.
(local h (require :host))
(local {: rpc} (require :net.rpc))
(local codes {0 :applied 1 :duplicate 2 :stale 3 :conflict 4 :short 5 :closed 6 :invalid 7 :snapshot})
(fn accepted [r] (or (= r.status :applied) (= r.status :duplicate)))
(fn identity [d]
  (local sid (assert (string.match (rpc d "read 0 0") "^(%x+) ")))
  (assert (= 32 (length sid))) sid)
(fn station [d sid op who gen id qty ?lose ?items]
  (assert d.peer "offline")
  (local request (string.format "widgets %s %d %d %d %d %d" sid op who gen id qty))
  (local response (rpc d (if (and ?items (next ?items)) (.. request " " (table.concat ?items "-")) request) ?lose))
  (if (= response :lost) {:status :lost}
      (let [(code epoch held sold orders) (response:match "^(%d+) (%d+) (%d+) (%d+) (%d+)$")]
        {:status (assert (. codes (tonumber code)) response) :epoch (tonumber epoch)
         :held (tonumber held) :sold (tonumber sold) :orders (tonumber orders)})))
(fn wallet [d sid op who gen id qty]
  (local reply (d.collection (string.pack "<I8I8I8I8c48I8I8I8I8I8" 17 0 0 40 sid op who gen id qty)))
  (assert (= (length reply) (if (= op 4) 180 80)) "wallet unavailable or belongs to another Station")
  (local (rc code n epoch holder phase granted sold orders last)
    (string.unpack "<I8I8I8I8I8I8I8I8I8I8" reply))
  (assert (and (= rc 0) (= n (- (length reply) 24))))
  {:status (assert (. codes code)) : epoch : holder :phase (. {0 :empty 1 :active 2 :sealed} phase)
   : granted : sold : orders : last
   :items (if (= op 4) [(string.byte reply 81 (+ 80 orders))] [])})
(fn open [d sid]
  (fn balance [] (wallet d sid 0 0 0 0 0))
  (fn stock [] (station d sid 0 0 0 0 0))
  (fn allocate [epoch qty ?lose]
    (local prior (balance))
    ;; A new allocation would replace the Station's one close receipt.
    (assert (or (= prior.phase :empty) (and (= prior.phase :active) (= prior.epoch epoch)))
            "finish the previous settlement first")
    (local holder (if (> prior.holder 0) prior.holder
                      (+ 1 (band (string.unpack "<I8" (h.key)) 0x3fffffffffffffff))))
    (assert (accepted (wallet d sid 1 holder 0 0 0)))
    (local issued (station d sid 1 holder epoch 0 qty ?lose))
    (if (accepted issued) (wallet d sid 2 holder epoch 0 qty) issued))
  (fn clerk [epoch]
    (local w (balance))
    (assert (and (= w.phase :active) (= epoch w.epoch)))
    (fn [order qty]
      (local r (wallet d sid 3 w.holder epoch order qty))
      {:status r.status : epoch : order : qty :sold r.sold}))
  (fn seal [epoch] (wallet d sid 4 (. (balance) :holder) epoch 0 0))
  (fn settle [epoch ?lose]
    (local w (seal epoch))
    (assert (and (accepted w) (= w.phase :sealed)) "no sealed grant")
    (local receipt (station d sid 2 w.holder epoch 0 w.sold ?lose w.items))
    (when (accepted receipt)
      (assert (accepted (wallet d sid 5 w.holder epoch 0 w.sold))))
    receipt)
  {: balance : stock : allocate : clerk : seal : settle})
{: open : identity : station : wallet}
