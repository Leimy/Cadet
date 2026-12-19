;; Host-side deployment description for one endpoint and one successor.
(fn actor [entry ms]
  (assert (and (= (type entry) :string)
               (string.match entry "^[A-Za-z_][A-Za-z_0-9]*$"))
          "expected an ELF entry symbol")
  (assert (and (= (math.type ms) :integer) (<= 1 ms 1000))
          "grant must be 1..1000 whole milliseconds")
  {:entry entry :ms ms})

(fn supervise [primary next]
  (assert (not= primary.entry next.entry) "supervisor cannot supervise itself")
  (string.format "#define PRIMARY_ENTRY %s\n#define PRIMARY_MS %d\n#define NEXT_ENTRY %s\n#define NEXT_MS %d"
                 primary.entry primary.ms next.entry next.ms))

{:actor actor :supervise supervise}
