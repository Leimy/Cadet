;; Only generate diagnostic entry objects under build/vz/ipc. No production
;; flag selects a different resume path. No variant removes mutual exclusion.
(local p (require :host.probe))
(local dir "build/vz/ipc/")
(local asm (p.read "kernel/initial/entry.S"))
(fn patch [source old new]
  (local (a b) (string.find source old 1 true))
  (assert (and a (not (string.find source old (+ b 1) true))) old)
  (.. (source:sub 1 (- a 1)) new (source:sub (+ b 1))))
;; Five instructions replace five instructions. Reject zero by unsigned
;; underflow and skip CPU_ON on a uniprocessor.
(fn small [s]
  (patch s "    cmp x20,#4\n    b.lo failed\n    cmp x20,#MAX_CPUS\n    b.hi failed\n#endif\n    mov x19,#1"
         "    sub x9,x20,#1\n    cmp x9,#MAX_CPUS\n    b.hs failed\n#endif\n    mov x19,#1\n    cbz x9,online"))
;; Conservative control. Retain all normal retirement barriers, but
;; also discard local translations on each resume as in Preview 6.
(fn flushed [s]
  (patch s "resume:\n    adr x3,initial_frames"
         "resume:\n    tlbi vmalle1\n    dsb ish\n    isb\n    adr x3,initial_frames"))
;; x19/x20 are already saved and callee-saved across initial_trap. Count
;; elapsed ticks and acquisitions after releasing the lock, once per trap.
;; Skip idle reacquisition. The extra statistics page is never mapped by
;; a measured actor. Its PA is Regions.Shared_Base + 21*4096.
(fn sampled [s]
  (local a (patch s "dispatch:\n    bl lock"
                  "dispatch:\n    isb\n    mrs x19,cntvct_el0\n    bl lock\n    isb\n    mrs x20,cntvct_el0"))
  (local b (patch a "idle:\n    bl sleep" "idle:\n    bl sleep\n    mov x19,#0"))
  (patch b "    stlr xzr,[x9]\n    tbnz x2,#62,throttled"
         "    stlr xzr,[x9]
    cbz x19,uncounted
    ldr x10,=0x702f6000
    add x10,x10,x8,lsl #7
    ldp x11,x12,[x10]
    sub x20,x20,x19
    add x11,x11,x20
    add x12,x12,#1
    stp x11,x12,[x10]
uncounted:
    tbnz x2,#62,throttled"))
(fn build [name source]
  (local base (.. dir name))
  (p.write (.. base ".S") source)
  (p.run ["aarch64-elf-gcc" "-DTIMER_TEST" "-DAPPLE_VZ" "-Ikernel/initial" "-c" (.. base ".S") "-o" (.. base ".o")])
  (p.run ["aarch64-elf-ld" "-z" "max-page-size=4096" "-T" "build/vz/kernel.ld" "--gc-sections"
          (.. base ".o") "build/vz/machine.o" "build/vz/grants.o" "build/vz/regions.o" "build/vz/memory.o"
          "-o" (.. base ".elf")])
  (p.run ["aarch64-elf-objcopy" "-O" "binary" (.. base ".elf") (.. base ".bin")]))
(build "reference" asm)
(assert (= (p.read (.. dir "reference.bin")) (p.read "build/vz/kernel.img")) "kernel rebuild mismatch")
(each [_ pair (ipairs [[:stock asm] [:flush (flushed asm)] [:lock (sampled asm)]])]
  (local [name source] pair)
  (when (not= name :stock) (build name source))
  (build (.. name "-small") (small source)))
