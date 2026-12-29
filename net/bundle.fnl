;; Ship the exact checkout interpreter, scripts and guest bytes by allowlist.
(local p (require :host.probe))
(local host (require :host))
(local temp (require :host.temporary))
(local stream (require :host.stream))
(fn real [path] (string.match (p.run ["realpath" path]) "^(.+)\n$"))
(fn qemu [dir]
  (local bin (real (string.match (p.run ["which" "qemu-system-aarch64"]) "^(.+)\n$")))
  (local prefix (assert (bin:match "^(.*)/bin/[^/]+$")))
  (p.run ["mkdir" "-p" (.. dir "/bin") (.. dir "/share") (.. dir "/lib")])
  (p.run ["cp" bin (.. dir "/qemu-system-aarch64")])
  (each [_ rom (ipairs ["efi-virtio.rom" "pxe-virtio.rom"])]
    (p.run ["cp" (.. prefix "/share/qemu/" rom) (.. dir "/share/")]))
  (local libs {})
  (local pending [bin])
  (while (next pending)
    (local output (p.run ["otool" "-L" (table.remove pending)]))
    (each [dep (output:gmatch "\n%s+(/opt/homebrew/.-) %(")]
      (local dest (real dep))
      (local name (dep:match "[^/]+$"))
      (if (. libs name) (assert (= (. libs name) dest) (.. "ambiguous library " name))
          (do (tset libs name dest)
              (p.run ["cp" dest (.. dir "/lib/" name)])
              (table.insert pending dest)))))
  (p.write (.. dir "/bin/qemu-system-aarch64")
           "#!/bin/sh\ndir=$(cd \"$(dirname \"$0\")\"/.. && pwd)\nexport DYLD_LIBRARY_PATH=\"$dir/lib\"\nexec \"$dir/qemu-system-aarch64\" -L \"$dir/share\" \"$@\"\n")
  (p.run ["chmod" "755" (.. dir "/bin/qemu-system-aarch64")]))
(fn apple [?pairing ?station]
  ;; Only the worker boot image, its sealed entries and Fennel transport
  ;; travel to the other Mac. The Station volumes remain with their owner.
  (local files ["env" "COPYFILE_DISABLE=1" "tar" "-czhf" "-"
          "build/policy/host-fnl" "build/policy/fennel"
          "host/probe.fnl" "host/stream.fnl" "host/report.fnl"
          "net/relay.fnl" "net/carrier.fnl" "net/frame.fnl"
          "spaces/inputs.lua" "spaces/records.lua" "spaces/shared.lua" "linda/tuples.fnl"
          "linda/farm-guest.fnl" "linda/farm-node.fnl" "build/vz/machine" "build/vz/farm.img"
          "build/vz/client-nic.elf" "build/vz/client-ipv4.elf" "build/vz/client-udp.elf"
          "build/vz/client-service.elf" "build/vz/policy-entry.elf" "build/vz/sql/projection-entry.elf" "net/shared.fnl"])
  (when ?pairing
    (p.extend files ["linda/channel.fnl" "linda/delivery.fnl" "linda/work-station.fnl" "linda/work-install.fnl" "linda/station-service.fnl" "-C" ?pairing "pair"]))
  (when ?station
    (p.extend files ["host/temporary.fnl" "linda/reconnect.fnl" "linda/delivery.fnl" "linda/channel.fnl"
                     "linda/projections.fnl" "net/owner.fnl" "net/resident.fnl" "net/client.fnl"
                     "net/bundle.fnl" "mac/station.fnl" "build/vz/station.img" "build/vz/nic.elf"
                     "build/vz/ipv4.elf" "build/vz/udp.elf" "build/vz/sql/station.elf"
                     "build/vz/sql/book-entry.elf"]))
  (p.run files 30))
