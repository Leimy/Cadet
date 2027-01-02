# Serve a Space from Keel

Run a Fennel prompt inside Keel. Define a function, use it to publish a page, and reboot. Your named functions, selected environment, published page and private draft survive.

## Try it

Start in `keel-spark` with a [built Mac checkout](../../mac/README.md#build-and-test), Apple silicon, `pkg-config` and libslirp 4.9 or newer. The Mac build provides the VM launcher and initial actor. To check the extra dependency, build the seven services and start the guest, run these commands.

```sh
pkg-config --atleast-version=4.9 slirp
./net/web/build.sh
./net/web/serve
```

Open [the site](http://127.0.0.1:18080/). The terminal should print `Keel guest actor 7 / Fennel 1.5.3 / Lua 5.4`. Try these expressions at its prompt.

```fennel
(c.show :site)
(fn heading [value]
  (.. "<h1>Greetings from Keel, " value "</h1>"))
(c.publish :site (heading (* 6 7)))
```

Refresh. The page should say **Greetings from Keel, 42**. To see the revision number, use `curl -i http://127.0.0.1:18080/` in another terminal and look for `X-Cadet-Revision`. Press **Control-D** at the Fennel prompt and run `./net/web/serve` again. The guest restores `heading` from source. Try `(heading 43)` and refresh the browser. The page still says 42 until you publish again.

Use `./net/web/serve 18081 10` to select another port and CPU count. Use `./net/web/serve --scratch` for a throwaway disk. This profile accepts 4–16 vCPUs within your Mac's supported range.

## Fork the prompt

A top-level `(fn heading …)` saves its source under `:heading` in the active REPL Space. The first one is called `:repl`. Try a smaller heading without changing the original or the website.

```fennel
(c.use)                             ; "repl" on a fresh disk
(c.text :repl :heading)             ; read the saved Fennel
(c.fork :repl :lab)                 ; create once
(c.text :lab :heading "(fn heading [n] (.. \"<h2>\" n \"</h2>\"))")
(heading 42)                        ; still the original greeting
(c.use :lab)                        ; switch prompts and remember that choice
(heading 42)                        ; "<h2>42</h2>"
(fn title [n] (heading n))          ; saved only in :lab
(c.show :lab)
```

Exit with **Control-D**, then run `./net/web/serve` again on the same disk. Skip the definitions and go straight to the calls.

```fennel
(c.use)                             ; "lab"
(title 43)                          ; "<h2>43</h2>"
(c.use :repl)
(heading 43)                        ; original greeting
(c.reads :lab :title)               ; :heading and its source in :lab
(c.merge :lab [:title])
```

Both Spaces have a function named `heading`. The parent would give `title` the original greeting, even though you just tested it with the smaller heading. Cadet refuses the whole merge.

```fennel
{:status "stale-dependency" :dependency "heading"
 :path "title -> heading" :reason "changed"}
```

Bring both definitions over together, or merge `[:heading]` first and retry `[:title]`.

```fennel
(c.text :repl :title)               ; nil after the refusal
(c.merge :lab [:title :heading])
(title 43)                          ; "<h2>43</h2>"
(c.publish :site (title 43))        ; only this step changes the website
```

### What counts as a dependency?

`c.reads` asks the guest compiler which other saved functions this definition references, following helpers recursively. It returns their exact Fennel source, an empty table for no references, or `nil` for an unknown key. It includes references in branches you haven't run. A local parameter called `heading` doesn't depend on the saved function. A missing helper produces the same refusal with `:reason "missing"`.

Each edit recompiles the environment, so the relevant version is the one the fork uses **now**. The candidate must match that source byte for byte, even for an unchanged helper's dependencies. Changing whitespace counts as an edit. Restoring identical source satisfies this check. Storage separately checks both snapshot revisions and the fork base at commit.

This tracks references between saved functions. It doesn't capture values from calls like `c.text`, I/O, or a function passed in by the caller. A merge returns `"untracked"` for code it cannot inspect, such as direct `_ENV` access or inline Lua. Keep using trusted code.

You can also switch to `:lab` first and type a new `(fn heading [n] …)` directly. A successful save updates the active functions together. A malformed definition, a missing helper or an oversized record leaves the previous version in place. A parent edit after forking still blocks publication with `"conflict"` even if all dependencies match. Inspect both with `c.text` before resolving the edit.

The [guest loader](environment.lua) compiles the selected source against builtins and other saved functions. It does not replay prompt history. Temporary locals, anonymous values, open connections and running computations disappear at reboot. Use simple function names beginning with a letter, up to 32 characters, with letters, digits, underscores or hyphens. Each environment has 1,024 bytes for names, source and framing. There is room for one named fork of each parent, and the two forks need different names.

## Keep a draft private

On a fresh site, create a fork once. If you already created it, resume at the second expression.

```fennel
(c.fork :site :draft)
(c.text :draft :index "<h1>Tomorrow's edition</h1>")
(c.show :draft)
(c.text :site :index)
```

The browser still shows today's page. Both editions survive a reboot. When ready, publish the draft with one command.

```fennel
(c.merge :draft [:index])
```

- `:revision` identifies the item you read. `:head` is the published site revision. Draft edits consume revision numbers too, so the head can jump.
- `:base` on the draft records the parent it started from. After a merge the draft remains available for editing with its base advanced.
- An explicit expected version, as in `(c.publish :site "<h1>News</h1>" 2)`, prevents an old edit from replacing a newer one. A mismatch returns `"stale"`. Omit the number to use the version fetched immediately before the write.
- If you publish directly to the parent while a fork exists, merging that fork returns `"conflict"`. The fork is preserved. Review both versions and publish the resolved text with the current parent revision. This small profile supports one named fork and has no rebase command.

## Where the Space lives

The guest's [storage actor](web_store.adb) owns `:site`, `:repl` and their forks. The website keeps its original journal at sector 0. The environment has a separate journal at sector 32, including the active choice. Switching increments its journal sequence and preserves both content revisions. It runs Cadet's [single-value Space implementation](../../disk/programs.adb) with the value exposed as `:index`. A separate [block actor](web_block.adb) owns the first VirtIO disk. The [journal](../../disk/journal.adb) flushes the inactive slot, then writes and flushes the selector. Only then does the storage actor expose a changed parent to HTTP. Each edit commits separately. The REPL can make several edits in one turn. The initial actor hands the latest published head to HTTP before returning the next prompt to the Mac. On reboot the guest recovers the selected record and serves its parent. A failed journal check stops mount.

The Mac backs the virtual disk with `.cadet/website.raw` (1 MiB). Exit the guest before copying this file for backup. The hosted `./spaces/repl.sh --archive` command moves the entire `.cadet/` directory when it archives a saved collection, including this disk. The launcher leaves the older hosted collection in `build/net/web/spaces` untouched.

## Where the prompt runs

The [Cadet desktop](../../mac/README.md#the-guest-prompt) uses the same guest interpreter and [environment transitions](../../disk/environments.adb) with its own SQLite disk. Only this HTTP profile has `:site` and the web journal.

```text
Mac terminal ↔ serial relay ↔ initial actor ↔ guest Fennel REPL
                                                 ↕
                               HTTP ← published page ← Space ↔ block driver
```

[The build](repl-build.sh) embeds the Fennel 1.5.3 compiler and REPL in the large user-space image used by actor 7. Its [Lua runtime](repl.c) reads [the bindings](site.fnl) as Fennel source at startup. The guest parses, compiles and evaluates what you type. It keeps definitions across prompts, including multiline functions. A syntax or evaluation error returns you to the same session.

The Mac runs Apple Virtualization, the Ethernet adapter and an [ahead-of-time compiled Lua relay](run.fnl). The relay transports text, prompts and frame bytes. It needs no host Fennel compiler at runtime. The older `./fnl net/web/run.fnl --serve` command still works and uses host Fennel to launch the same relay logic.

## Follow a request

```text
curl → Mac loopback → libslirp → private Ethernet → VirtIO
   Keel guest     NIC ↔ IPv4 ↔ TCP ↔ HTTP → site snapshot
```

The Mac [loopback adapter](loopback.c) forwards 127.0.0.1 on the selected port to 192.0.2.2 port 8080 on the isolated virtual link. Libslirp terminates the Mac TCP connection and acts as the guest's TCP peer. The Fennel harness relays frames and uses the existing Station console to wait for completion. It never constructs the HTTP response. The adapter disables guest-initiated internet access, DHCP and DNS.

Seven [EL0](../../kernel/initial/README.md) actors run in separate address spaces. Four network actors and two storage actors use SPARK. The seventh hosts Fennel on the freestanding Lua VM in C. They reuse the native C startup and syscall runtime, assembly register accesses, and read-only input and writable output [channel pages](web_channels.adb). Only [the NIC actor](web_nic.adb) receives the Ethernet device and its DMA pool. It owns the split rings, waits for interrupts, and returns a receive buffer after any transmit completes. [IPv4](web_ipv4.adb) handles ARP and a single fixed IPv4 address. [TCP](web_tcp.adb) owns the connection table, checksum, stream position and cached replies. [HTTP](web_http.adb) handles requests and owns [the page pool](web_sites.ads).

The [initial actor](../initial/network.adb) maps a pair of terminal pages into the REPL and a separate pair between the REPL and storage. The REPL has owner rights on both Spaces through that channel. It has no disk, NIC or HTTP mapping. A separate page carries only the committed site snapshot to HTTP, which has a read-only mapping and its own receipt page. No HTTP method publishes content. Keel supplies its existing page mappings, notifications and CPU grants.

On the first accepted in-order bytes, TCP either submits a complete request or asks HTTP to pin the current page for that slot. Later fragments use the same pin. Dispatch releases it once the response is built. A reset or expiry also releases a partial request's pin. TCP caches the response for retries. Eight slots can retain eight different pages. HTTP can always reuse an unpinned ninth cell, and shares a single copy across readers of the same revision.

One long-lived HTTP actor serves all revisions. There is no fork or actor creation per connection. A single request turn runs at a time through the stack, with up to eight interleaved connection states. The initial actor grants one second of CPU time each to the REPL and both storage actors. The launcher funds each network actor for one second. Time asleep costs no actor credit. If the REPL exhausts its credit, the console stops. HTTP continues serving the last committed page while its own actors have credit. Use Control-D and relaunch for another session. There is no persistent sponsor ledger in this profile.

## Check it

Each `--check` command boots two guests in sequence on one disposable disk. Your saved site stays untouched. For GNATprove, TLC and Lean, see the [verification setup](../../VERIFICATION.md).

```sh
./net/web/serve --check
./net/web/serve --check 18080 10
./net/web/prove.sh
./net/model/check.sh
build/caps/tools/lean/bin/lean net/model/Web.lean
```

The check defines a function in the guest, recovers from parse, compile and runtime errors, [interleaves eight readers](check.fnl), publishes repeatedly, and verifies cached responses. Curl gets the latest page before a slow loopback GET finishes on its old revision. It then merges an edit, saves another draft and kills the VM. A fresh guest must serve the published revision before any fetch or edit, recover the draft and refuse stale writes. It must also restore the selected REPL fork, run a saved helper, refuse direct and transitive mismatches, allow a joint merge, and serve a page built with the merged functions. See [verification scope](../../VERIFICATION.md#native-http-experiment).

## Limits

Use this as a trusted local owner console. The guest has a 1,664 KiB Lua heap with a limited standard library, no filesystem module search, and a small math subset. Exponentiation supports integer powers. The terminal accepts up to 2,047 bytes per line. Large forms can exhaust the parser heap sooner. Output beyond 4,048 bytes per turn is truncated. The runtime reuses the freestanding SQLite allocator and number formatting code without opening a database.

The Mac is trusted with the disk and terminal. Commands and frame forwarding share a host event loop. Long expressions and synchronous disk requests can pause forwarding. The block actor polls for device completion during I/O and sleeps between requests.

Keep this experiment on loopback. It accepts a small subset of HTTP/1.0 and HTTP/1.1. GET and HEAD work at `/`. There is one request per connection, a 1,024-byte header limit, no request body or transfer encoding, and a 512-byte total response limit. Use 1–320 bytes of HTML. There is no TLS.

The passive TCP implementation accepts in-order bytes, acknowledges the current prefix on gaps, respects a bounded peer MSS and window, and can resend cached data when input repeats. It has no independent retransmission timer, full loss recovery, congestion control, complete close/TIME_WAIT handling or general socket API. Idle slots expire on the next arriving segment after 30 seconds. The existing desktop and Station UDP services are unchanged.
