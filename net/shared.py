"""One durable, single-writer Space in the Station owner's private directory."""
import re
import secrets
import sqlite3


class Shared:
    def __init__(self, path):
        self.db = sqlite3.connect(path)
        self.db.execute("PRAGMA synchronous=FULL")
        with self.db as db:
            db.execute("CREATE TABLE IF NOT EXISTS identity (id TEXT PRIMARY KEY)")
            db.execute("""CREATE TABLE IF NOT EXISTS tip (
                key TEXT PRIMARY KEY, rev INTEGER UNIQUE NOT NULL,
                operation TEXT NOT NULL, value TEXT)""")
            db.execute("INSERT INTO identity SELECT ? WHERE NOT EXISTS (SELECT 1 FROM identity)",
                       (secrets.token_hex(16),))
            self.identity, = db.execute("SELECT id FROM identity").fetchone()

    def close(self):
        self.db.close()

    def head(self):
        return self.db.execute("SELECT coalesce(max(rev),0) FROM tip").fetchone()[0]

    def exchange(self, message):
        # Private serial protocol. A lookup cannot write. Only the local
        # service can promote a checked proposal to a conditional append.
        if message.startswith("?"):
            return self.request(message[1:], lookup=True)
        if message.startswith("+commit "):
            return self.request(message[1:])
        return "invalid"

    def request(self, text, *, lookup=False):
        # Three maximal rows plus CS1 tag fit one UDP datagram. Reject
        # a torn snapshot if a writer moved the head between pages.
        page = re.fullmatch(r"read ([0-9]{1,19}) ([0-9]{1,19})", text)
        if page:
            cut, after = map(int,page.groups())
            head = self.head()
            if after and (cut != head or after > head):
                return "retry"
            rows = self.db.execute("""SELECT rev,key,operation,coalesce(value,'!')
                                      FROM tip WHERE rev>? ORDER BY rev LIMIT 3""",(after,))
            return ";".join([f"{self.identity} {head}"] +
                            [" ".join(map(str,row)) for row in rows])
        change = re.fullmatch(
            r"commit ([a-f0-9]{32}) ([0-9]{1,19}) ([0-9]{1,19}) ([a-zA-Z0-9-]{1,64}) "
            r"([01])-([0-9]{1,19}) ([a-z0-9-]{1,96}) (!|[a-zA-Z0-9_-]{1,240})", text)
        if not change:
            return "invalid"
        identity, cut, base, key, live, version, operation, value = change.groups()
        if identity != self.identity:
            return "wrong-space"
        value = None if value == "!" else value
        with self.db as db:
            db.execute("BEGIN IMMEDIATE")
            head = self.head()
            row = db.execute("SELECT rev,operation,value FROM tip WHERE key=?", (key,)).fetchone()
            if row and row[1] == operation:
                return "already" if row[2] == value else "conflict"
            if int(cut) != head:
                return "retry"
            if int(base)>head or int(version)>int(base):
                return "invalid"
            present = row and row[2] is not None
            if lookup:
                fields = (int(live), int(bool(present)), int(value is None),
                          int(version), int(base), row[0] if row else 0)
                return "#" + "".join(f"{v:016x}" for v in fields)
            # Repeat the guest's guard inside the append transaction.
            if live == "1":
                if not present:
                    return "deleted"
                if row[0]!=int(version):
                    return "changed"
            else:
                if present or value is None:
                    return "occupied"
                # The absent-at-fork case includes a create/delete cycle
                # that happened entirely while this client was away.
                if row and row[0]>int(base):
                    return "deleted"
            # Keep the latest version even for a deletion. A later create
            # must come from a cut which already includes that deletion.
            db.execute("INSERT OR REPLACE INTO tip VALUES(?,?,?,?)",
                       (key,head+1,operation,value))
            return f"stored {head+1}"
