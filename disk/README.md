# Save a program on a Keel disk

A native guest owns a VirtIO block device. The native program Space has a name, Fennel source and revision. Its fork has an independent copy, a parent name, a base revision and a revocable edit grant. The current disk holds one such pair, with up to 1,024 source bytes each. The program guest uses [the clerk and network kernel](../kernel/README.md#clerk-network-and-storage-kernel). Its 1 MiB `programs.raw` is separate from the [SQL guest's](../sql/README.md) 2 MiB `sqlite.raw` and the [live desktop's guest collection](../display/README.md#reopen-a-saved-clock).

## Try it from Fennel

After [toolchain setup](../README.md#reproduce-on-apple-silicon), run `./disk/build.sh` once. Start `./spaces/repl.sh --fresh` for a separate collection. For an existing collection use `./spaces/repl.sh`. The following example assumes a new disk.

Boot the storage guest. The returned path points to the collection's 1 MiB `programs.raw`. The demo helper deposits and grants 100 ms each to the driver, editor and volume from three separate test accounts in the Mac's SQLite ledger.

Use `(cadet.disk.open :hvf 10)` to boot ten CPUs. Omitting the count uses [the native default](../README.md#choose-a-cpu-count), `CADET_CPUS` or four. The boot reply includes `:cpus`.

```fennel
(cadet.disk.open :hvf)
(cadet.disk.fund :first)
(cadet.disk.create :price "(fn [s] (+ (s.get :units) (s.get :rate)))")
(cadet.disk.fork :price :draft 1)
```

The owner forked revision 1. The editor has CPU credit but no access yet. Granting access to revision 2 advances the fork to 3. Replace the single byte at offset 9, counting from zero. The editor reads the draft, makes the change in its own address space and saves revision 4.

```fennel
(cadet.disk.read :editor :draft)              ; denied
(cadet.disk.grant :draft 2)
(cadet.disk.edit :editor :draft 3 9 1 "*")
(cadet.disk.publish :editor :draft 4)         ; denied
(cadet.disk.read :owner :price)               ; still addition
(cadet.disk.close)
```

Open a new guest on the same collection. Use a new grant reference on each boot. The earlier reference cannot spend the same money again. Check the recovered draft before choosing whether to publish.

```fennel
(cadet.disk.open :hvf)
(cadet.disk.fund :second)
(cadet.disk.read :editor :draft)              ; multiplication, revision 4
(cadet.disk.publish :owner :draft 4)          ; parent and fork now at 5
(cadet.disk.revoke :draft 5)
(cadet.disk.read :editor :draft)              ; denied
(cadet.disk.close)
```

- `save` replaces the whole source. For example, on a granted revision 4 use `(cadet.disk.save :editor :draft 4 "(fn [] 42)")`. Use the revision returned by the last successful operation. An older value yields `:stale`.
- Publication requires the exact reviewed draft revision and an unchanged parent since the fork or last publication. A changed parent yields `:conflict` and preserves both versions. There is no automatic code merge.
- `(cadet.disk.status)` shows the PID, interrupts and remaining microseconds. If a request is `:pending`, inspect credit and use `(cadet.disk.collect)`. For a drained actor use `(cadet.deposit :shop 50 :topup)` and `(cadet.disk.refuel :editor :shop 50 :next)` before collecting. One operation can be outstanding.

## What enforces the rights?

The REPL is the trusted owner. Choosing `:editor` asks it to route work through the [editor ELF](editor.adb). The editor cannot choose the owner route. A [boot mapping](../net/platform.c) gives each direction of each channel a single writer. Only the [driver](driver.adb) has the command link, PCI registers, interrupt and DMA pages. The SMMU confines DMA to the driver's pool. The editor gets no device or owner pages.

The [volume actor](volume.adb) derives caller authority from the incoming page. Its [program rules](programs.adb) allow the editor to read and save only the granted fork. Revocation takes effect at its committed revision, persists across boots and invalidates older edit requests. It cannot erase a copy the editor already read. The driver, service and owner are trusted. A host with raw image access can replace the disk.

## What survives?

The [journal](journal.adb) writes a 2,560-byte snapshot to the inactive slot and flushes it. It then writes a 512-byte selector with the new revision and CRC-32C, flushes again and replies. The [SPARK driver](virtblk.adb) requires [VirtIO block flush support](https://raw.githubusercontent.com/oasis-tcs/virtio-spec/master/device-types/blk/description.tex) and sleeps on outstanding I/O. Recovery follows the committed selector. A damaged selector or selected payload stops recovery so an old grant cannot return through an automatic fallback. After a lost reply, reread the revision before retrying.

Run `./disk/prove.sh` and `python3 -B disk/check.py hvf` or `tcg`. The execution check also needs `./formula/build.sh` once. It boots from the disk alone, explicitly runs the recovered source in a separate Keel formula guest, and checks damaged images. See [verification scope](../VERIFICATION.md#native-program-disk).
