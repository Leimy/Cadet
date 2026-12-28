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
;; Start independent REPL processes, each with its own desktop. Keep servicing
;; every control socket while another shell is computing or waiting on UDP.
(fn consoles [sessions]
  (local readers {})
  (fn serve []
    (while (next readers)
      (local ready (host.poll (icollect [fd (pairs readers)] fd) 120000))
      (assert (next ready) "REPL timed out")
      (each [_ fd (ipairs ready)]
        (when (. readers fd) ((. readers fd))))))
  (fn launch [i]
    (if (> i (length sessions)) (serve)
        (let [[folder d script] (. sessions i)
              endpoint (.. folder "/control")
              args ["env" (.. "CADET_LIVE=" endpoint) (.. "CADET_IMAGES=" d.images)]]
          (when (and d.peer d.peer.resident) (table.insert args "CADET_SHARED=1"))
          (p.extend args ["build/spaces/cadet" folder script])
          (with-open [listener (host.socket endpoint true) shell (host.spawn args)]
            (tset readers listener (fn [] (with-open [link (listener:accept)] (d.respond link))))
            (tset readers shell (fn []
              (local text (shell:recv))
              (if (= text "")
                  (do (tset readers shell nil) (tset readers listener nil))
                  (io.write text))))
            (launch (+ i 1))
            (assert (os.remove endpoint))
            (assert (= 0 (shell:wait 10)) (.. "failed REPL session " script))))))
  (launch 1))
(fn console [folder d script] (consoles [[folder d script]]))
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
{: mode : dir : console : consoles : edit : command : session : digest : temporary :guest live.guest :snapshot v.snapshot}
