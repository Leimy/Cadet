;; One explicit SSH transfer for provisioning. Launching and using the
;; standalone Station require neither SSH access nor a remote interpreter.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local api (require :linda.channel))
(local bundle (require :net.bundle))
(local [action host extra] arg)
(assert (and host (not extra) (or (= action :install) (= action :status))) "workers.fnl install|status HOST")
(h.private)
(fn public-key [output]
  (local id (assert (output:match "^([a-f0-9]+)\n$") "invalid guest public identity"))
  (assert (= 64 (length id)))
  (s.unhex id))
(when (= action :install)
  (local file (api.path host))
  (local dir (file:match "^(.+)/[^/]+$"))
  (p.run ["mkdir" "-p" dir])
  (local (kind _ private) (h.info dir))
  (assert (and private (= kind :dir)) "expected private pairing directory")
  (with-open [lock (h.lock (.. file ".lock"))]
    (when (not (h.info file)) (p.write file (.. (h.key) (h.key))))
    (local archive "build/mac/Cadet-Station-arm64.zip")
    (local zip (p.read archive))
    (local pin (api.pin host))
    (local prior (when (h.info pin) (api.key pin)))
    (local mode (if prior "--public" "--identity"))
    (var desktop nil)
    ((require :host.temporary) (fn [tmp]
      (p.run ["ditto" "-x" "-k" archive tmp])
      (set desktop (public-key (p.run [(.. tmp "/Cadet Station.app/Contents/MacOS/Cadet Station") mode] 40)))))
    ;; Keep the pairing off the command line and out of the app. Refuse
    ;; to change an existing pairing, even if this laptop lost its key.
    (local setup
      (table.concat
        ["set -eu" "umask 077" "base=$HOME/.cadet-worker"
         "mkdir -p \"$base/runtime\" \"$HOME/Applications\""
         "test ! -L \"$base\" && test ! -L \"$base/runtime\" || exit 1"
         "tmp=$(mktemp -d \"$base/install.XXXXXXXX\")"
         "trap 'rm -rf \"$tmp\"' EXIT"
         "dd bs=1 count=32 2>/dev/null > \"$tmp/pair\""
         "dd bs=1 count=32 2>/dev/null > \"$tmp/desktop-v2.pub\""
         "test $(wc -c < \"$tmp/desktop-v2.pub\") -eq 32"
         "cat > \"$tmp/app.zip\""
         "ditto -x -k \"$tmp/app.zip\" \"$tmp\""
         "codesign --verify --deep --strict \"$tmp/Cadet Station.app\""
         "pair=$base/runtime/pair"
         "if test -e \"$pair\"; then cmp -s \"$tmp/pair\" \"$pair\" || { echo 'Pairing mismatch. Existing pairing preserved.' >&2; exit 1; }; else mv \"$tmp/pair\" \"$pair\"; fi"
         "pin=$base/runtime/desktop-v2.pub"
         "if test -e \"$pin\"; then cmp -s \"$tmp/desktop-v2.pub\" \"$pin\" || { echo 'Desktop identity changed. Existing pin preserved.' >&2; exit 1; }; else mv \"$tmp/desktop-v2.pub\" \"$pin\"; fi"
         (.. "open -n -W -g --stdout \"$tmp/public\" --stderr \"$tmp/report\" \"$tmp/Cadet Station.app\" --args " mode)
         "test -s \"$tmp/public\" || { cat \"$tmp/report\" >&2; exit 1; }"
         "cat \"$tmp/public\""
         "dst=\"$HOME/Applications/Cadet Station.app\""
         "if test -e \"$dst\"; then test \"$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \"$dst/Contents/Info.plist\")\" = com.leimy.cadet.station || exit 1; fi"
         "ditto \"$tmp/Cadet Station.app\" \"$dst\""
         "codesign --verify --deep --strict \"$dst\""
         "echo \"$SSH_CONNECTION\" | awk '{print $3}' > \"$base/address\""] "\n"))
    (local worker (public-key (p.run (bundle.ssh host setup) 120 nil (.. (api.key file) desktop zip))))
    (assert (not= worker desktop) "each Station needs its own identity")
    (if prior (assert (= prior worker) "Station identity changed. Existing pin preserved.")
        (do (p.write pin worker) (h.sync pin) (h.sync dir)))
    (print "Desktop public identity" (.. "" (s.hex desktop)))
    (print "Worker public identity" (.. "" (s.hex worker))))
  (print (.. "Paired. Open ~/Applications/Cadet Station.app on " host ".")))
(when (= action :status) (api.connect host :status (fn [_ _ hello] (s.output hello))))
