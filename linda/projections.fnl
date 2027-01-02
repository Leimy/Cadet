;; Mount a saved disk in a fresh Keel Station. Reads and replays use
;; ordinary network guests. The Mac never opens the SQLite database.
(local h (require :host))
(local s (require :host.stream))
(local client (require :net.client))
(local carrier (require :net.carrier))
(local guest (require :linda.farm-guest))
(fn open-station [root use ?peer]
  (local cfg {: root :accel :vz :farm true :paired ?peer})
  (local (server state) (client.start cfg))
  (fn connect [worker run]
    (with-open [conn (h.socket (.. root "/control")) link (h.udp "127.0.0.1")]
      (s.send conn {:action :attach :server "127.0.0.1" :client "127.0.0.1" :port (link:port)})
      (local route (h.json (s.line conn)))
      (local token (s.unhex route.token))
      (link:connect "127.0.0.1" route.port)
      (link:send (carrier.signed token :request :hello))
      (assert (and (link:ready 3000) (= :ready (carrier.verified token :reply (link:recv)))))
      (local (ok err) (pcall guest worker link token run))
      (s.send conn {:action :detach})
      (assert (= :detached (. (h.json (s.line conn)) :status)))
      (when (not ok) (error err))))
  (fn read [use]
    (connect {:width 1 :vz true}
      (fn [request]
        (use (fn [body]
               (local tag (.. "CS1 " (s.hex (h.key)) " "))
               (local reply (request (.. tag body)))
               (assert (= tag (reply:sub 1 37)))
               (reply:sub 38))))))
  (local (ok result) (xpcall use debug.traceback state connect read (fn [] (client.manage cfg :status)) root))
  (client.finish cfg server)
  (assert ok result)
  result)
(fn station [root use ?peer]
  ;; Keep the UNIX control socket under the macOS path limit.
  (if (< (length root) 95) (open-station root use ?peer)
      (let [p (require :host.probe)
            real (assert (string.match (p.run ["realpath" root]) "^(.+)\n$"))
            (dir name) (real:match "^(.+)/([^/]+)$")]
        (var result nil)
        ((require :host.temporary)
          (fn [tmp]
            (p.run ["ln" "-s" dir (.. tmp "/volumes")])
            (set result (open-station (.. tmp "/volumes/" name) use ?peer))))
        result)))
(fn directory [state read]
  (local result {:id state.space})
  (read (fn [rpc]
    (local list (rpc (.. "children " state.space)))
    (each [pool id (list:gmatch "(%a+) (%x+)")] (tset result pool id))))
  result)
(fn children [parent]
  (assert (= :file (h.info (.. parent "/shared.raw"))) "expected a saved image Space")
  (station parent (fn [state _ read] (directory state read))))
;; A live owner can keep serving other clients during replay. Require the
;; same boot before and after, and allow unrelated commits in that interval.
(fn reconcile [root host state id job status live]
  (when job
    (assert (and (= host job.host) (= state.space job.space))
            "pending publication no longer matches the parent directory"))
  (fn verify [r]
    (local after (status))
    (assert (and (= state.space after.space) (= state.boot after.boot)) "parent restarted")
    (set r.before state.cursor)
    (set r.after after.cursor)
    (local expected (+ r.before r.stored))
    (assert (or (= r.after expected) (and live (> r.after expected))) "unexpected parent revision")
    (set r.rendered r.tiles))
  ((. (require :linda.channel) :replay) root host state.space id job verify (when live state.boot)))
(fn live [root job boot]
  (fn status [] (client.manage {: root :accel :vz} :status))
  (local state (status))
  (assert (= state.boot boot) "live parent unavailable or replaced")
  (reconcile root job.host state job.projection job status true))
(fn remote [host parent ?job]
  (assert (= :file (h.info (.. parent "/shared.raw"))) "expected a saved image Space")
  (station parent
    (fn [state _ read status root]
      ;; The replay actor checks the directory over UDP before sending any rows.
      (local links (if ?job {:id state.space :peer ?job.projection} (directory state read)))
      (local id (assert links.peer "parent has no registered peer projection"))
      (reconcile root host state id ?job status false)) host))
(fn mount [path]
  (local (dir id) (path:match "^(.+)/(%x+)$"))
  (assert (and id (= 32 (length id)) (= :file (h.info (.. path "/shared.raw")))) "expected a child Space directory")
  (station path
    (fn [state _ read]
      (assert (= id state.space) "wrong child volume")
      (local child {: id :dir dir :head state.cursor :tiles {}})
      (read (fn [rpc]
        (var after 0)
        (while (< after state.cursor)
          (local page (rpc (.. "read " state.cursor " " after)))
          (assert (= (page:match "^[^;]+") (.. id " " state.cursor)))
          (local before after)
          (each [rev key op value (page:gmatch ";(%d+) (%S+) (%S+) ([^;]+)")]
            (assert (= (tonumber rev) (+ after 1)))
            (set after (tonumber rev))
            (if (= after 1)
                (let [(pool cut) (op:match "^project%-(%a+)%-(%d+)$")]
                  (assert (and (= key :parent) (or (= pool :local) (= pool :peer))))
                  (set child.parent (assert (value:match "^s(%x+)$")))
                  (set child.pool pool)
                  (set child.cut (tonumber cut)))
                (let [(base lane) (op:match "^tile%-(%d+)%-(%d+)$")]
                  (assert (and base (key:match "^tuple%-%d+$") (not (. child.tiles key))))
                  (tset child.tiles key {:rev after :base (tonumber base) :lane (tonumber lane) :value value}))))
          (assert (> after before)))))
      child)))
(fn merge [parent child]
  (assert (and (>= child.head 1) (= :file (h.info (.. parent "/shared.raw")))))
  (station parent
    (fn [state connect _ status]
      (assert (= state.space child.parent) "wrong parent Space")
      (var report nil)
      (connect {:width 8 :total (if (= child.pool :peer) 40 8) :vz true :image true :resident true
                :space child.parent :resume true :projection child.id :projections child.dir}
        (fn [_ _ policy] (policy.run 3) (set report (policy.run 4))))
      (assert (and (= report.tiles 0) (= (> report.merges 0) (> child.head 1))))
      (assert (= (- child.head 1) (+ report.stored report.duplicates report.fenced)))
      {:engine report.engine :stored report.stored :duplicates report.duplicates :fenced report.fenced :before state.cursor :after (. (status) :cursor) :merges report.merges :rendered report.tiles})))
{: station : children : mount : merge : remote : live}
