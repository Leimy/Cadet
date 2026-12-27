;; Drive the same private owner socket as the interactive desktop.
(local host (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local live (require :display.live))
(local v (require :display.volume))
(local temporary (require :host.temporary))
(fn dir [path] (p.run ["mkdir" "-p" path]) path)
(fn command [d text expected]
  (local line (d.control text))
  (local fields (s.words (line:match "^[^\n]+")))
  (assert (= expected (. fields 1)) (.. text " returned " line))
  fields)
(fn console [folder d script]
  (local endpoint (.. folder "/control"))
  (local args ["env" (.. "CADET_LIVE=" endpoint) (.. "CADET_IMAGES=" d.images)])
  (when (and d.peer d.peer.resident) (table.insert args "CADET_SHARED=1"))
  (p.extend args ["build/spaces/cadet" folder script])
  (with-open [listener (host.socket endpoint true) shell (host.spawn args)]
    (var done false)
    (while (not done)
      (local ready (host.poll [listener shell] 120000))
      (assert (next ready) "REPL timed out")
      (each [_ fd (ipairs ready)]
        (if (= fd shell)
            (let [text (shell:recv)] (if (= text "") (set done true) (io.write text)))
            (with-open [link (listener:accept)] (d.respond link)))))
    (assert (os.remove endpoint))
    (assert (= 0 (shell:wait 10)) (.. "failed REPL session " script))))
(fn edit [folder d forms]
  (local script (.. folder "/session.fnl"))
  (p.write script (.. "(local c cadet)\n" forms "\n"))
  (console folder d script))
(fn session [root opts use]
  (live.guest (.. root "/sponsors.sqlite") opts
    (fn [d] (use d d.actors (fn [forms] (edit root d forms))))))
(fn mode []
  (local m (or (. arg 1) :hvf))
  (assert (or (= m :hvf) (= m :tcg)))
  m)
(fn digest [data]
  (string.upper (assert (string.match (p.run ["shasum" "-a" "256"] 10 nil data) "^%x+"))))
{: mode : dir : console : edit : command : session : digest : temporary :guest live.guest :snapshot v.snapshot}
