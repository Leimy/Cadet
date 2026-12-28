;; Isolate the example from the long-lived Station, both locally and on a LAN.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local bundle (require :net.bundle))
(local client (require :net.client))
(local t (require :display.harness))
(local opts ((require :net.options) {}))
(set opts.resident true)
(local here (string.match (p.run ["pwd"]) "^(.+)\n$"))
(fn manage [action] (client.manage opts action))

(fn station [use ?cut]
  (when ?cut (assert (not opts.host) "only kill disposable local guests"))
  (local cmd (if opts.host (bundle.isolated opts :serve)
                ["env" "-C" opts.root "sh" "-c" (if ?cut "exec \"$@\" 2>crash.log" "exec \"$@\"") "test"
                 "build/policy/host-fnl" "net/resident.fnl" :serve "--root" opts.root
                 "--cpus" (tostring opts.peer-cpus) "--accel" opts.accel]))
  (when (not opts.host)
    (local images (if (= ?cut 0) "build/warehouse/order-rollback/"
                      ?cut "build/warehouse/order-cut/" "build/warehouse/build/net/initial/"))
    (p.run ["cp" (.. images "space.elf") (.. images "station.elf") (.. opts.root "/build/net/initial/")]))
  (with-open [proc (h.spawn cmd)]
    (local cold (h.json (s.line proc)))
    (assert (and (= cold.status :running) (= cold.cpus opts.peer-cpus) (= cold.ledger.source :guest)))
    (p.printf "Station %s, %d CPUs, boot %s, Space %s" (or opts.host :localhost) cold.cpus cold.boot cold.space)
    (local (ok err) (xpcall use debug.traceback cold))
    (if (and ?cut ok)
        (let [committed (manage :status)]
          (assert (and (= cold.boot committed.boot) (= 0 committed.clients)
                       (= ?cut committed.cursor) (> committed.disk.flushes cold.disk.flushes)))
          (proc:crash cold.pid)
          (assert (not= 0 (proc:wait 12)))
          (assert (string.find (p.read (.. opts.root "/crash.log")) "short child read"))
          (if (= ?cut 0) (print "PASS killed Station between inventory write and first ticket")
              (p.printf "PASS killed Station after revision %d, before reply" ?cut)))
        (let [report (manage :stop)]
          (assert (and (= report.status :stopped) (= cold.boot report.boot)) "Station still attached")
          (assert (= 0 (proc:wait 15)))))
    (assert ok err)))
(fn run [use]
  (h.private)
  (t.temporary (fn [dir]
    (local archive (bundle.package {:initial true :station true :resident true :warehouse true :portable opts.portable}))
    (local root (if opts.host
                    (assert (string.match (p.run (bundle.ssh opts.host "umask 077; mktemp -d /private/tmp/cadet-warehouse.XXXXXXXX"))
                                          "^(/private/tmp/cadet%-warehouse%.%w+)\n$"))
                    (t.dir (.. dir "/station"))))
    (set opts.root root)
    (fn test []
      (if opts.host
          (p.run (bundle.ssh opts.host (.. "cd " root " && tar -xzf -")) 180 nil archive)
          (p.run ["tar" "-xzf" "-"] 60 root archive))
      (local folder (t.dir (.. dir "/laptop")))
      (fn boot [online work ?other]
        (fn session [?peer]
          (local root (if ?other (t.dir (.. dir "/counter")) folder))
          (t.session root {:mode opts.accel :cpus opts.cpus :cwd (.. here "/build/warehouse") :peer ?peer}
            (fn [d _ edit]
              (set d.root root)
              (p.printf "Laptop %s, %d CPUs, boot %s" (if ?peer :online :offline) opts.cpus d.boot)
              (when ?peer
                (edit "(local boot (. (c.network) :boot))
(c.deposit :uplink 400 boot)
(each [_ a (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel a :uplink 100 (.. boot \"-\" a)) :status))))"))
              (work d))))
        (if online (client.attach opts session) (session)))
      (use station boot folder))
    (local (ok err) (xpcall test debug.traceback))
    (when opts.host
      (p.run (bundle.ssh opts.host (.. "test ! -S " root "/control && rm -rf -- " root)) 30))
    (assert ok err))))
{: run : manage}
