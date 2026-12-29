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
(when (= action :install)
  (local file (api.path host))
  (local dir (file:match "^(.+)/[^/]+$"))
  (p.run ["mkdir" "-p" dir])
  (local (kind _ private) (h.info dir))
  (assert (and private (= kind :dir)) "expected private pairing directory")
  (with-open [lock (h.lock (.. file ".lock"))]
    (when (not (h.info file)) (p.write file (.. (h.key) (h.key))))
    (local zip (p.read "build/mac/Cadet-Station-arm64.zip"))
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
         "cat > \"$tmp/app.zip\""
         "ditto -x -k \"$tmp/app.zip\" \"$tmp\""
         "codesign --verify --deep --strict \"$tmp/Cadet Station.app\""
         "pair=$base/runtime/pair"
         "if test -e \"$pair\"; then cmp -s \"$tmp/pair\" \"$pair\" || { echo 'Pairing mismatch. Existing pairing preserved.' >&2; exit 1; }; else mv \"$tmp/pair\" \"$pair\"; fi"
         "dst=\"$HOME/Applications/Cadet Station.app\""
         "if test -e \"$dst\"; then test \"$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \"$dst/Contents/Info.plist\")\" = com.leimy.cadet.station || exit 1; fi"
         "ditto \"$tmp/Cadet Station.app\" \"$dst\""
         "codesign --verify --deep --strict \"$dst\""
         "echo \"$SSH_CONNECTION\" | awk '{print $3}' > \"$base/address\""] "\n"))
    (p.run (bundle.ssh host setup) 120 nil (.. (api.key file) zip)))
  (print (.. "Paired. Open ~/Applications/Cadet Station.app on " host ".")))
(when (= action :status) (api.connect host :status (fn [_ _ hello] (s.output hello))))
