;; Export the index and only verified source archives, never local binaries.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local temporary (require :host.temporary))
(local pin "d874889eb3b438c2f31e91915cf5e4d0a1763c1f")
(local root (string.match (p.run ["pwd"]) "^(.+)\n$"))
(local out (.. root "/build/release"))
(local tools (or (os.getenv :KEEL_TOOLS) (.. root "/.tools")))
(local binaries ["build/spaces/cadet" "build/storage/store" "build/display/paper"
                 "build/drawterm-cadet/drawterm" "build/policy/host-fnl"])
(local files (s.words "
fnl release/compiler.fnl tools.sh env.sh native/link.sh
build/native/actor.ld build/native/crt0.o build/native/libcadet.a
build/display/desktop.img build/display/live/canvas.o build/display/live/space_station.o
build/display/live/clock.source build/display/live/simulation.source
build/display/live/display.elf build/display/live/clock.elf build/display/live/simulation.elf
build/net/initial/client-nic.elf build/net/initial/client-ipv4.elf
build/net/initial/client-udp.elf build/net/initial/client-service.elf
build/policy/fennel
host/probe.fnl host/stream.fnl host/temporary.fnl host/report.fnl net/screen.fnl mac/live.lua
display/terminal.fnl display/window.fnl display/tour.fnl display/editor.fnl display/panel.fnl
display/painter.fnl display/install.fnl display/volume.fnl display/live.fnl display/funding.lua
display/live-build.sh display/sketch.adb display/utc.adb
display/live/canvas.ads display/live/space_station.ads
display/live/clock_face.ads display/live/clock_face.adb
disk/api.lua sql/api.lua spaces/demo.fnl spaces/guest.lua spaces/ledger_space.lua spaces/compiler.lua
spaces/collection.lua spaces/desk.lua spaces/discovery.lua spaces/formulas.lua
spaces/inputs.lua spaces/ledgers.lua spaces/live_spaces.lua spaces/receipt_wire.lua
spaces/records.lua spaces/shared.lua spaces/space.lua spaces/supervision.lua
"))
(fn copy [src dest]
  (p.run ["mkdir" "-p" (dest:match "^(.+)/[^/]+$")])
  (p.run ["cp" src dest]))
(fn build [src]
  (p.run ["mkdir" src])
  (p.run ["git" "checkout-index" "--all" (.. "--prefix=" src "/")])
  (each [_ item (ipairs ["build/lua/lua-5.4.8.tar.gz" "build/policy/fennel"
                          "build/sql/sqlite.zip" "build/sql/compiler-rt.tar.xz"])]
    (when (= (h.info item) :file) (copy item (.. src "/" item))))
  (fn run [args ?where]
    (p.run (p.extend ["env" "-u" "CADET_BUNDLE" "MACOSX_DEPLOYMENT_TARGET=15.0" (.. "KEEL_TOOLS=" tools)] args)
           900 (or ?where src)))
  (run ["./display/live-build.sh"])
  (run ["./spaces/repl.sh" "--build"])
  (run ["./fnl" "host/check.fnl"])
  (run ["cc" "-Wall" "-Werror" "-fobjc-arc" "-framework" "Cocoa" "display/paper.m" "-o" "build/display/paper"])
  (local draw (.. src "/build/drawterm-cadet"))
  (var origin (.. root "/build/drawterm-cadet"))
  (when (not (h.info (.. origin "/.git")))
    (set origin (.. src "/drawterm-source"))
    (run ["git" "clone" "--branch" "leimy" "https://github.com/Leimy/drawterm.git" origin]))
  (run ["mkdir" draw])
  (run ["git" "archive" "-o" (.. src "/drawterm.tar") pin] origin)
  (run ["tar" "xf" (.. src "/drawterm.tar")] draw)
  (run ["make" "-j4" "CONF=osx-cocoa"] draw))
(fn sign [exe]
  (each [_ args (ipairs [["strip" "-S"] ["codesign" "--force" "--sign" "-"]
                         ["codesign" "--verify" "--strict"] ["lipo" "-verify_arch" "arm64"]])]
    (table.insert args exe) (p.run args))
  (local paths (p.run ["otool" "-L" exe]))
  (each [path (paths:gmatch "\n%s*([^\n]+)")]
    (assert (or (path:match "^/usr/lib/") (path:match "^/System/Library/")) path))
  (local loads (p.run ["vtool" "-show-build" exe]))
  (assert (= (loads:match "minos%s+(%S+)") "15.0") loads))
(fn assemble [src dest]
  (fn add-file [name ?rename] (copy (.. src "/" name) (.. dest "/" (or ?rename name))))
  (each [_ item (ipairs files)] (add-file item))
  (each [_ item (ipairs binaries)] (add-file item) (sign (.. dest "/" item)))
  (add-file "release/cadet" "cadet")
  (add-file "build/drawterm-cadet/LICENSE" "Notices/Drawterm.txt")
  (add-file "build/sql/compiler-rt-21.1.8.src/LICENSE.TXT" "Notices/LLVM.txt")
  (local header (p.read (.. src "/build/lua/lua-5.4.8/src/lua.h")))
  (local license (assert (header:match "(%* Copyright %(C%).-)%*%*%*%*%*%*")))
  (p.write (.. dest "/Notices/Lua.txt") license)
  (p.write (.. dest "/Notices/Fennel.txt")
           (.. "Fennel 1.5.3 — MIT\nCopyright Calvin Rose and contributors\n\n"
               (assert (license:match "%* Permission is hereby granted.*"))))
  (local start (p.read (.. src "/release/START.md")))
  (p.write (.. dest "/README.md") (start:gsub "%.%.%/Getting%%20Started.md" "Getting%%20Started.md"))
  (local guide (p.read (.. src "/Getting Started.md")))
  (local steps (assert (guide:match "## 1%. Change the deal.*")))
  (local typed (steps:gsub "Quit with %*%*Command%-Q%*%* and reopen Cadet" "Press Ctrl-D and reopen the same desktop"))
  (p.write (.. dest "/Getting Started.md")
    (.. "# Getting started with Spaces\n\nOpen a new desktop with ./cadet --desk practice. Press Return after each line.\n\n"
        (typed:gsub "%]%(([%w/]+%.md)" "](https://github.com/Leimy/Cadet/blob/codex/keel/%1")))
  (local entries (p.run ["find" dest "-mindepth" "1" "-print0"]))
  (each [path (entries:gmatch "[^%z]+")]
    (local kind (h.info path))
    (assert (and (or (= kind :file) (= kind :dir)) (not (path:match "/%.[^/]*$"))) path)
    (when (= kind :file)
      (local bytes (p.read path))
      (assert (not (or (bytes:find "/Users/" 1 true) (bytes:find src 1 true))) (.. "local build path in " path)))))
(assert (= (p.run ["uname" "-sm"]) "Darwin arm64\n") "build on an Apple silicon Mac")
(p.run ["mkdir" "-p" out])
(temporary (fn [tmp]
  (local src (.. tmp "/src"))
  (build src) (assemble src (.. tmp "/Cadet"))
  (local archive "Cadet-macos-arm64.tar.gz")
  (p.run ["env" "COPYFILE_DISABLE=1" "tar" "-czf" (.. out "/" archive) "Cadet"] 60 tmp)
  (local checksum (p.run ["shasum" "-a" "256" archive] 30 out))
  (p.write (.. out "/" archive ".sha256") checksum)
  (io.write checksum)))
