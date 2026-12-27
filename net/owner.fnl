;; One private data descriptor and one independent serial control stream.
(local host (require :host))
(local p (require :host.probe))
(local io (require :host.stream))
(fn owner [root options use]
  (local (stream pass) (host.pair))
  (local args ["env" "-u" "CADET_PAIR_STATION"
               (.. "CADET_ACCEL=" options.accel) (.. "CADET_PAIR_ROLE=" options.role)
               (.. "CADET_CPUS=" options.cpus) (.. "CADET_PAIR_FD=" (pass:fd))
               (.. "CADET_PAIR_PROFILE=" (if options.initial :network :native))])
  (when options.message (table.insert args (.. "CADET_PAIR_TEXT=" options.message)))
  (when options.station (table.insert args "CADET_PAIR_STATION=1"))
  (each [k v (pairs (or options.env {}))] (table.insert args (.. k "=" v)))
  (p.extend args ["build/spaces/cadet" root (if options.station "net/station.fnl" "net/pair.fnl")])
  (with-open [wire stream inherited pass child (host.spawn args pass)]
    (inherited:close)
    (fn control [cmd]
      (when (not= cmd :ready) (child:send (.. cmd "\n")))
      (local reply (io.line child))
      (when (and (= cmd :ready) options.env options.env.CADET_RESIDENT)
        (assert (not (host.info (.. root "/sponsors.sqlite"))) "unexpected hosted Station ledger"))
      reply)
    (use wire control child)
    (io.stop child)))
owner