(fn package [opts]
  (local paths ["build/policy/host-fnl" "build/policy/fennel" "build/spaces/cadet" "build/storage/store"
                "host/probe.fnl" "host/temporary.fnl" "host/stream.fnl" "host/report.fnl"
                "net/owner.fnl" "net/frame.fnl" "net/carrier.fnl" "net/pair.fnl" "disk/api.lua" "sql/api.lua"])
  (each [_ name (ipairs [:records :inputs :space :desk :formulas :guest :supervision :ledgers :compiler
                         :discovery :ledger_space :live_spaces :receipt_wire :shared])]
    (table.insert paths (.. "spaces/" name ".lua")))
  (if opts.initial (table.insert paths "build/display/live.img")
      (p.extend paths ["build/native/guest.img" "build/native/clerk.elf"]))
  (local actors (if opts.initial "build/net/initial/" "build/net/stack/"))
  (each [_ name (ipairs [:nic :ipv4 :udp :busy])] (table.insert paths (.. actors name ".elf")))
  (when opts.farm
    (p.extend paths ["build/native/initial/kernel.img" "build/linda/farm/farm.elf"
                     "build/linda/farm/policy.elf" "build/linda/farm/policy-entry.elf"
                     "linda/tuples.fnl" "linda/farm-guest.fnl" "linda/farm-node.fnl"])
    (each [_ name (ipairs [:nic :ipv4 :udp :service])]
      (table.insert paths (.. actors "client-" name ".elf"))))
  (when opts.tiles
    (p.extend paths ["display/live.fnl" "display/install.fnl" "display/volume.fnl" "mac/live.lua"
                     "linda/node.fnl" "linda/tuples.fnl" "build/display/desktop.img"
                     "build/linda/worker.elf"])
    (each [_ name (ipairs [:nic :ipv4 :udp])]
      (table.insert paths (.. actors "client-" name ".elf")))
    (each [_ name (ipairs [:display :clock :simulation])]
      (table.insert paths (.. "build/display/live/" name ".elf"))
      (table.insert paths (.. "build/display/live/" name ".source"))))
  (when opts.station (p.extend paths ["net/station.fnl" (.. actors "service.elf")]))
  (when opts.resident
    (p.extend paths ["net/launch.fnl" "net/resident.fnl" "net/shared.fnl"])
    (when opts.warehouse (p.extend paths ["-C" "build/warehouse"]))
    (each [_ name (ipairs [:station :space :book-entry :book])] (table.insert paths (.. actors name ".elf"))))
  (when opts.loan (p.extend paths ["net/lend.fnl" "net/options.fnl" "net/borrow.fnl" "build/net/stack/service.elf"]))
  (when (and (not opts.resident) (not opts.loan))
    (p.extend paths ["net/options.fnl" "net/relay.fnl" "net/duet.fnl"]))
  (var data nil)
  (temp (fn [dir]
    (local args (p.extend ["env" "COPYFILE_DISABLE=1" "tar" "-czhf" "-"] paths))
    (when opts.portable
      (qemu dir)
      (p.extend args ["-C" dir "qemu-system-aarch64" "bin" "lib" "share"]))
    (set data (p.run args 120))))
  data)
(fn ssh [name command]
  (assert (not (os.getenv :CADET_IMAGE_APP)) "the desktop requires a paired worker Station")
  (assert (and (name:match "^[%w_.@][%w_.@%-]*$") (<= (length name) 253)) "invalid SSH host")
  ["ssh" "-4" "-T" "-o" "BatchMode=yes" "-o" "ConnectTimeout=8" "--" name command])
;; A private, disposable LAN fixture has its own disks and control socket.
(fn isolated [opts action]
  (local root opts.root)
  (assert (root:match "^/private/tmp/cadet%-warehouse%.%w+$"))
  (assert (or (= action :attach) (= action :status) (= action :stop) (= action :serve)))
  (local flags (if (= action :serve)
                  (do (assert (and (<= 4 opts.peer-cpus 36) (or (= opts.accel :hvf) (= opts.accel :tcg))))
                      (string.format " --cpus %d --accel %s" opts.peer-cpus opts.accel)) ""))
  (ssh opts.host (.. "cd " root " && exec build/policy/host-fnl net/resident.fnl " action " --root " root flags)))
(fn bootstrap [size entry]
  (.. "set -eu; umask 077; dir=$(mktemp -d /private/tmp/cadet-receiver.XXXXXXXX); "
      "trap 'rm -rf \"$dir\"' EXIT; cd \"$dir\"; head -c " size
      " | tar -xzf -; export PATH=\"$dir/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"; build/policy/host-fnl " entry))
(fn start [name cpus accel portable]
  (assert (and (math.tointeger cpus) (<= 4 cpus 36) (or (= accel :tcg) (= accel :hvf))))
  (local bytes (package {: portable :initial true :station true :resident true}))
  (local cmd (bootstrap (length bytes) (.. "net/launch.fnl " cpus " " accel)))
  (local result (host.json (p.run (ssh name cmd) 180 nil bytes)))
  (assert (= result.status :running))
  result)
(fn deploy [opts]
  (assert (or (= opts.accel :hvf) (= opts.accel :tcg)))
  (local entry (if opts.loan "net/lend.fnl" "net/duet.fnl"))
  (local args [entry "--server" "--accel" opts.accel])
  (if opts.host
      (let [bytes (package opts)
            cmd (bootstrap (length bytes) (table.concat args " "))
            proc (host.spawn (ssh opts.host cmd))]
        (proc:send bytes)
        proc)
      (host.spawn (p.extend ["env" "-u" "SSH_CONNECTION" "build/policy/host-fnl"] args))))
{: apple : package : ssh : isolated : bootstrap : start : deploy}
