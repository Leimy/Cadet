(local host (require :host))
(local r (require :host.report))
(fn line [conn ?size ?ms]
  (local deadline (+ (host.now) (* 1000000 (or ?ms 20000))))
  (local bytes [])
  (var done false)
  (for [i 1 (or ?size 65536) &until done]
    (local left (// (- deadline (host.now)) 1000000))
    (assert (and (> left 0) (conn:ready left)) "control endpoint timed out")
    (local byte (conn:recv 1))
    (assert (not= "" byte) "control endpoint closed")
    (if (= byte "\n") (set done true)
        (not= byte "\r") (table.insert bytes byte)))
  (assert done "excessive control line")
  (table.concat bytes))
(fn send [conn obj] (conn:send (.. (r.json obj) "\n")))
(fn output [obj] (print (r.json obj)) (io.flush))
(fn hex [data] (string.gsub data "." (fn [c] (string.format "%02x" (c:byte)))))
(fn unhex [text]
  (assert (and (= 0 (% (length text) 2)) (not (text:find "[^%x]"))))
  (string.gsub text ".." (fn [b] (string.char (tonumber b 16)))))
(fn words [s] (icollect [x (s:gmatch "%S+")] x))
;; The guest loader encodes a run of zeroes as zero followed by a byte count.
(fn compress [elf]
  (elf:gsub "%z+"
    (fn [zeros]
      (local n (length zeros))
      (.. (string.rep "\0\xff" (// n 255)) (if (= 0 (% n 255)) "" (string.char 0 (% n 255)))))))
(fn addresses []
  (local [src _ dst] (words (or (os.getenv :SSH_CONNECTION) "127.0.0.1 0 127.0.0.1 0")))
  [src dst])
(fn stop [conn] (pcall conn.finish conn) (assert (= (conn:wait 10) 0)))
{: line : send : output : hex : unhex : words : addresses : compress : stop}
