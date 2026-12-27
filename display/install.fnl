;; First install under the collection lock. Guest SQLite owns journal recovery.
(local h (require :host))
(local p (require :host.probe))
(local v (require :display.volume))
(local temp (require :host.temporary))
(local live "build/display/live/")
(fn populate [db preview server]
  (v.sql db v.schema)
  (local rows ["BEGIN;\n"])
  (local old (v.sql db "SELECT name FROM items;" true))
  (local existing (collect [name (old:gmatch "[^\n]+")] name true))
  (fn insert [name data]
    (assert (not (. existing name)) (.. "cannot replace desktop item " name))
    (table.insert rows (v.insert name data)))
  (fn journal [name fields]
    (local parts [(.. "CadetSpace1 " name "\n")])
    (each [i pair (ipairs fields)]
      (local [k value deps] pair)
      (local row (string.format "publish 1 v2 install-%d Create %s 1 %s|%s" i k value (or deps "")))
      (table.insert parts (string.format "%08d %03d %s\n" i (length row) row)))
    (insert name (table.concat parts)))
  (fn default [name fields] (when (not (. existing name)) (journal name fields)))
  (local plan [])
  (each [i name (ipairs [:display :clock :simulation :extra :nic :ipv4 :udp :application])]
    (if (or (= name :clock) (= name :simulation)) (table.insert plan [name name])
        (= name :extra) (when (and existing.ns_utc existing.zulu) (table.insert plan [name :utc]))
        (let [path (if (= i 1) (.. live "display.elf")
                       (.. "build/net/initial/" (if server "" "client-") (if (= i 8) :service name) ".elf"))
              image (.. "elf-Sys00" (- i 1))
              binding (.. "boot-" name)]
          (insert (.. "." image) (p.read path))
          (table.insert plan [name binding])
          (journal binding [[:arch :aarch64] [:elf-aarch64 image]]))))
  (journal :desktop-boot plan)
  (each [i spec (ipairs [[:clock :timepiece :timepiece :local-time :watch]
                          [:simulation :drawing :particles :gravity :lab]])]
    (local [actor program unit source surface] spec)
    (when (not (. existing program))
      (local custom (and (= i 2) preview))
      (local image (.. "elf-App00" i)) (local body (.. "txt-App00" i))
      (insert (.. "." image) (p.read (if custom (.. custom "/actor.elf") (.. live actor ".elf"))))
      (insert (.. "." body) (p.read (if custom (.. custom "/2.adb") (.. live actor ".source"))))
      (local fields [[:arch :aarch64] [:unit (if custom (p.read (.. custom "/2.unit")) unit)] [:source body]])
      (local interface (and custom (h.info (.. custom "/2.ads"))))
      (when interface
        (insert ".txt-Spec02" (p.read (.. custom "/2.ads")))
        (table.insert fields [:interface :txt-Spec02]))
      (table.insert fields [:elf-aarch64 image (.. "arch=1-1,interface=" (if interface "1-4" "0-0") ",source=1-3,unit=1-2")])
      (journal program fields))
    (default surface [[:kind :draw-v1]])
    (default (.. "ns_" actor) [[:program program] [:input source] [:surface surface]]))
  (default :ns_user [[:work :main] [:ledger :ledger_desktop_owner] [:compiler :gnat]])
  (table.insert rows "PRAGMA user_version=1;\nCOMMIT;")
  (v.sql db (table.concat rows)))
(fn provision [path ?preview ?server]
  (local image (p.read path))
  (local original (v.decode image))
  (local version (string.unpack ">I4" image 573))
  (when (not= version 1)
    (assert (= version 0) "unsupported collection version")
    (v.clean image)
    (temp (fn [dir]
      (local db (.. dir "/install.db"))
      (p.write db original)
      (v.check db)
      (populate db ?preview ?server)
      (v.save path (p.read db))))))
provision
