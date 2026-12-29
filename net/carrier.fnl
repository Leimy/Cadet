;; Keep at most one partial frame per attachment.
(local host (require :host))
(local eth (require :net.frame))
(local fmt ">I8I2B")
(local part 1200)
(fn pieces [index frame]
  (local n (length frame))
  (assert (<= 60 n 1514))
  (fcollect [offset 0 (- n 1) part]
    (.. (string.pack fmt index n (// offset part)) (frame:sub (+ offset 1) (+ offset part)))))
(fn assembly [] {:index 0 :parts {}})
(fn accept [a packet]
  (when (>= (length packet) (string.packsize fmt))
    (local (index n i start) (string.unpack fmt packet))
    (local offset (* i part))
    (when (and (= index a.index) (<= 60 n 1514) (or (not a.n) (= a.n n))
               (< offset n) (= (- (+ 1 (length packet)) start) (math.min part (- n offset))))
      (set a.n n)
      (tset a.parts i (or (. a.parts i) (packet:sub start)))
      (when (and (. a.parts 0) (or (<= n part) (. a.parts 1)))
        (local frame (.. (. a.parts 0) (or (. a.parts 1) "")))
        (set a.parts {}) (set a.n nil) (set a.index (+ 1 index))
        frame))))
(fn signed [key direction packet] (.. (host.hmac key (.. direction packet)) packet))
(fn verified [key direction packet]
  (local body (packet:sub 33))
  (when (host.hmac key (.. direction body) (packet:sub 1 32)) body))
;; Paired workers use a second ordered stream. Preserve the authenticated
;; packet boundaries and sequence checks used by the datagram carrier.
(fn put [link framed packet]
  (link:send (if framed (string.pack ">s2" packet) packet)))
(fn get [link framed]
  (if framed
      (let [size (string.unpack ">I2" (link:read 2))]
        (assert (<= 32 size 2048))
        (link:read size))
      (link:recv 2048)))
(fn route [link] {: link :token (host.key) :assembly (assembly) :rx [0 0] :tx [0 0]})
(fn switch [] {:serial 1 :waiting {} :pending 0 :peak 0 :late 0})
(fn record [trace frame request]
  (local [index crc] trace)
  (eth.observe frame request index true)
  (tset trace 1 (+ 1 index)) (tset trace 2 (host.crc frame crc))
  index)
;; Paired attachments have no plaintext fallback. Likewise, local routes
;; cannot introduce a key exchange on the paired port.
(fn check-route [r frame request index]
  (local port (string.unpack ">I2" frame (if request 37 35)))
  (assert (= (= port 7003) (or r.sealed false)) "wrong Station transport")
  (when r.sealed
    (assert (if (= index 0)
                (and (= (length frame) 94)
                     (if request (= (frame:sub 43 46) "CK2?")
                         (or (= (frame:sub 43 46) "CK2!") (= (frame:sub 43 46) "CK2-"))))
                (and (= (frame:byte 43) (if request 0xd1 0xd2))
                     (= (string.unpack ">I4" frame 44) index)))
            "expected encrypted guest record")))
(fn admit [s r packet]
  (local body (verified r.token :request packet))
  (if (= body :hello)
      (do (put r.link r.framed (signed r.token :reply :ready)) (set r.verified true) nil)
      (and r.verified (not r.pending) body)
      (let [frame (accept r.assembly body)]
        (when frame
          ;; A guest answers the Ethernet source. Never reuse a return address.
          (assert (< s.serial (- (lshift 1 40) 1)) "return addresses exhausted")
          (check-route r frame true (. r.rx 1))
          (record r.rx frame true)
          (set s.serial (+ 1 s.serial))
          (set r.pending (string.pack ">BI5" 2 s.serial))
          (tset s.waiting r.pending r)
          (set s.pending (+ 1 s.pending))
          (set s.peak (math.max s.peak s.pending))
          (.. (frame:sub 1 6) r.pending (frame:sub 13))))))
(fn detach [s r]
  (when r.pending
    (tset s.waiting r.pending nil) (set r.pending nil)
    (set s.pending (- s.pending 1))))
(fn deliver [s bytes]
  (local r (. s.waiting (bytes:sub 1 6)))
  (if (not r) (set s.late (+ 1 s.late))
      (let [frame (.. eth.client (bytes:sub 7))
            index (record r.tx frame false)]
        (check-route r frame false index)
        (detach s r)
        (each [_ packet (ipairs (pieces index frame))]
          (put r.link r.framed (signed r.token :reply packet))))))
{: put : get : fmt : pieces : assembly : accept : signed : verified : route : switch : admit : detach : deliver : record}
