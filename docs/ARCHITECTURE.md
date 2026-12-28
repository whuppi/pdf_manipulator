# pdf_manipulator — Architecture

How the package is wired. Four layers, two platforms, one binary format end
to end, bounded-buffer I/O everywhere. Sections go from the public API down to
the engine. Each section says a thing once and names the file or constant that
holds it. A number that can change is not copied here: the constant's name is.

---

## The contract

Eight guarantees. Every decision in this document serves one of them.

1. **Four layers.** Consumer API → bridge → runtime → host layer. Each layer
   has one job. No layer imports from a layer above it.

2. **One binary format.** The bridge encodes every op as bytes. The bytes are
   the same on native and web, and the same Rust parser reads them on both.

3. **One Rust entry point.** `bridge_api.rs` compiles for native
   (`extern "C"`) and for wasm (`#[wasm_bindgen]`). Same source, same parser,
   same dispatch.

4. **Sources and sinks.** An op takes any number of indexed `DataSource`s and
   `DataSink`s. The engine reads a source on demand with `readAt`. A sink
   receives chunks. The Dart side never reads a whole file.

5. **Bounded transport.** Input and output move through fixed buffers
   (`READ_BUF_CAPACITY` and `WRITE_BUF_CAPACITY` in `host/constants.rs`), on
   both platforms. The test guards throw on an over-budget `readAt` or
   `write`. The engine's own memory is a separate claim, measured by
   `make test-memory` (see **Memory**).

6. **Upstream bindings uncalled.** `ffi.rs` and `wasm.rs`, upstream's own
   binding surfaces, are never called by the host layer. They are patched only
   where the engine's own types force it (a type they use changed shape),
   between markers, so every feature still builds and upstream merges stay
   clean.

7. **Executors are pooled and leased.** An executor is a Rust thread with its
   own engine state (native) or a Web Worker with its own wasm instance (web).
   One pool owns every executor of a platform configuration. A `Pdf`'s lanes
   lease executors from it and give them back. The Dart isolate never blocks.
   Dispose ends lanes and returns executors; it joins nothing, awaits nothing
   and sets no timeout. The pool terminates an executor only when its engine
   died, a reset failed, its heap passed the keep line, or more executors wait
   idle than the pool keeps.

8. **Patches are marked.** Every change to a vendored upstream file sits
   between boundary comments (`── pdf_manipulator patch ──` in pdf_oxide,
   tiny-skia and ttf-parser, `── office_kit patch ──` in office_oxide).

---

## Glossary

One name per concept. A name in this table means the same thing in the Dart
runtime, the Rust host layer, the web executor script and every document.

| Name | Meaning |
|---|---|
| **instance** | One `Pdf()`: a router and its lanes. |
| **executor** | The platform resource: one Rust thread with its engine state (native), or one Web Worker with its wasm instance (web). The pool owns it. Its states are booting, idle, leased, draining, dead. |
| **engine state** | What one executor holds between resets: open documents, editors, builders, the handle counter and the engine caches. Rust `EngineState`. |
| **engine caches** | The parsed fonts, the CMaps, the font environment and the report of the fonts a render substituted, of one executor. Rust `EngineCaches`, owned by the engine state. |
| **pool** | The one owner of the executors of a platform configuration, page- or process-wide: budget, idle set, order, prewarm, keep line. `ExecutorPool`. |
| **booter** | The per-platform object that boots executors and reports the I/O mode, the default concurrency and the pool key. `ExecutorBooter`. |
| **boot** | Start an executor until it is ready for a lease. On web the handshake is booted → init → ready. |
| **prewarm** | Boot one executor ahead of the first job, once per pool. |
| **lane** | One instance's queue of work: its pins, its holds, and a lease on one executor from its first job until it is idle with nothing pinned or held. `Lane`, in `pool.dart`. |
| **lease** | One lane's use of one executor, named by a number from the executor's own counter. The number is never reused. Every message carries it. The executor drops a message that carries an older one. |
| **lease adapter** | The platform-blind driver of one lease. It has five verbs (`submit`, `cancelJob`, `releaseHold`, `reset`, `drain`) and decides nothing. Dart `Lease`: `NativeLease`, `WebLease`. |
| **router** | One per instance. It translates handle ids, pins handles to lanes, places other jobs on the least loaded lane, owns resources, replays preludes and ends lanes on dispose. `Router`. |
| **op** | The engine operation named on the wire: an `EngineOp.wire` string. |
| **request** | The encoded bytes of one op and its arguments. |
| **job** | One request submitted to one lane, with its cancel flag. Created → queued → posted → running → done, cancelled or failed. Every accepted job posts exactly one result. |
| **post** | The one result a job sends back: native to its Dart port, web as the `result` message. Cleanup of the job's resources waits for it. |
| **task** | The public `PdfTask` the caller holds. It maps to one job, or to several for a combinator. |
| **cancel flag** | A set-once flag that ends a job: the job's own flag (set by `PdfTask.cancel`) and, on native, the executor's flag (set by terminate). On web the job's flag is a word in a `SharedArrayBuffer`, or a blob URL the main thread revokes. |
| **cancel poll** | The engine reading the cancel flag once per page, image or rule batch. Rust `CancelCheck`. |
| **hook** | The Dart `CancelHook` that binds `PdfTask.cancel` to the actions it runs. |
| **reset** | Replace an executor's engine state with a new one between leases. |
| **drain** | End a lane's use of its executor: waiting jobs complete cancelled at once, the running job is cancelled, and the lane is done when that job has posted. |
| **release** | A lane gives its executor back and stays usable. Its next job leases again. |
| **end** | A lane is finished for good, because the instance was disposed. |
| **retire** | The pool's decision to remove an executor from its count and terminate it. |
| **terminate** | The platform act that stops an executor: `worker.terminate()` on web, `executor_terminate` on native. |
| **dead** | An executor whose engine trapped or panicked. It is never leased again. |
| **keep line** | The heap peak at which a returned executor is retired instead of reset. `KEEP_BYTES`. |
| **heap** | An executor's peak live bytes since its last reset. `Executor.heapBytes`, wire field `peak`. |
| **prelude** | A job the router replays on every new lease before the user's jobs. The instance's fonts (`configureFonts`) are one. |
| **pin** | A handle bound to the lane whose executor holds its engine handle. |
| **engine handle** | The id of a document, editor or builder in one executor's engine state. Ids collide across executors. |
| **global handle id** | The router's id for a pinned handle. It never collides. |
| **handle** | The public owned object (`PdfDocument`, `PdfEditor`, `PdfBuilder`). |
| **kept source** | A job's source that the engine moves into a handle, so its I/O outlives the job. |
| **hold** | The lane's platform object for a kept source, named by an opaque token: a native channel kept registered, or a web reader filed in the handle's group. |
| **resource** | The router's id for the holds of one handle. They are released together with the handle. |
| **channel** | The native pair of shared buffer and condition variable that serves one source or one sink to the thread. Native only. |
| **source**, **sink** | The public `DataSource` and `DataSink`. In an op, `source 0` is the first one. |
| **reader**, **writer** | The Rust `Read + Seek` and `Write` adapters over a source or a sink (`CallbackReader`, `JsCallbackReader`, `BoxedWriter`). Rust only. |
| **registry** | Rust's table of executor keys to controllers (`TABLE` in `executor_table.rs`). |
| **thread budget** | Rust's cap on started executor threads, `MAX_EXECUTORS_GLOBAL`, with a first-in-first-out queue of pending starts. |
| **slot** | One started-thread allowance in the thread budget. |
| **host layer** | `vendor/pdf_oxide/src/host/`: everything of ours inside the engine. |
| **engine crate** | `engine/`: the crate the shipped library is built from. It depends on the fork by path and adds no code of its own. |
| **mode** | The I/O mode, `PdfIoMode`: native, atomics, jspi, opfs or asyncify. |

---

## The four layers

Each layer has one job and never imports from a layer above it. The full file
list is in **Source tree**.

**Layer 1 — Consumer API** (`lib/src/ops/`). `Pdf` holds the lifecycle and
every door: the handle doors (`open`, `edit`, `build`), the scope doors (`read`,
`rewrite`, `buildTo`) and the one-call doors (`merge`, `split`, `compress`,
`sign`, ...). `PdfDocument`, `PdfEditor` and `PdfBuilder` are the handles.
Platform-blind; it talks only to the abstract `PdfBridge`.

↓

**Layer 2 — Bridge** (`lib/src/bridge/`). One `SharedBridge` for both
platforms. It encodes each op to bytes, sends it through the `PdfTransport`,
decodes the response into typed Dart, makes every `PdfTask` with its
`CancelHook`, and aborts the sinks of an op that ends cancelled or failed.
Platform-blind.

↓

**Layer 3 — Runtime** (`lib/src/runtime/`). The `Router` pins handles and
places jobs. Each of its lanes leases an executor from the `ExecutorPool`.
A lease adapter (native over FFI, web over `postMessage`) drives each lease, and
an `ExecutorBooter` boots the executors. The adapters move bytes and serve
`readAt` and chunk callbacks on the main isolate. They make no routing
decision and hold no PDF knowledge.

↓

**Layer 4 — Host layer** (`vendor/pdf_oxide/src/host/`, entirely ours). One
entry point (`bridge_api.rs`, cfg-gated for native `extern "C"` and wasm
`#[wasm_bindgen]`) over a binary parser and one op unit per op. Upstream's own
`ffi.rs` and `wasm.rs` are never called and are patched only where the engine's
types force it (see **Upstream patches**).

---

## Data flow

### Simple op (one source, no output)

```
pdf.open(PdfInput(source))
  ↓
SharedBridge.open()
  │  encodeRequest('open', {sourceLength: N})  →  request bytes
  ↓
Router.execute(request, sources: [source], keepSources: {0})
  │  pin lookup, or placement on the least loaded lane
  │  the lane leases an executor when it holds none
  │
  ├── Native: executor_submit via FFI → executor mailbox
  └── Web:    postMessage → executor_worker.js → execute via wasm
  ↓
bridge_api.rs  (the same code on both targets)
  │  Request::parse(bytes) → registry::find("open") → the op unit's handler
  │  source bytes served on demand through the reader (readAt)
  ↓
response bytes → decodeResponse → the router swaps the engine handle id for a
global handle id → PdfDocument
```

### Multi-source op (primary PDF plus a secondary input)

```
editor.appendPages(other)
  ↓
SharedBridge: _exec(editorMergeFrom, {sourceLength: N},
    sources: [other],        ← the secondary source, index 0 of this job
    keepSources: {0})        ← kept for the editor's lifetime
  ↓
Router.execute(...)
  │  the lane serves readAt by source index
  │  on success the hold joins the editor's one resource
  ↓
bridge_api.rs
  │  source 0 = other, read through the reader in read-buffer pieces
  │  the editor walks the other document's page graphs and records ids only;
  │  the reader stays inside the editor and the save streams each object from it
  ↓
response bytes
```

The editor's own source and every appended source share one resource id and one
release (`editorDispose`, then `releaseSource`). An append that fails registers
nothing: the router releases the job's holds at once.

### Editor mutations — staged, except the destructive ones

`DocumentEditor` never changes the source `PdfDocument`. It is a copy-on-write
overlay: each mutation files its *intent* into a staging field, and
`save_to_bytes()` writes the whole set in one pass.

```
editor.rotatePages()  → modified_page_props[page]     (params only)
editor.removePages()  → page_order                    (index list)
editor.addWatermark() → overlay_additions[page]       (elements)
editor.setMetadata()  → modified_info
                              ↓
                        save_to_bytes()   ← every byte is produced here
```

Each Dart call is a real round trip to the engine (`_mutate` →
`handle_editor_mutate` → `dispatch::edit_*`), so a bad argument fails at the
call, not at save. Only the *writing* is deferred.

**Destructive ops are the exception: they do their work at call time.**
`applyRedactions` and `redact` both run the shared `destroy_regions_on_page`
core at once (prune glyphs, prune images, scrub font subsets) and stage the
*result*, not the request:

```
editor.applyRedactions()
  │  RegionSet = /Redact annots + regions queued by markRedaction
  │  destroy_regions_on_page()          ← the removal happens NOW
  └─→ redacted_pages[page]        = the regions, the report, and what the
                              ↓       pass decided (copies, dropped annotations)
                        save_to_bytes()
                          ├ the pass runs again from the source into the
                          │ page's single new /Contents, and must decide
                          │ the same; the cosmetic overlay path is skipped
                          └ only objects the document still reaches are
                            written, whatever the save options say, so an
                            original stays exactly when kept content names it
```

The asymmetry is deliberate. Ordinary mutations are additive or positional, so
they compress to a few parameters the writer can compose. Removal cannot: the
content stream has to be parsed and rewritten, and there is no parameter form
of "these glyphs are gone". Running it at call time also makes the returned
report (regions, glyphs removed, bytes removed) and `redactionCount()` true
before the file is written.

Redaction is therefore a two-phase lifecycle: `markRedaction` marks (staged,
like every other op) and `applyRedactions` destroys (at call time). `redact` is
the same destructive core in one call over its own regions. A page destroyed
before is destroyed again over its earlier regions, so the later record keeps
what the earlier one removed.

---

## The runtime

A `Pdf` has one `Router` (`router.dart`). Its lanes (`Lane`, in `pool.dart`) lease executors
from the `ExecutorPool`, and a lease adapter (`NativeLease`, `WebLease`) drives each lease.
The router and the pool run on the main isolate's event loop: one owner, no lock. An engine
state has one owner too, its executor. Only the executor key, the mailbox, the cancel flags
and the channel registry cross threads.

### The pool

One pool serves every instance of a platform configuration (`ExecutorPool.of`, keyed by the
booter's `poolKey`: one key on native, the `executor_worker.js` URL and I/O mode on web). It lives as long
as the process or the page.

```
booting → idle → leased → draining → idle
                                   ↘ dead
```

- **Budget.** At most `kMaxExecutors` executors are live (booting, idle, leased or
  draining), a fixed number, not derived from the device. A terminated executor leaves the
  count at once, so a waiting request is served the moment one is freed.
- **Order.** A request takes the idle executor with the smallest heap, else boots one under
  the budget, else waits. Waiters are served in arrival order. A booting or draining
  executor counts as on its way to idle, so a `Pdf` disposed and replaced in a loop reuses
  one executor. It counts so for `kCoverFor` only; then it is recorded as a slow transition
  and hides no waiter.
- **Prewarm.** The first use boots one executor ahead of the first job. A failed prewarm
  is silent; the first request boots again.
- **Release and retire.** The pool drains the lane, reads the executor's heap, then resets
  it (a lane that never ran a job skips the reset). It terminates the executor instead when
  the engine died, the reset failed, the heap reached the keep line (`kKeepBytes`, the
  mirror of `KEEP_BYTES`; see **Memory**), or more than `kMaxIdleExecutors` are idle.

### The lane

The router makes a lane when none exists, or when all are busy and fewer than
`PdfConfig.concurrency` exist (else the booter's `defaultConcurrency`, `max(2, cores ÷ 2)`).
A job with no handle goes to the least loaded lane.

- **Pins and holds.** A job on an existing handle runs on the lane that owns it: ops on one
  handle run one after another, ops on different handles in parallel. The router maps the
  global handle id to the engine handle id, because every executor counts engine handles
  from 1. A lane keeps its executor while it has a pin or a hold.
- **Lease on first job.** A lane has no executor until its first job. The job waits in the
  lane while the pool serves the request; then the preludes run, then the waiting jobs, in
  order. A failed boot fails the jobs waiting for it.
- **Release when idle.** After every job the router asks whether the lane has no job, no pin
  and no hold. If so, `Lane.release` gives the executor back. The next job leases again, and
  waits for the returned executor for `kCoverFor` at most.
- **End on dispose.** `Router.dispose` ends every lane (`Lane.end`): waiting jobs complete
  cancelled at once, the running job is cancelled, and the executor goes back to the pool
  when that job has posted. The router clears its maps and returns.

### The lease

A lease is one lane's use of one executor. Its number comes from the executor's own counter
(`begin_lease` on native, `WebExecutor.beginLane` on web), starts at 1 and is never reused.
A native executor refuses a lease while a job is outstanding or a held channel is
registered. Any executor refuses one after its engine died.

- **Every message carries the number.** Native: `executor_submit`, `executor_job_cancel`,
  `executor_reset` and `executor_hold_release`. Web: every message after the boot handshake
  has a `lease` field.
- **Stale drop.** Native `admit_job` answers a job of an older lease with
  `STALE_LEASE_MESSAGE` and touches nothing else; a cancel under an older lease changes
  nothing. On web the adapter ignores a message of another lease. The executor serves its
  current lease or, while idle, a newer one; a newer one a busy executor cannot admit is
  answered with an `error` that has `protocol: true`.
- **Adapter verbs.** `submit`, `cancelJob`, `releaseHold`, `reset`, `drain`, and nothing
  that decides: `adapter_decides_nothing_test.dart` fails when an adapter file names an op,
  a handle or a pin.

### The job

```
created → queued → posted → running → done | cancelled | failed
```

The router creates the job. It queues in the lane while no executor is leased, then in the
adapter (the native mailbox, or a queue in Dart on web, because a Worker cannot look into
its own message queue). An executor runs one job at a time.

**Every accepted job posts exactly one result:** a success, an engine error, the cancelled
status, the stale-lease error or the dead-engine error. Native `SlotGuard` posts for the
jobs queued on an executor terminated before its thread started.

**Cleanup runs after the post.** Dart frees a job's buffers and closes its callbacks only
when the post arrives, and the native executor removes a job's channels from its wake
registry before it posts. So no thread calls a closed callback (a fatal abort on Windows).

### Engine state and reset

`EngineState` holds an executor's documents, editors, builders, handle counter and
`EngineCaches`: parsed fonts, CMaps, the font environment and the fonts a render substituted. `EngineState::new`
installs the caches in a thread-local pointer for its life, so no upstream signature
changed. With none installed (the bindings, upstream tests) `caches::with` uses one process
default. On wasm32 a `thread_local!` is a plain static, so the same source is per executor
on both platforms.

A **reset** drops the engine state and makes a new one. Documents, editors, builders, caches
and the font environment go; the thread or Web Worker and the wasm instance stay. `install` also
empties the thread-locals the engine keeps (warning sink, resolving stack, office context,
rasteriser fill count) and starts the heap peak over. A reset is refused while a job is
outstanding (`executorBusyMessage`).

The font environment (`PdfConfig.fonts`) is per executor, so the router keeps it as a **prelude**
(`configureFonts`) and replays it at every lease. `engine_proofs/shared_state.txt` lists every
static and thread-local of the engine with its class (`executor`, `thread`, `machine`,
`registry`, `upstream-binding`); `shared_state.rs` fails on one that is not listed. The
machine's own caches (the shipped faces, the bundled face database, the renderer's font and
face caches) stay process-wide and are counted to the process (`heap::process_owned`).

### Thread budget and registry (native)

Dart holds executor keys, never pointers. `TABLE` in `executor_table.rs` maps a key to its
controller; keys come from a counter and are never reused, so a call that races a terminate
finds nothing and gets a defined answer. The thread budget (`MAX_EXECUTORS_GLOBAL`) caps started
executor threads in the process. At the cap, `executor_boot` still returns a key, and the
thread starts later, first in first out, when an exiting thread hands over its slot
(`SlotGuard`, also on unwind). A boot queues; it never fails. A caller meets the pool's
`kMaxExecutors` first; the thread budget is reached only while terminated threads linger.

**Terminate** is instant, idempotent and never joins: set the executor's cancel flag, wake
every parked channel under its lock, close the mailbox, remove the key. After it returns, no
callback fires for that executor.

### Dead executors and panics

Native: `handle_request` runs under `catch_unwind`. A panic sets `dead` before the job's
post, drops the engine state and closes the mailbox; later jobs post `ENGINE_DEAD_MESSAGE`.
Web: a wasm trap (`WebAssembly.RuntimeError`) is posted with `trap`, and the lease adapter
marks the lane dead. The result carries `executorDied`. The router takes the lane out of
placement, fails the handles pinned to it with `engineDeadMessage` (disposing one succeeds),
and gives the executor up once its jobs have answered. The pool finds the engine dead and
terminates it. The next job boots another.

### Web executors

An executor is a Worker running `executor_worker.js`. The booter compiles a wasm module once
per page, keyed by the SHA-256 of its parts, and hands it to each executor: a page that reaches
the same engine at two locations compiles it once. A compile that failed is kept per location,
so a broken host is not asked again; the parts tests set the compiled modules aside and put
them back (`setCompiledModulesAside`, `restoreCompiledModules`).

- **Boot.** `booted → init → ready`. The executor announces `booted` when its message handler
  is attached, because a message posted earlier is dropped. No deadline applies: every
  failure arrives as a typed error. Before `ready` the executor takes a Web Lock, in every
  mode; the browser releases it when the executor dies.
- **Terminate.** `worker.terminate()` is a request. The adapter completes its pending jobs
  as cancelled at once, and the pool's count does not wait for the browser to reap the
  executor. In OPFS mode the booter reclaims its directory once it can acquire the lock.
- **Reset.** A web executor also drops its readers and job files and empties its own OPFS
  directory. Its wasm memory does not shrink (`mem`, a diagnostic); it reports `peak`.
- **An unanswered `createSyncAccessHandle`.** The call that creates the handle of a fresh
  pre-copy file can stay unanswered; Chrome has been seen to do it under full CPU load.
  Nothing waits for that call but the write that made it. A reset, or the end of the job,
  sets the file aside. The call's own continuation closes the handle, removes the file and
  takes it off the abandoned list if the call ever settles, and the directory cleanup skips
  a listed file. A live pre-copy write gives the call `kCreateHandleWait`, then sets its
  file aside and creates the handle once on a fresh file. If that call is not answered
  either, the write fails and the job fails with `PdfIoFailed`. The executor reports abandoned
  files on `resetDone` and a retried create on the write's acknowledgement. Both are counted
  (`WebExecutorBooter.abandonedFiles`, `WebExecutorBooter.retriedCreates`), and the suites
  assert they stay zero.

---

## Cancellation

### The outcome contract

`PdfTask.cancel` documents this contract.
- If the engine had not finished when the cancel landed, the task resolves with
  `PdfCancelled` and the operation did not happen. A mutating op leaves its handle exactly
  as before. A sink the op wrote to is aborted (`DataSink.abort`: called once, no write
  after it, and the owner still closes it), so it holds no partial output.
- If the engine finished first, the task resolves with its result, as if cancel had not been
  called. One exception: an op that opens a handle (`open`, `editorOpen`, `builderCreate`)
  is disposed by the library and resolves with `PdfCancelled`, because a cancelled caller
  never received the handle.
- A combinator (`read`, `rewrite`, `buildTo`, `readOnce`, `editOnce` and the one-call doors)
  resolves with `PdfCancelled` whenever cancel was called before it finished. Its handle is
  the library's and is disposed. Its output sink is aborted.
- `isCancelled` reports the request, not the outcome. A task nobody listens to absorbs
  `PdfCancelled` silently; any other failure on it is raised into the zone.

A mutating op is all or nothing. Every edit of a live editor (`editorMutate` and
`editorMergeFrom`) runs under `editor.undoable`, and commits only when it answers ok and no
read of the job failed or was cancelled. The second half is needed because the engine can
take an unreadable object for a missing one and finish the edit without it: after such a
read the job answers an error (or cancelled), nothing it read is cached, and the edit is
undone. `engine_proofs/failed_jobs.rs` fails and cancels every read of those ops in turn.

A job that failed keeps no channel it does not need: the native executor marks the channel
of a source whose reader the engine dropped, and Dart frees it with the job. A channel it
did not mark stays with the handle the job ran on until that handle is disposed. Web drops
a failed job's readers in the worker.

Three mutations poll for a cancel while they run:
`reduceImages` stages its replacements after its last image; `convertToPdfA` runs under
`editor.undoable`, which restores the editor on any error; `applyRedactions` and `redact`
stage their result only after every page's pass ends. `engine_proofs/cancel_at_every_poll.rs`
and `cancel_polls.rs` cancel each at every poll and assert the editor is as before or the op
succeeded.

### From task to job

`PdfTask.cancel` calls its `CancelHook`. The router registers the job's cancel with the hook
when it submits the job (`lane.cancelJob`). A cancel before the submit resolves the op as
cancelled without reaching a lane; the router checks cancel and dispose again, synchronously,
just before the submit, so a same-tick dispose cannot start a lane nothing ends.

- A job waiting in the lane or the adapter queue completes cancelled at once and never
  reaches the engine. A running job has its cancel flag set and its parked I/O woken. The
  executor survives, and the job's result posts as cancelled.
- The engine never rewrites a success: an op that creates a handle and finishes in the same
  window as its cancel has put a document in the executor, and only the router can name it.
  The router disposes that handle on its own lane (`_disposeOrphan`) and the caller gets
  `PdfCancelled`. A failure after a cancel reads as the cancelled status. On web a success
  waits for its sink writes before it ends.

### The cancel flag, per mode

| Mode | Flag | How the engine reads it |
|---|---|---|
| native | The job's `AtomicBool`, filed in `cancel_flags` before the job is queued, and the executor's (terminate). `CancelFlags` holds both. | `CancelCheck::from_flags` loads both. |
| web with `SharedArrayBuffer` | A word of a per-job `SharedArrayBuffer` (`cancelSabBytes`). The main thread stores 1. | The wasm import `host_cancelled` loads it. |
| web without (OPFS, and JSPI or Asyncify on such a page) | A per-job blob URL (`cancelUrl`). The main thread revokes it. | `host_cancelled` polls it with a synchronous XHR, at the job's start and then at most once per `CANCEL_POLL_MS`, with a fragment the URL never had (Safari answers a repeated blob URL after its revoke; a blob URL is looked up without its fragment, so every other browser answers as before). A poll that times out (`CANCEL_POLL_TIMEOUT_MS`) is not a cancel; a failed poll is one only when a blob URL the worker made itself and never revoked still answers. The worker asks that URL once at boot, and where it fails (a content policy whose `connect-src` lacks `blob:`) the boot fails with `PdfUnsupported`. Asyncify keeps this path: it reads the flag where it already does, and unwinding at the poll would add nothing. |

Parked I/O is woken separately. Native: a job cancel takes each channel's pair mutex, sets
`FLAG_CANCELLED` and notifies. Web: a pending read or write is answered with the cancelled
status, and an OPFS pre-copy waiting on the caller's `DataSource` is woken (`cancelWake`).
The cancelled error is `ErrorKind::Other`, because `std` retries `Interrupted`.

### The cancel poll

Readers and writers check the flag at every I/O call. A loop that works between I/O calls
calls `CancelCheck::check` (or `each`, or a `Stride`, which checks every `STRIDE` iterations
of an inner loop) once per page, image or rule batch. Code with no check in scope calls
`cancel::poll`, which reads the check that `handle_request` entered for the job. A cancel
therefore stops a running op within one unit of work, even when the loop makes no I/O call.

### The combinator's one hook

A `CancelHook` holds any number of actions. `register` returns the function that unregisters
one, `cancel` runs each once, and an action registered after the cancel runs at once. A
combinator opens its handle through `_own`, which gives the handle the combinator's hook as
its scope; each op on that handle registers its cancel with the scope while it runs.
Cancelling the combinator cancels every op in flight, makes a later op fail at once without
reaching the engine, skips the save and disposes the handle. The dispose op carries no
scope, so it always runs. A handle the caller opened has no scope.

### The walls

- `make test-fuel` (`tool/fuelprobe`) runs every op in wasmtime with fuel metering. It fails
  any gap of work between two polls over `MAX_GAP`, and any case under `MIN_TOTAL`.
- The same run judges each op's total work against `tool/fuelprobe/totals.tsv`
  (`tool/fuelprobe/host/src/totals.rs`). The guest's random source is fixed and it builds on
  `RUST_VERSION`, so on one host triple a total is exact from run to run and across CPUs; only
  CI's triple, x86_64-unknown-linux-gnu, writes the file and is judged exactly, another host
  within 0.5%. A total may not rise 10% past its anchor, the total at the last release. This
  is the wall that catches the engine doing twice the work.
- `tool/check_cancel_polls.sh` (in `make test-guards`) fails a loop over a document-scale
  collection that does not poll; `tool/cancel_poll_allow.txt` lists the exceptions.
- `engine_proofs/cancel_polls.rs` and `cancel_at_every_poll.rs` cancel at every poll and
  assert the document or editor is as before. `pdf_cancel_battery`,
  `pdf_combinator_cancel_battery` and `pdf_abort_battery` assert the contract per platform.

---

## Memory

### The promise

Memory is bounded for any number of pages. Every operation stays under a fixed ceiling
over the memory the process already holds, whatever the size of the file (the `limit`
rows of `tool/memprobe/src/main.rs`). One input does not fit that ceiling: the text of a
page. Reading order is a sort over all the text pieces of a page, and the first word can
be the last piece in the file, so no text leaves until every piece of the page is read. A
page's text table is whole by nature, like the xref. So one page's text costs a declared
amount per text piece of the one page being read, on top of the ceiling.

The amounts are in `host/piece_budget.rs`: `EXTRACT_BYTES_PER_PIECE` and
`EXTRACT_BYTES_PER_FONT` for a whole extraction (per text run and per font the page
names), and the stage budgets `STAMP_BYTES_PER_PIECE`, `DEDUPE_BYTES_PER_PIECE`,
`ASSEMBLY_BYTES_PER_PIECE` and `LOAD_FONTS_BYTES_PER_FONT`. Engine proofs
(`engine_proofs/mem_page_text.rs`) assert each, and the `extractAll fonts` and `tagged`
rows of `make test-memory`, at one and two times the page, hold the engine to them: their
limit is the ceiling plus those amounts, so the slope is tested, not one point. An external
sort that spills sorted runs to storage would keep one page under the plain ceiling; it is
not built, and the trigger to reconsider it is a user with single pages too large for the
per-piece cost and real storage to spill to.

Converting an Office file to PDF is the one operation outside the ceiling: office_oxide
parses the whole document into its model, so the conversion costs that model, in
proportion to the file. Nothing is skipped or refused at any size. The rows
`convertToPdf docx64` and `pptx64` of `make test-memory` hold that cost.

`convertToPdfA` holds the one metadata packet it patches, once, until the save writes it.

A codec's input is read whole only when its decoder cannot read a stream (JPEG 2000,
JBIG2). A JPEG on a lane is decoded from its stream at the reduction that covers its
placement, or at its size; the file is the image only when the library returns it as bytes.
A fax image is read from the line decoder a row at a time.

### The counting allocator and the heap

One `#[global_allocator]` (`Counting` in `host/heap.rs`) forwards every allocation to the
platform allocator (the module's own on wasm32) and counts it twice: in a per-thread pair
of live and peak bytes, and in a process-wide pair.

- An executor is one thread, so the per-thread figure is the executor's **heap**, blind to
  every other executor. It is the peak of live bytes since the last reset. `install`
  starts it over; `Executor.heapBytes` reads it. Native stores it in the controller after
  each job and each reset (`executor_heap_peak`). A web executor exports `heap_peak` and
  posts it as `peak` on `result`, `error` and `resetDone`. Native and web mean the same
  thing by it.
- Memory that crosses a thread would skew the figure, so the boundary moves it by hand:
  `heap::adopt` for the request and channel lists that Dart allocates and the executor
  frees, `heap::release` for the response the executor allocates and Dart frees.
  `engine_proofs/heap_counts.rs` and `executor_boundary.rs` assert it.
- The bundled faces, their parsed form and their database serve every executor. They are
  made inside `heap::process_owned`, which counts them to the process. A caller's face
  belongs to its executor's env and is counted there: the env parses it once, when something
  first draws with it, and keeps it with no budget while the env lives, a view of about 3 KB
  into the bytes the env already holds that copies no table.
- A font the machine has no face for is drawn with a bundled Liberation face
  (`host/font_embed/faces.rs`). A face is decoded when a page first draws with it, held
  once for the life of the process and counted to the process. One text face is about
  0.37 MB, all twelve 4.4 MB; the ZapfDingbats face is 38 KB. On web each worker is its own wasm instance, so each lane
  that renders holds its own copy: the ceiling is 4.4 MB times the number of those lanes.
- The web `mem` field is the wasm linear memory. It never falls and no decision reads it.
- On web, a non-Blob source under the transfer budget is copied once into the worker, as the
  pre-copy copies it to disk. The worker's `held` field is the sum of those copies; it is a
  diagnostic, and `Blob`-backed readers hold nothing.

### The keep line

`KEEP_BYTES` (`host/heap.rs`) is the heap peak at which a returned executor is retired
instead of reset. The next job boots a replacement. The line is one resident document
(its object cache `DEFAULT_OBJECT_CACHE_MAX_BYTES`, its content cache
`CONTENT_CACHE_BYTES`, its fonts `DOCUMENT_FONT_BYTES`, or the two fonts it used last where
they take more) plus one operation, which holds up to `PAGE_HELD_FONT_BYTES` of the large
fonts (`PAGE_HELD_FONT_MIN` or more) of the page it reads and `PAGE_HELD_FORM_BYTES` of its
large forms' images, and peaks at
most the ceiling above its own baseline. The rows of `limit()` that hold a whole raster or
model are exceptions with their own ceilings: `hugeJpeg`, `hugeJpeg1to1` and `hugeCmykJpeg`
(render, reduceImages), `hugeJbig2` (render, extractImages: the decoder's 1-bit page bitmap, read a row at a time; a page that needs more than `DECODED_IMAGE_LIMIT`, 256 MiB, is a resource-limit error), `convertToPdfA xmp64` (the
ceiling plus the packet) and `convertToPdf docx64` and `pptx64`. Their executors are retired
by design. Dart's `kKeepBytes` mirrors the constant, and
`keep_bytes_test.dart` reads `heap.rs` and compares them.

### The wall

`make test-memory` runs the probe's own tests, then the probe, in a release build. The
probe builds its inputs once (`many` pages, `huge` streams, a damaged file, an encrypted
file, forms and others), runs each wire step on each of them, and prints one line per
step: `<op> <input> peak_over_baseline=… limit=… ok|FAIL`. It reads the process-wide pair
and exits 1 on any FAIL.

### What the engine holds

The transport is bounded on every path (see **Streaming I/O**). The engine's own memory
is a separate claim, and these paragraphs state what each op holds.

Open, `extractPages`, the full and the incremental save, sign and compress hold the
ceiling on both probe inputs, and so does the full save of a large encrypted stream. The
engine reads through an object cache bounded by `DEFAULT_OBJECT_CACHE_MAX_BYTES`, copies
unchanged streams in fixed pieces (an encrypted stream is decrypted in the same pieces),
and reads page facts without keeping the page dictionaries. A stream of a document is a
window onto the document's bytes that reads itself. Merge keeps the merged
document open with its own small object cache, records only the ids of the objects each
page reaches, and writes every merged object one at a time from that document.

One lint holds the rest: `tool/check_whole_buffers.sh`. A site is an engine call that
hands back every byte of a stream, a file or a page in one buffer (the patterns of
`tool/whole_buffer_patterns.txt`, found in the code of `vendor/pdf_oxide/src` outside tests
and `engine_proofs/`). A `read_to_end` or `read_to_string` on a chain with a `.take(N)` is a
window, not a site, and the body of a whole-read helper is not a site either (its callers
are). Every site fails the build unless it is a line of `tool/whole_buffer_allow.txt`,
which has two classes:

- `table:` admits the kinds that are whole by nature: a font program, a sampled function, a
  PostScript calculator function (a Type 4 program, evaluated per sample in O(its own
  length)), an ICC profile, the CMap table, a DER certificate or the DSS, the xref stream,
  one object-stream member, a progressive JPEG raster, a JPX recompressed at full size, a
  JBIG2 stream and its globals and a JPX codestream (the last two because hayro-jbig2 and
  OpenJPEG take `&[u8]`). Any other word after `table:` fails.
- `unreached:` admits a site no lane can reach, and the script proves it instead of
  trusting the line. One proof must hold: the site is under a `#[cfg(feature = "x")]`
  (or in a module declared under one) where `x` is in neither feature string of
  `build.json` nor implied by one in the Cargo.toml of the engine, or in a file no `mod`
  line declares; or its function takes a `Path` (a lane holds a `DataSource`, never a
  path); or the names its function is called through, and those of each function that
  calls it, appear in no file under `src/host` and none under `lib/`. A free function is
  called through its name, a method through its type and its trait, since a method name
  is never unique; a `use`, `struct`, `enum`, `trait` or `impl` line is no call, and a
  caller in `#[cfg(test)]` code or under `engine_proofs/` is not a caller. A line whose
  proof fails fails the build.

A bound is no class: the `.take(N)` in the code is the window. An allow line that matches
no site fails too, so the file cannot outlive the code it excuses. `--sites` lists every
site, its key and the proof that holds for it.

`extractImages` writes each image to a sink the caller's factory returns, on the same
chunked wire as `render` (one shared framer in the engine, one shared delivery in Dart).
The wire has a header (`kind`, `page`, `index`, `width`, `height`, `bitsPerComponent`,
`encoding`, `color`), data frames of at most `DATA_FRAME_BYTES`, an end frame, and then
the terminator. A JPEG or JPEG 2000 stream goes through byte for byte, decrypted and
never decoded. Every other image is a PNG written row by row from the image cursor, with
its `/SMask` or `/Mask` stream as the alpha channel. The library closes the sink of the
image in flight on an error or a cancel. Images already delivered remain.

`reduceImages` reads an image the same way. The rows come from the image cursor (a
raw-sample stream a strip at a time, a DCT image at the reduction that covers the target,
fax and JBIG2 bitmaps at one bit a pixel, a CMYK image's samples as stored). They go one
at a time through the row resampler and into a row encoder: Flate with predictors, CCITT
G4 by line, or a baseline JPEG whose encoder takes MCU rows. The JPEG uses the standard
Huffman tables, because optimised ones need every coefficient before the first byte. The
engine holds a strip or the codec's raster, the resampler's rows, and the encoded output
of the one image being rewritten, which is the unit the editor stages. A soft mask goes
through the same pipe at its parent's new size. A stored JPEG that is not downsampled is
kept (its quality is read from its first megabyte), unless the policy recompresses JPEGs.
The exceptions hold one raster: a progressive JPEG (the `hugeJpeg` row), and a CMYK JPEG,
which is decoded from its stream at its size (the `hugeCmykJpeg` row).

`render` writes each page to a sink the caller's factory returns. The engine rasters the
page in bands (`BAND_BUDGET_BYTES` of raster at a time), passes each band's rows to a PNG
row encoder (or, for `rgba`, writes the rows as they are), and cuts the bytes into frames:
a header (`kind`, `page`, `width`, `height`, `format`), data frames of at most
`DATA_FRAME_BYTES`, and an end frame, then one zero-length terminator after the last page.
Dart opens the page's sink at the header, awaits each data write before the engine goes on
(back-pressure), and closes the sink at the end frame. Neither side holds a page: the
engine holds a band, three PNG rows and one data frame; Dart holds one chunk in transit.
An error or a cancel closes the sink of the page in flight. Pages already delivered remain.

The engine reads an image on a page as the bands reach it and never decodes it whole. It
keeps one open decode per image for the page. A raw-sample image is read through its
filters a strip of rows at a time, and a pure scale-down is resampled row by row to its
device size. Any other transform (rotated, sheared, flipped or enlarged) is drawn from the
rectangle of source samples the band reaches, under the whole-page transform, so the pixels
are those of one whole raster. A DCT image decodes at the largest reduction that still
covers its footprint, and a JPEG 2000 image at the resolution level that covers it. Fax and
JBIG2 images stay at one bit a pixel, and a stencil is kept the same way, so only the
samples a band reaches become pixels. These limits hold:

- A progressive JPEG and a JPEG 2000 image at full size are one raster (the `hugeJpeg` row
  states the peak). A gray or RGB JPEG is read by MCU rows, holding three MCU rows of samples
  and the raster at the reduction; a CMYK JPEG is still decoded whole.
- A JPEG that no reduction covers is decoded from its stream at its size. jpeg-decoder holds a
  plane per channel beside the raster it returns, so the peak is about two rasters (the
  `hugeJpeg1to1` and `hugeCmykJpeg` rows); the file itself is never held.
- An image whose band footprint in the source is large (a rotation by an eighth turn spans
  the diagonal) holds the rectangle of that footprint.
- An image drawn flipped or quarter-turned is read again from its first row for each
  band, because the rows its band needs run against the order the stream gives them.
- The open decodes of a page share one byte budget. One that the budget evicted is read again
  from its first row when it is next drawn.

Every other buffer a page needs is a window onto the page too. A transparency group
(isolated or not, with knockout), a soft mask, a blend mode that needs a copy of the
backdrop, a Type 3 glyph, a text clip and a pattern cell each get a pixmap of the band's
rows, at their place in the page, and every composite is per pixel, so a band holds the
bytes the whole page holds. The depth of that nesting cuts the band's height, so memory
follows the nesting and not the page. A group's content is clipped to its `/BBox` (a
knockout group too), because the band culling takes the box for the form's extent. The
engine decides once for the page whether a soft mask's group paints nothing (a mask that
does is dropped, as the other renderers drop it), by drawing the group over the page's own
bands, because a band the group does not reach cannot tell. The content of a form, a
pattern cell, a glyph procedure and a soft-mask group is read as operators; a knockout
group holds its operators, since it replays them before each element. A tiling pattern
whose cell raster fits the texture budget is drawn once to a texture. One over the budget
is drawn tile by tile into the band, where the tiles sit on the lattice and not on the
pixel grid (the one documented difference), and a turned lattice shows its content instead
of the flat average colour a texture gives it.

---

## Streaming I/O

### The transport contract

Input and output move through fixed buffers, never a full-file buffer on the Dart side.
The test guards enforce the chunk limits (see **Test architecture**).

```dart
Future<({Uint8List bytes, Map<int, int> resourceIds})> execute(
  Uint8List request, {
  List<DataSource> sources,     // indexed 0, 1, 2, ...
  List<DataSink>   sinks,       // indexed 0, 1, 2, ...
  Set<int>         keepSources, // kept: the engine moves them into a handle
  CancelHook?      cancel,
});
```

### Per-operation I/O paths

| Operation | Input | Output |
|---|---|---|
| open | source 0 on demand | — |
| extract / search / validate / classify | source 0 on demand | bounded text |
| render | source 0 on demand | per page: header, data frames of at most `DATA_FRAME_BYTES`, end |
| extractImages | source 0 on demand | per image: header, data frames, end |
| editorSave | pinned source 0 | sink 0, PositionedWrite streams objects; `measure` counts into no sink; a save with neither is refused |
| builderSave | — | PositionedWrite streams objects |
| sign | source 0 in read-buffer chunks | sink 0, sequential |
| appendPages | source 0, the other PDF, kept for the handle's lifetime and read again by the save | — |
| addImageStamp / addAttachment / builder `image` | source 0, the secondary data, kept for the handle's lifetime and read by the save | — |
| convertToOffice (PDF → DOCX/PPTX/XLSX) | source 0 on demand | streaming ZIP via office_oxide |
| convertFromOffice (DOCX/PPTX/XLSX → PDF) | source 0 on demand; the package stays in its source and office_oxide holds the whole document model | CountingWriter streams objects |

### PositionedWrite — Write without Seek

PDF serialization needs byte offsets for the xref table but never seeks backward.
`PositionedWrite` captures exactly that:

- **`CountingWriter<W: Write>`** wraps any Write and tracks the position with a counter.
  It streams in constant memory to sinks that cannot seek.
- **`SeekWriter<W: Write+Seek>`** delegates to `stream_position()`. For Cursor, BufWriter
  and the like.

### Native I/O — condvar and shared memory

Each source gets its own `CallbackReader` and channel. Each sink gets its own
`CallbackWriter` and channel. The executor thread reads and writes through shared memory
with condvar synchronization, and checks `CancelFlags` at every wait. A thread asks for
bytes by posting to a `RawReceivePort`, and Dart serves them on the main isolate. It posts
rather than calls, since a call into a VM that has shut down aborts the process. No helper
isolate exists.

Dart answers a request with one call, `channel_answer_read` or `channel_answer_write`,
which locks the channel's mutex, stores the response word and signals the condvar. The
executor thread reads that word only under the mutex, so it sees the payload written
before the call, and for a write it overwrites the chunk only after Dart has read it.
Dart never stores the word: a plain store can become visible on ARM before the bytes
stored ahead of it.

A reader keeps the last blocks the host answered (`host/read_blocks.rs`): one window each, fetched
at an aligned offset, least recently used out, and a read inside one is a copy. The engine does
not read a source front to back. A merge walks the page dictionaries and the content streams in
two ascending runs far apart, and a watermark walks the streams from the last page to the
first, so a reader that kept only the last window missed on every read and asked the host for
the same block over and over: thousands of reads for a merge of two 1000-page PDFs or a
watermark of one, against a few dozen with the blocks. The readers of a job, and the readers a
handle holds from its earlier jobs, share a 4 MiB budget; each keeps between one and four
blocks, so the memory a source costs does not grow with the number of inputs past one block
each. The window of a source is its length rounded up to a power of two, between 64 KiB and
1 MiB and within its share of that budget (`constants::source_window`). The host sizes the
read channel to it (`channel_read_window`, the capacity word at offset 48 of the channel) and
the engine reads in blocks of it, so the `DataSource` is asked for at most that many bytes, at
an aligned offset: 64 KiB for a source of 64 KiB or less, up to 1 MiB for a large one. On web
the page's read buffer and the pre-copy bites follow the same function (`SabLayout.windowFor`,
pinned to the engine's table by `test/runtime/web/read_window_test.dart`).

### Web I/O — four modes, auto-detected

| Mode | Mechanism | Requires |
|---|---|---|
| **JSPI** | `WebAssembly.Suspending` suspends wasm, JS fetches async, wasm resumes | Chrome 137+ / Firefox 153+ |
| **Atomics** | `Atomics.wait` blocks wasm, JS fills a SAB, `Atomics.notify` wakes it | `SharedArrayBuffer` (COOP/COEP headers) |
| **Asyncify** | The instrumented wasm unwinds at the read or write, the worker awaits the answer and rewinds | The app shipped the Asyncify module (an entry in `pdf_manipulator_engine_manifest.json`, `asyncify: true`) |
| **OPFS** | Sources past the transfer budget (see **Web reader backings**) are pre-copied to OPFS disk, wasm reads through `SyncAccessHandle` | All modern browsers |

Detection (`WebExecutorBooter.resolveMode`, asynchronous: it first fetches the manifest, once per page and location), best first:

```
if (SharedArrayBuffer)           → Atomics  (streaming, needs COOP/COEP)
else if ("Suspending" in WebAssembly) → JSPI (streaming, no headers)
else if (getDirectory() resolves and a worker has createSyncAccessHandle)
                               → OPFS     (pre-copy; Asyncify measured ~2.2x slower)
else if (the manifest lists the  → Asyncify (streaming, no headers, larger wasm)
         Asyncify module)
else                             → PdfUnsupported naming both
```

### Web reader backings

A reader in the worker carries one of three backings, and the mode's read path above is the
fallback for a reader with none. The lane picks them per source when a job starts
(`_backSources`), and the worker reads by the first that is set (`hostReadAt`):

| Backing | Source | Moved how | Cost |
|---|---|---|---|
| **Blob** | a `BlobSource`, in JSPI, Atomics and Asyncify | the `Blob` goes in the exec message (`blobs`), by reference | none; the worker reads slices with `FileReaderSync`, any size |
| **Bytes** | any other source whose `length` fits in what is left of the transfer budget | read whole in bites of its window (64 KB to 1 MiB) on the main thread, then transferred as an `ArrayBuffer` (`buffers`); the caller's bytes are never the transferred buffer | its size, held in the worker |
| **OPFS handle** | a `BlobSource` in OPFS mode, whatever its size; any other source past the budget, in OPFS mode only | the pre-copy; for a `BlobSource` the worker makes it itself (`copyBlobToOpfs`: `FileReaderSync` slices through the same write, the `Blob` and its `opfsFiles` name both in the exec message, no chunk from the page) | disk, as before |

In OPFS mode a Blob read slice by slice in the worker measured slower than the pre-copy (about 30% on open+extract and 2x on merge of 105 MB), so a `BlobSource` is pre-copied there, and the Blob backing is for the three streaming modes.

The budget is `kTransferBytes` (16 MiB, at most half of `KEEP_BYTES`): the most source bytes
one lane may hold as copies in its worker, its own sources and its held ones together. A
source joins when it fits in what is left; one that does not takes the mode's path, and
nothing is an error. The lane counts the bytes of the copies its held groups keep
(`_heldCopies`), and the worker reports the same sum as `held` on `result`, `error` and
`resetDone`. A copied source is a snapshot at job start. A held group may mix backings: its
readers keep their order in the worker's reader map, and the lane's `_heldSources` holds a
`DataSource` only for a reader with no backing. A cancel during the whole read of a source
completes the job cancelled before its exec is posted, and a read that returns fewer bytes
than asked fails the job. A `File` changed on disk makes `FileReaderSync` throw, which the
host reports as an I/O error to the engine.

A worker mounts the readers its handle holds in front of a job's own, and passes their count to
the engine's door, `execute_own_sources`, which gives the op its own alone. The door's name says
that it takes the count: a worker that does not know it finds no export to call. Web files of
another version never run. The boot reads the record `setup` wrote and refuses another version,
or none; and a worker says at boot whether the loaded engine has the door (`heldApart` on
`ready`, `tellsHeld` on `booted`), so one that does not say it is refused with the same setup
message even when the record cannot be reached.

No document file is empty, so on web a job that writes one (`document_ops.dart` sorts the ops)
and ends ok with no byte in its sink fails with `PdfUnsupported`: the worker and the engine
beside it are of different versions, whichever they are.

### The font environment and the shipped faces

An executor draws and embeds with one immutable `FontEnv` (`host/font_env.rs`): the standard
faces (`bundled`, `none` or the caller's own), the caller's families by name, and an ordered
list of fallbacks, all from `PdfConfig.fonts`. The router replays it as the `configureFonts`
prelude on every lease. No font is read from the machine: `tool/check_device_fonts.sh` fails
a source of the shipped path that scans a font folder, and a proof renders with an env that
holds no face. A render notes, per page, each font it drew with a face of the env or with none
(boxes), and the end frame of the page carries it (`substitutedFonts`). A write that must
embed a face the env lacks throws `PdfFontMissing`; one whose face has a licence flag
(`fsType`) that forbids embedding throws `PdfFontNotEmbeddable`.

Builder and office-import text goes through one router (`host/builder_fonts.rs`), run by the
writer before it subsets its fonts: every `ShowText` whose font cannot encode a character splits
into runs, each shown from the first candidate that has a glyph for it (the env's fallbacks,
then the standard sans) and may be embedded, so a table cell, a header, a footnote and a
structure's children are routed alike. Layout measures each character in the face that draws it.
A watermark, a free text and a form field draw from an appearance stream the writer builds the
same way. An editable field names a whole copy of its face in its `DA` and in the form's
resources, which one object serves every field; a read-only field and every appearance use a
subset. A character no candidate covers fails the call or the save with `FontMissing`, and a
script that needs shaping fails with `Unsupported`; a `?` is never written, and the writer's
record of a character it could not encode fails any build the router did not reach.

The twelve faces behind Helvetica, Times and Courier are Liberation 2, stored brotli-compressed
(1.9 MB). A thirteenth face, PdfManipulator Dingbats (23 KB), draws ZapfDingbats: every code of the
font's encoding (ISO 32000-2, Table D.6), in the shapes of Noto Sans Symbols and Symbols 2
(SIL OFL, renamed), each fitted to the font's standard box and advance by the fork's
`tools/dingbats_face.py`. It draws only for the name ZapfDingbats, with the bundled standard
faces and with a caller's own (which hold no symbols), never with none. A `/Differences`
glyph name of the font (`a1` to `a206`, `fonts/zapf_names.rs`) picks the mark, and what the
face lacks no fallback draws. The catalogue
(`host/font_embed/faces.rs`) names each with its family, weight, style,
file, size and SHA-256 and a test proves every row against its file. The face database of the
bundled env is built from the catalogue and reads no face: a face is decoded once for the
process when something first draws with it. A native engine has the stored files compiled in.
The web wasm has none: the worker imports `host_face_size` and `host_face_read`, which fetch
`fonts/<file>` beside the worker with a synchronous request in every mode (neither pauses, so
the Asyncify list does not name them), and the engine refuses a file that is not the catalogue's
by size and hash. A file that is missing or wrong, or does not decode, fails the operation that
needs it with `PdfIoFailed` naming the file, in a render too: "missing" means only that
`PdfConfig.fonts` has no face for a name. A font of the caller's that does not parse fails every
operation of the instance the same way, since the first lane installs the fonts before any other
lane replays them. The files are named `<name>.face` so that no host takes them for an
encoding. `build.json` lists the files, `writeShippedFaces` copies them from the engine source
into `web_assets/fonts/`, and the release ships them as `wasm-<file>` assets.

### Web assets — the manifest and the parts

Static hosts cap each uploaded file (Cloudflare Pages and Workers: 25 MiB), not the size of
a module a browser compiles, so every wasm the package ships is cut into parts: consecutive
pieces of exactly `wasmPartBytes` (16 MiB, `build_constants.dart`), the last one shorter,
named `<module>.<n>.wasm` (the extension makes hosts pick `application/wasm` and compression).
The modules are `pdf_manipulator_engine_bg` and, with `asyncify: true`, `pdf_manipulator_engine_asyncify_bg`. Every module
is cut, even one that would fit in a file, so every mode runs the same join path.

`pdf_manipulator_engine_manifest.json` sits beside `executor_worker.js` and lists each module: its bytes,
the SHA-256 of the whole, and its parts (file, bytes, SHA-256). It is the only way the runtime
learns which modules exist: there is no probe, so a host that answers any path with an HTML
page cannot pass for one that shipped Asyncify. One function, `writeWasmParts`
(`lib/src/hook/wasm_parts.dart`), cuts and merges a module's entry into the manifest; the make
targets, the release and the hook's from-source build all call it. The whole modules exist only
as build intermediates in a temp folder (the Asyncify build joins the normal module's parts
back for its input).

One loader joins the parts: `compileParts` in `executor_worker.js` and its main-thread twin
`_compileParts` in `lib/src/runtime/web/wasm_loader.dart` start every part's fetch at once,
enqueue them in order into one `ReadableStream`, and hand `new Response(stream)` with
`content-type: application/wasm` to `WebAssembly.compileStreaming`. Each part is counted and its
SHA-256 checked against the manifest before the stream goes on; a short or corrupt part errors
the stream and the compile rejects with a message naming the part. The host compiles once per
page and posts the module to its workers. A part at fault fails the boot with the host's error
naming it, and the next boot fetches the parts again; any other failure of the host's compile
sends each worker to compile from the manifest entry the host sends in `init`. The web battery
pins both loaders against the same manifest.

The walls (`test/guards/wasm_size_test.dart`, and the release in `tool/compile.dart`): every
file in `web_assets/` and the release output is under 26,214,400 bytes; each module's parts
concatenated are byte for byte the module the manifest lists; and each module's gzip size,
which is what a visitor downloads, is within `normalWasmGzipBudget` /
`asyncifyWasmGzipBudget` (8.875 and 11.25 MiB) — raising one is a decision, not a fix.

Force a mode with `Pdf(config: PdfConfig(webIoMode: PdfIoMode.jspi))`. A forced mode the
browser cannot run, or Asyncify when the manifest has no entry for it, throws `PdfUnsupported`
when the instance initializes; there is never a silent fallback. All four modes give the Rust
side the same `Read+Seek` trait and `bridge_api.rs` is the same. JSPI, Atomics and OPFS run
the one wasm binary; Asyncify runs its own twin, and a browser fetches only the wasm its mode
runs. Only OPFS pre-copies to disk. Call `await pdf.ensureInitialized()` at startup to read
the mode. If it is `PdfIoMode.opfs`, consider telling the user, shipping the Asyncify wasm, or
serving the COOP/COEP headers.

#### The Asyncify wasm

`wasm-opt --asyncify` turns the engine into a module that can stop in the middle of a call
and continue later. `lib/src/hook/asyncify_list.dart` computes which functions to
instrument; the rest are left as they are, and the pass is run by `bindgen_runner
--asyncify` (the workspace's own binaryen) followed by the same `-O2` as the normal wasm.

- **The list.** The functions that can be on the stack while the module waits in
  `host_read_at` or `host_write_chunk`: those imports' callers, transitively, where a
  `call_indirect` reaches every address-taken function of its signature (the trait objects
  `dyn Read + Seek` and `dyn Write` are such calls). The parser refuses a module whose
  tables can change at run time. The list names each function by its index among the defined
  functions, which is how binaryen names an unnamed function.
- **The wall.** The build recomputes the list from the wasm it is about to instrument, writes it
  and checks the written file against the wasm before binaryen reads it
  (`verifyAsyncifyList`): a list that is stale or misses a function the wasm can have on the
  stack stops the build. `test/hook/asyncify_list_test.dart` pins it.
- **The driver** (`runAsyncify`, `executor_worker.js`). The two imports are plain functions.
  Called while the module runs, an import starts the unwind and returns; the wasm unwinds to
  `execute`, which returns with the stack saved. The worker posts the same `readAt` or `chunk`
  message JSPI posts, awaits the `readAtResult` or `chunkAck`, starts the rewind and calls
  `execute` again with the same arguments; the wasm replays down to the import, which
  returns the answer. The saved stack lives in pages the worker adds to linear memory
  (`kAsyncifyStackBytes`), outside the engine's heap; the pass writes it without a bound, so
  the worker checks the fill after every unwind and fails the job when it overflowed.
- **Size.** The list is most of the module, so the twin is about a third larger than the
  normal wasm; its gzip size is held under `asyncifyWasmGzipBudget`, and like every module it
  ships as parts under the 25 MiB per-file limit (see **Web assets**). The list cannot be
  narrower because of the call graph: a signature such as `(i32,i32)->()` is shared by
  thousands of functions, and the graph cannot tell which of them an indirect call reaches.
- **Cost.** A read or write costs a round trip through the main thread like JSPI's, plus the
  unwind and rewind of the stack in between, and the instrumented functions run slower. On
  a 300 MB text PDF on a 4-core machine, open + extract of 50 pages took 93 s in Asyncify against
  41 s in OPFS (pre-copy included), and a merge of two such files 16–19 s against 9–10 s: the
  source is read in many small pieces, and each costs a round trip. So the automatic order
  puts OPFS before Asyncify.
- **What a held Blob costs in each mode.** A `BlobSource` of 332,754,357 bytes (6741 pages),
  Chrome on the 4-core machine, opened and then rendered at page 1, in milliseconds, first
  run (cold) and second (warm):

  | Mode | Open, cold / warm | Render page 1, cold / warm |
  |---|---|---|
  | JSPI | 107 / 5 | 67 / 42 |
  | Atomics | 128 / 5 | 57 / 41 |
  | Asyncify | 95 / 7 | 78 / 53 |
  | OPFS | 659 / 627 | 65 / 55 |

  The worker reads the Blob in place in the three streaming modes, so opening it costs the
  file's tail and the page's own bytes. OPFS copies the whole file to disk first, which is the
  difference in the open column. The measurement does not move the automatic order above:
  the modes are close for one page, and JSPI and Atomics stay first because they start
  fastest and never copy.

**Web hold registry.** Each web executor keeps a reader map. A kept reader belongs to a group: the
id of the job that created the handle. A later job on that handle that keeps a source (an
append) files its reader in the same group, after the earlier ones. A handle's held readers
(the editor's source at index 0, then each appended source in order) mount first in each
job's reader list, and the job's own sources follow. Readers that are not held are dropped
when the job ends. Held ones survive until the handle's `releaseHold` drops the group. Dart
serves held reads in the same order (`WebLease._serveReadAt`). Native does the same with its
held channels.

### Backpressure

**Sources (input)** are backpressured on every platform. The engine calls `readAt` and
blocks until the Dart side returns bytes, so it never reads faster than the host can serve.

**Sinks (output)** are backpressured per mode:

- **Native:** the condvar buffer blocks the executor thread when it is full. Dart drains it
  before the writer can continue.
- **JSPI:** `host_write_chunk` returns a Promise and JSPI suspends the wasm stack. The executor
  forwards the chunk to Dart, Dart's sink consumes it, Dart acknowledges, the executor resolves
  the Promise and wasm resumes. One chunk is in flight at a time.
- **Asyncify:** the same as JSPI: `host_write_chunk` unwinds the wasm, the worker posts the
  chunk and awaits the acknowledgement, and the rewound import returns. One chunk is in
  flight at a time.
- **Atomics:** `host_write_chunk` posts the chunk, then `Atomics.wait`s on a dedicated write
  SAB. Dart consumes the chunk and acknowledges with `Atomics.store` and `notify`. One chunk
  is in flight at a time.
- **OPFS:** no blocking primitive is available (no SAB, no JSPI), so the worker cannot wait
  for the sink. It writes each sink's output to a spool file of its own in the executor's
  directory, through a sync access handle, so memory stays bounded. The job's `result` carries
  the size of each spool file and is held until the main thread has delivered them: it sends
  `spoolRead` for one span of at most 256 KB, the worker answers with `spoolChunk`, and the
  sink's `write` is awaited before the next span is asked for. One chunk is in flight at a
  time. A sink that throws fails the op with `PdfIoFailed`. The engine has finished when the
  result is held, so a task's cancel during the delivery does not stop it (the cancel outcome
  contract: the result stands) and the save succeeds. Only the end of the lane (dispose) stops
  it: the op ends cancelled. In both failure cases the ops layer aborts the sink once.
  The spool files belong to the job: `opfsDrop` removes them after delivery, failure and
  cancel, and the reclaim rules below cover a worker that dies first.

### Sources are random-access, not forward-only

`DataSource.readAt(offset, count)` is random-access. The engine reads the xref table at the
end of the file, then jumps to arbitrary offsets to load objects. A forward-only pipe (a
one-shot socket, stdin, HTTP without Range headers) cannot be a `DataSource`. Buffer the
content first, or use a random-access backing store. Only the backing store ever holds the
whole file; the engine pulls at most one read buffer per `readAt`.

### OPFS mode: O(N) disk and latency

OPFS is the universal fallback: what users get without COOP/COEP headers on browsers older
than Chrome 137. It pre-copies each source file to OPFS disk before the job runs. That costs
disk space and time before the first output byte in proportion to the size of the source,
and it is subject to the browser's storage quota.

Pre-copies live under `WebExecutorBooter.opfsRootDir`, in one random directory per page load
and one directory per executor inside it. One rule governs cleanup: only a live executor touches
its own files, and anyone else sweeps only the provably dead.

While an executor lives, it deletes its own files. It created them, holds their handles and is
their only consumer, so each deletion is by the same agent and cannot race. One message
ends a job's files (`opfsDrop`), and one releases a hold (`releaseHold`). No retry exists on
the live path, because no race exists there. The one call that can leave a live executor
waiting is described under **Web executors**.

Death is decided by liveness, not by guesswork. Every owner holds a
[Web Lock](https://developer.mozilla.org/docs/Web/API/Web_Locks_API) for its lifetime: the
page holds its session's lock, and each executor holds the lock of its own directory, taken
before its first file can exist. The browser releases a lock when its agent dies, and the
specification says so. This is the web's equivalent of the native executor's
every-job-posts-exactly-once contract, and it is why `FinalizationRegistry`, which is best
effort by specification, is not used. An acquirable lock is the proof of death. Terminating an
executor awaits its lock and then reclaims its directory (`_deleteDeadWorkerDir`, which retries
while the browser reaps the dead executor's handles; a directory it gives up on is listed in
`abandonedWorkerDirs` and left to the next session's sweep). A new session reclaims dead
sessions' directories at boot, under the same lock rule in `legacyOpfsRootDir` too, the root
that 5.x apps used; that root goes once no live session is left in it. A crashed tab cannot
leak disk for good. The only retry loop in the runtime runs against the provably dead, where
the obstacle ends on its own.

---

## The binary wire format

The layout is the same in both directions. The codec carries op arguments only. PDF bytes
travel through the transport's I/O channels, never through the codec.

```
Request:  [op_len: u8] [op: UTF-8] [field_count: u16 LE] [fields...]
Response: [status: u8]  [field_count: u16 LE] [fields...]
            status 0 → [kind: u8] [field_count: u16 LE] [fields...]
                       (error; field `message` always present,
                        pageRange kind also carries `page`, `pageCount`)
            status 1 → fields                           (ok)
            status 2 → (no payload)                     (cancelled)

Field:    [key_len: u8] [key: UTF-8] [type: u8] [value]

Types:    0=null  1=i32  2=i64  3=f64  4=bool  5=string  6=bytes
          7=int_list  8=float_list  9=string_list  10=map_list
```

Error kinds (byte 1 of a status-0 response) and the Dart type each throws:

| Kind | Name | Dart type |
|---|---|---|
| 0 | engine | `PdfEngineFailed` |
| 1 | invalidArgument | `PdfEngineFailed` (the engine refused an argument the caller could not have checked) |
| 2 | io | `PdfIoFailed` |
| 3 | corrupted | `PdfCorrupted` |
| 4 | unsupported | `PdfUnsupported` |
| 5 | passwordRequired | `PdfPasswordRequired` |
| 6 | wrongPassword | `PdfWrongPassword` |
| 7 | crypto | `PdfCryptoFailed` |
| 8 | pageRange | `PdfPageOutOfRange` (fields `page`, `pageCount`) |
| 9 | incrementalRefused | `PdfIncrementalRefused` |

Status 2 throws `PdfCancelled`. `PdfNotFound` never crosses the wire: the ops layer throws it
when a name the caller gave (an attachment, an image) is not in the document. A programmer's
mistake is an `ArgumentError` or a `StateError`, thrown before any I/O and outside `PdfError`.

Op names are the `EngineOp.wire` strings (`"open"`, `"extract"`, `"editorMutate"` and so on).
No numeric mapping needs to stay in sync, because the enum is the protocol.

### The envelope around a request

The codec bytes travel in an envelope that the executor reads first. The envelope carries the
**lease** and brings back the **heap peak**:

- Native: the lease is an argument of `executor_submit`, `executor_job_cancel`,
  `executor_reset` and `executor_hold_release`. The peak is read with `executor_heap_peak`
  after the post.
- Web: every message after the boot handshake has a `lease` field. `result`, `error` and
  `resetDone` carry `peak`, `mem` and `held`. `resetDone` also carries `abandoned`, and
  `opfsWriteAck` carries `retried` when the handle was created twice. An OPFS `result`
  carries `spool`, the size of each sink's spool file. An `error` with `protocol: true` means
  the executor refused the message and it never started; `trap` marks a wasm trap, and `io`
  a failed read of a source.

The message tags and field names are in `lib/src/runtime/web/protocol.dart`.
`executor_worker_sync_test.dart` pins them against `executor_worker.js`.

---

## Source tree

```
lib/
├── pdf_manipulator.dart                    ← barrel export (no dart:io)
├── io.dart                                 ← dart:io barrel: FileSource, FileSink, PdfFile
├── web.dart                                ← web barrel: BlobSource
└── src/
    ├── ops/                                ← LAYER 1: CONSUMER API
    │   ├── pdf.dart                        ← Pdf: lifecycle, the handle, scope and one-call doors
    │   ├── pdf_doc.dart                    ← PdfDocument and its handle
    │   ├── pdf_reads.dart                  ← every read, declared once (PdfDocument and readOnce)
    │   ├── pdf_editor.dart                 ← PdfEditor and its handle
    │   ├── pdf_edits.dart                  ← every edit, declared once (PdfEditor and editOnce)
    │   ├── pdf_builder.dart                ← PdfBuilder: create from scratch
    │   ├── pdf_jobs.dart                   ← the doors that open several handles
    │   └── handle_backstop.dart            ← the backstop for a handle nobody disposed
    │
    ├── bridge/                             ← LAYER 2: BRIDGE (platform-blind)
    │   ├── pdf_bridge.dart                 ← abstract PdfBridge + handle contracts
    │   ├── pdf_transport.dart              ← PdfTransport interface
    │   ├── shared_bridge.dart              ← ONE bridge, both platforms; makes every PdfTask
    │   ├── shared_bridge_doc.dart          ← document handle (part)
    │   ├── shared_bridge_editor.dart       ← editor handle (part)
    │   ├── shared_bridge_builder.dart      ← builder and page handles (part)
    │   ├── create_bridge.dart              ← SharedBridge(Router(pool: ExecutorPool.of(booter)))
    │   └── protocol/
    │       ├── binary_codec.dart           ← binary request/response encoding, WireErrorKind
    │       ├── codec.dart                  ← typed request builders and response decoders
    │       ├── pdf_date.dart               ← PDF date string ⇄ DateTime (UTC)
    │       └── op.dart                     ← EngineOp enum (the wire names)
    │
    ├── runtime/                            ← LAYER 3: RUNTIME
    │   ├── router.dart                     ← Router: pinning, placement, resources, preludes, dispose
    │   ├── pool.dart                       ← ExecutorPool (states, budget, order, keep line) and Lane
    │   ├── lane.dart                       ← the contracts: Lease (the adapter), Executor,
    │   │                                      ExecutorBooter, Job, JobResult
    │   ├── host.dart                       ← booter selector: stub default,
    │   │                                      dart.library.io → native, js_interop → web
    │   ├── host_stub.dart                  ← neutral default target (no platform library,
    │   │                                      so pub.dev keeps web supported)
    │   ├── wire_peek.dart                  ← minimal wire reads (op, handle id)
    │   ├── document_ops.dart               ← which ops write a document file (never empty)
    │   ├── held_rule.dart                  ← which calls an older version's web files would misread
    │   ├── native/
    │   │   ├── lease.dart                  ← NativeExecutor, NativeLease: the verbs over FFI
    │   │   ├── host.dart                   ← NativeExecutorBooter (part of lease.dart)
    │   │   ├── channel_buffers.dart        ← condvar memory layout
    │   │   └── bindings.dart               ← @Native FFI bindings
    │   └── web/
    │       ├── lease.dart                  ← WebLease: job lifecycle, the 4 I/O modes
    │       ├── host.dart                   ← WebExecutorBooter, WebExecutor: boot handshake,
    │       │                                  OPFS session and directory reclaim (part of lease.dart)
    │       └── protocol.dart               ← message tags and codes injected into executor_worker.js
    │
    ├── io/                                 ← MemorySource/MemorySink; FileSource/FileSink/PdfFile;
    │                                          BlobSource (web)
    ├── types/                              ← public and shared types (CancelHook, DataSource,
    │                                          DataSink, PdfTask, PdfError, PdfConfig, ...)
    ├── keep/                               ← trim: capabilities and the detectors (tooling only)
    └── hook/                               ← build and setup support (not consumer API)
        ├── asset_hashes.dart               ← SHA-256 hashes for all release assets
        ├── resolver.dart                   ← ResolveRequest + 5-step waterfall
        ├── receipt.dart                    ← what a build asked for and which step answered
        ├── wasm_parts.dart                 ← the cut: writeWasmParts, the manifest, the walls
        ├── web_set.dart                    ← setup's web files: staged, switched together, recorded
        ├── asyncify_list.dart              ← the wasm call graph, the Asyncify instrumentation
        │                                      list and its wall
        └── (build_constants, engine_compiler, engine_build, keep_plan, pdf_config,
             user_defines, app_root)

web_assets/                                 ← committed in git (except .wasm, which is too large)
├── executor_worker.js                      ← the executor body: reader registry, 4 I/O modes,
│                                              reset, execute (no routing logic)
├── pdf_manipulator_engine.js                            ← wasm-bindgen glue (committed, paired with .wasm)
├── pdf_manipulator_engine_bg.<n>.wasm                   ← the wasm binary in 16 MiB parts (gitignored; built or
│                                              downloaded from releases)
├── pdf_manipulator_engine_asyncify_bg.<n>.wasm          ← its Asyncify twin's parts, for apps with `asyncify: true`
│                                              (gitignored)
└── pdf_manipulator_engine_manifest.json                 ← the modules, parts and hashes (gitignored)

build.json                                  ← single source of truth: crate name, repo,
                                               cargo features, web asset map

hook/
├── build.dart                              ← Flutter hook entry (native) + resolveWeb() (web)
└── link.dart                               ← forwards assets; drives the RecordUse trim

bin/
└── setup.dart                              ← CLI: setup [--force|--check] <target> (web|android|ios|macos|linux|windows)

tool/                                       ← .sh = orchestration wrappers; .dart = programs
│                                              (anything that parses structured data or uses a library)
├── build_lib.sh                            ← shared build helpers (sourced by 2+ scripts)
├── versions.env                            ← single source of truth for pinned versions
├── analyze.sh                              ← format + Dart + Rust static analysis
├── check_cancel_polls.sh                   ← the loop poll lint (in make test-guards)
├── check_whole_buffers.sh                  ← the whole-buffer lint (in make test-guards)
├── check_test_teardown.sh                  ← the test teardown wall (in make test-guards)
├── test_teardown.dart                      ← its logic, and the codemod that fixes a failure (`fix`)
├── nextest.toml                            ← the Rust suites' leak rule, and on CI the per-test limit
├── compile.dart                            ← Rust → native / wasm / per-target / both
├── asyncify_list.dart                      ← the Asyncify list of a built wasm, with its counts
├── release_assets.tsv                      ← what a release ships and the ask each file answers
├── accept.dart, accept/                    ← a user's build of each target from the pub archive, no Rust
├── check_receipts.dart, release_table.dart ← the builds' receipts held to the release table
├── generate_fixtures.dart                  ← test fixture generator (make fixtures; stamp-protected)
├── memprobe/                               ← the memory wall (make test-memory)
├── fuelprobe/                              ← the cancel fuel wall (make test-fuel)
└── ci/                                     ← invoked directly by workflows, not by make

vendor/
├── pdf_oxide/                              ← forked yfedoseev/pdf_oxide (submodule)
├── office_oxide/                           ← forked yfedoseev/office_oxide (submodule)
├── tiny_skia/                              ← forked linebender/tiny-skia (submodule; the page rasteriser)
└── ttf_parser/                             ← forked harfbuzz/ttf-parser (submodule; the font program parser)

vendor/pdf_oxide/src/
├── host/                                   ← LAYER 4: OUR CODE
│   ├── mod.rs
│   ├── bridge_api.rs                       ← the door: parse the request, dispatch through the registry
│   ├── ops/                                ← one op unit per bridge op, each with its handler body
│   │   ├── mod.rs                          ← OpCtx, OpEntry, the op_unit! macro
│   │   ├── registry.rs                     ← the table of units; the one swappable backend
│   │   ├── support.rs                      ← helpers shared by several units
│   │   └── builder.rs, convert.rs, doc.rs, editor.rs, fonts.rs, pdfa.rs, render.rs, signatures.rs
│   ├── binary_codec.rs                     ← wire format parser and encoder
│   ├── dispatch.rs                         ← every op as a typed function
│   ├── engine_state.rs                     ← EngineState: the state of one executor (no locks)
│   ├── caches.rs                           ← EngineCaches: fonts, CMaps, font environment and substituted-font report per executor
│   ├── heap.rs                             ← the counting allocator, heap, KEEP_BYTES
│   ├── font_budget.rs                      ← byte budgets of the font caches
│   ├── constants.rs                        ← buffer sizes, host I/O codes
│   ├── incremental.rs                      ← append-only save: source bytes, then one update section
│   ├── page_prune.rs                       ← what a full rewrite drops with dropped pages
│   ├── redact_scrub.rs, redact_fonts.rs    ← what a redaction scrubs beside the content, and where a font puts its glyphs
│   ├── state_fonts.rs                      ← the font an ExtGState sets, for extraction and redaction
│   ├── text_elsewhere.rs                   ← which places outside the pages hold text, for the redaction report
│   ├── positioned_write.rs                 ← CountingWriter, DigestWriter
│   ├── sanitize_objects.rs                 ← what sanitize strips from every object but the catalog
│   ├── sanitize_xfa.rs, image_metadata.rs  ← what an XFA layer runs and its metadata, and the metadata inside a JPEG or JPEG 2000 file
│   ├── stream_cut.rs                       ← a stream read round the parts a sanitize takes out
│   ├── sign.rs                             ← signing by one appended update section
│   ├── chunked.rs, render_stream.rs, extract_stream.rs  ← the chunked wire of render and extractImages
│   ├── images/                             ← image reducer behind reduceImages and compress
│   │   └── inventory, classify, policy, execute, encode, resample, report, stream, dct, redact_copy
│   ├── content/                            ← content-stream reading as operators
│   ├── font_subset/                        ← font subsets (TrueType, CFF)
│   ├── font_embed/                         ← the bundled faces, and the retrofit of a non-embedded simple font
│   ├── font_optimizer.rs                   ← Standard 14 unembedding
│   ├── probe.rs                            ← the out-of-crate door that tool/memprobe runs requests through
│   ├── cpu_clock.rs                        ← the thread CPU clock every timing proof and guard reads
│   ├── engine_proofs/                      ← tests that open documents; shared_state.txt
│   ├── native/                             ← executors and condvar I/O
│   │   ├── executor.rs                     ← the executor body: thread loop, jobs, leases, reset
│   │   ├── executor_table.rs               ← registry, thread budget, FFI surface
│   │   ├── cancel.rs                       ← CancelFlags (executor flag + job flag)
│   │   ├── callback_reader.rs, callback_writer.rs
│   │   └── shared_buffer.rs
│   └── wasm/                               ← JS callback reader/writer
│       ├── js_reader.rs                    ← Read+Seek via host_read_at
│       └── js_writer.rs                    ← Write via host_write_chunk
│
├── cancel.rs                               ← CancelCheck, Stride, cancel::enter and poll (fork-only)
├── compliance/fonts/                       ← 12 Liberation faces and the Dingbats face, brotli-compressed (SIL OFL)
├── ffi.rs                                  ← UPSTREAM (never called; patched only where the engine's types force it)
├── wasm.rs                                 ← UPSTREAM (never called; patched only where the engine's types force it)
└── (engine: document.rs, editor/, renderer/, search/, signatures/, ...)
```

---

## CI/CD architecture

### Vocabulary

| Term | Meaning | Example |
|---|---|---|
| **target** | What you build for | android, ios, macos, linux, windows, web |
| **runner** | CI machine that runs the job (each workflow sets its own) | e.g. `ubuntu-24.04` |
| **host** | Machine doing the building (CI or dev) | `Platform.isMacOS`, `uname` |
| **capability** | One installable concern | fvm, rust, java, chrome, headless-display |
| **build** | Compile for dev iteration | `make build-native` |
| **compile** | Produce release binaries for upload | `make compile-macos` |
| **verify** | Prove release build works (output thrown away) | `make verify-android` |
| **test** | Run test suites | `make test-unit` |
| **release** | Publish a version (tag, upload, pub.dev) | `release.sh --discover` |

"Platform" is not used internally. "Cross-platform" is kept in
user-facing text (README, pubspec).

*host* and *runner* are CI words. In the runtime, *host layer* means
`vendor/pdf_oxide/src/host/` (see **Glossary**).

### Principles

1. **Makefile is the interface.** CI runs `make <target>`. All build
   logic lives in Makefile and scripts. CI YAML has zero build logic.

2. **One compile driver, shared by consumer and CI.** `tool/compile.dart`
   loops the release target matrix; the consumer build hook
   (`hook/build.dart`) compiles the single target Flutter asks for. Both
   call the SAME core — `compileEngineForTarget` / `compileWasmEngine` in
   `lib/src/hook/engine_compiler.dart` — so the two can't drift. Deps are
   auto-handled there: Rust targets install via `ensureRustTarget`
   (rustc-probe first, rustup fallback); the Linux linker (zig)
   and the Android NDK auto-install / resolve on CI, error with
   instructions on dev. wasm-bindgen + wasm-opt need no install at all —
   they run as library calls inside the `bindgen_runner` crate,
   version-locked by the engine's own Cargo.lock. The required Rust
   version is `RUST_VERSION` in `tool/versions.env` — the one pin CI
   installs AND the build hook's `ensureCargoVersion` gate enforces, so a
   too-old cargo fails with a clear message instead of cargo's cryptic
   edition error (issue #183).

3. **jq is the JSON tool for the remaining bash scripts.** Analysis /
   gate scripts that need a `build.json` value read it through
   `build_lib.sh`'s jq-backed accessor (`json_get`), never hand-rolled
   `sed`/`grep`; `ensure_jq` guarantees jq is present. Compilation is the
   exception that moved to Dart: `tool/compile.dart` (and the build hook)
   read `build.json` via `BuildConstants`, and the Makefile invokes the
   Dart driver for every compile target. So the one former parallel-bash
   cargo wrapper is now the same code as the consumer path.

4. **A job runs a row.** The capability model and the row action are
   whuppi/ci's: [docs/ARCHITECTURE.md](https://github.com/whuppi/ci/blob/v16.1.0/docs/ARCHITECTURE.md), "row,
   the orchestration contract". This repository has no capability or
   orchestrator of its own.

5. **Runners come from one place.** In `checks.yml` the plan job says which
   machine each runner label means; it is called with `own: 'false'`, so
   every label is the GitHub-hosted runner it names. `release.yml` resolves
   the runner of its own jobs in its `inputs` job, which a manual run can
   override.

6. **The support file is the manifest.** `tool/support.yaml` states each
   check, the systems it runs on and what each row needs. `make support-write`
   writes the rows of `checks.yml` from it, and `make support` fails when a
   generated block was edited by hand. The steps every row runs are in
   `.github/row-steps.yml`. A new combination is a line under `rows`; a new
   capability is added in whuppi/ci.

7. **Every job is named.** A job's YAML key is the code handle. Its `name:`
   is the label the GitHub UI shows, in the form `<kind>: <what>`, which
   whuppi/ci's workflow lint holds.

### Caching — what is cached, why, and the cold guard

The engine's final artifact is a cdylib built with fat LTO. No compiler
wrapper cache (sccache, ccache) can cache a crate that invokes the system
linker, so a wrapper at a 100 % hit rate still rebuilt the expensive step
every job. The only thing that reuses it is cargo's fingerprint inside
`target/`, so `target/` is what CI caches. How the caches are keyed, restored
and saved is the shared rust capability's:
[actions/capabilities/rust](https://github.com/whuppi/ci/blob/v16.1.0/actions/capabilities/rust/action.yml).
What this package sets:

| Piece | How |
|---|---|
| One target dir | Every build path in a job (the consumer hook in `dart test` or `flutter build`, `tool/compile.dart`, `cargo test`) lands in `vendor/pdf_oxide/target`. The hook learns this from `~/.pdf_manipulator/cargo-target-dir`, a file, because `hooks_runner` strips env vars to an allowlist (`HOME` survives). Consumers never have the file; their hook keeps building inside `.dart_tool`. |
| Build families | A row names what it builds in `rust-cache-key` (`native`, `wasm`, `android`, `ios`, `check`, `test`, ...), so rows that build the same thing share an archive. A row with `rust-ghcr-target` also keeps its whole `target` tree on ghcr.io, under `rust-engine-key`. |
| Path-crate freshness | cargo trusts a restored unit of a path crate by source mtimes, so the capability pins the vendored sources to a past instant and, after a restore from another revision, drops what the path packages built. `test/guards/fallback_cache_test.dart` runs that case and fails when a stale binary comes out. |
| The wasm | The web rows cache the built wasm (`artifact-cache`), keyed on every file a module is built from and on `tool/versions.env` (`test/guards/web_module_key_test.dart` holds that). `make` takes restored modules as built only in CI, on an exact key hit, with every part whole. The Sizes rows restore none, so what they measure is always built in the job. |
| Who saves | In `checks.yml` only a push to `dev` saves, with one exception: a pull request's `verify: Web` rows save the web modules. In CI, `make verify-web` drops any restored module, lets `setup` compile, and takes its modules back to `web_assets/` once the row's checks passed. A pull request reads the archives of its base and its own; a scheduled or manual run saves none. `sizes.yml` saves on its weekly run. A fork's pull request has a read-only token and saves nothing. |
| The cold guard | `release.yml` compiles with the cargo cache off, always: a release binary comes from the tagged source, not from a cache. The scheduled runs of `checks.yml` build with the cargo cache and the wasm cache off: the routine proof that a fresh clone builds every target from vendor source, which the pub.dev archive promises. |
| Retention | `cache-cleanup.yml` deletes a pull request's Actions caches when it closes; `registry-cache-prune.yml` deletes ghcr.io archives after 14 days. |
| Rust test speed | `make test-rust` runs the engines' suites through cargo-nextest, every test its own process across all cores (`cargo test` ran pdf_oxide's ~330 test binaries one after another: 9,078 tests, 5 min → 1.8 min), plus `cargo test --doc` for the doctests nextest skips. Same tests, same pass/fail; nextest is required, never a fallback, so "the suite passed" means one thing on every machine. It is a pinned, sha256-verified download (`NEXTEST_VERSION` in `tool/versions.env`, kept current by `tool/ci/upgrade.sh`). The tests build at opt-level 1 with debug assertions and overflow checks on: the memory and cancel proofs push 64 MiB fixtures through the engine, and unoptimized they measured the compiler. `tool/nextest.toml` fails a test that leaks a child process and, on CI, kills one at 15 minutes by name, the limit `--timeout=30x` gives the Dart suites. Every timing proof reads the thread's CPU clock (`host/cpu_clock.rs`), never the wall clock, so a busy runner cannot fail it (`tool/check_fork_tests.sh` refuses the wall clock in an engine proof). |

The bar this protects: a green row must mean the row did its own work.
A cache hit skips a rebuild of identical inputs; it never substitutes
another row's artifact or a lighter profile.

### Workflows

| Workflow | Runs on | Kind |
|---|---|---|
| `checks.yml` | pull request to `prod` or `dev`, push to `dev`, weekly, monthly, by hand | Local: every row, the static jobs and its gate, `gate: Checks` |
| `pull-request.yml` | pull request to `prod` or `dev`, an edit of it too | Thin caller of whuppi/ci's `pull-request.yml`, with its gate, `gate: Pull request` |
| `release.yml` | changelog push or by hand | Local: compile matrix and `release-tool` |
| `sizes.yml` | pull request to `dev` that touches what sizes depend on, weekly, by hand | Local |
| `bench.yml` | pull request to `dev` that touches `tool/bench`, weekly, by hand | Local |
| `debug-ssh.yml` | by hand | Local: the shared `debug-ssh` action |
| `triage.yml`, `retry.yml` | issues and pull requests; a finished `Checks` run | Thin caller of a whuppi/ci reusable (privileged) |
| `auto-close.yml`, `labels.yml`, `upgrade-check.yml`, `cache-cleanup.yml`, `registry-cache-prune.yml`, `unattended-failures.yml`, `absorbed-failures.yml` | their own schedule or event | Thin caller of a whuppi/ci reusable |

`checks.yml` also calls whuppi/ci's `pr-checks.yml` (changelog versions,
workflow and shell lint, which is where `make lint-shell`'s script runs in CI)
and checks that the pinned downloads are still there. `pull-request.yml` reads
the pull request itself: its title, its commits' authors, the promotion chain
and the base branch's required checks. A caller grants every permission a job
of the called workflow asks for, or GitHub refuses the run.

### Workflow security

`triage` and `retry` are privileged (fork-triggerable write). The hardening
lives once in the shared reusables; see [whuppi/ci
docs/ARCHITECTURE.md](https://github.com/whuppi/ci/blob/v16.1.0/docs/ARCHITECTURE.md), "The repo guard".

### The rows of checks.yml

`tool/support.yaml` is the list: each check, the runners it runs on and what
it needs. A row on a later runner than the first row of its check is in the
`portability` class and is named so; every pull request runs both classes.
A portability row proves that any developer machine can build with this
package. Every row builds what it tests itself: CI gets faster by caching
what a row builds, never by removing the row or handing it another row's
output.

A branch requires two checks, named for it: `gate: Checks into <branch>` and
`gate: Pull request into <branch>`. The first needs every other job of
`checks.yml` and judges each against the plan, so a row that the plan lists and
that did not run fails it. `test/guards/ci_reach_test.dart` fails when a
check target of the Makefile, or a gate of `make check`, runs nowhere.

### Build inputs — `build.json` vs `versions.env`

Two files hold the project's pinned inputs, split by *what the value is*, not by
who reads it:

- **`build.json`** — facts about the **subject** being built: the vendored
  `pdf_oxide` crate (`crate`, `repo`, its `baseTag`), the cargo `features` per
  target, the wasm outputs. Hand-set; changes only when the vendored submodule
  moves. Read by `hook/build.dart` + `tool/compile.dart` (`jsonDecode` /
  `BuildConstants`) and by `release.sh` / `analyze.sh` via the `json_get`
  helper in `tool/build_lib.sh`.
- **`tool/versions.env`** — the single source of truth for every version this
  package pins: `RUST_VERSION` (the engine's Rust toolchain — CI installs it,
  the build hook's gate enforces it) and `PANA_VERSION` (the platform gate).
  Shell `KEY="value"`, sourced by the scripts + parsed by the Dart hook. Most
  entries are auto-bumped by `tool/ci/upgrade.sh` (`PANA_VERSION`); `RUST_VERSION`
  is hand-bumped only — it is the engine's MSRV and rises when the vendored
  crates actually need a newer toolchain, never automatically. The shared tool
  pins (`fvm`, Chrome, the gate binaries) live in whuppi/ci's own `versions.env`,
  not here.

The rule: a fact about *what* is built (the crate, its base version, its
features) belongs in `build.json`; a pinned version of an *external tool* that
does the building belongs in `versions.env`. So `baseTag` — the upstream
`pdf_oxide` version — sits beside `crate`/`repo` in `build.json`, not among the
tool pins.

### Dependency ownership

| Dep | Owner | CI behavior | Dev behavior |
|---|---|---|---|
| Rust targets | `tool/compile.dart`, `hook/build.dart` | Auto-install (safe) | Auto-install (safe) |
| wasm-bindgen + wasm-opt | `bindgen_runner` (vendor workspace crate) | Built by cargo, Cargo.lock-pinned | Same |
| zig + cargo-zigbuild (Linux x64 and arm64 libraries against glibc 2.28; the Dart SDK itself needs 2.34 on arm64, measured on Dart 3.14.0) | `tool/zig/install.sh`, run by `tool/compile.dart` | Auto-install | Error with instructions |
| GTK + ninja | Makefile | Auto-install | Error with instructions |
| build.json reads | `tool/compile.dart` (Dart), `release.sh` (jq) | build.json | Same |


---

## Test architecture

### The test invariants

1. **Foreign diet.** Read/edit/sugar ops are tested against PDFs from
   INDEPENDENT producers (dart-pdf via the fixture generator, the
   handwritten micro fixtures, the committed qpdf-encrypted fixture) —
   never against this package's own builder output. Self-feeding lets
   mirrored reader/writer bugs cancel into green tests.
2. **Creation is a subject, not infrastructure.** The builder battery
   builds inline; the builder never manufactures fixtures.
3. **Declared truths.** Every generated fixture carries typed
   ground-truth constants; tests assert against declared intent,
   never re-derived engine output.
4. **Existence is never proof.** `make fixtures` stamps generated/
   with a hash of its inputs; mismatch regenerates everything.
5. **No `dart:io` in tests** (mechanically guarded by `make
   test-guards`). Fixtures are imported Dart source — VM and browser
   consume identical bytes. Exceptions: the hybrid asset server, the
   native process-death tests, the native `FileSource`/`FileSink` tests
   (those classes wrap `dart:io`, so their tests must too — VM-only),
   and the VM-only source-parity guards (wire sync, worker protocol sync,
   adapter-decides-nothing, keep line) — they read repo SOURCE to assert
   sync, not fixtures.
6. **Semantic assertions.** Content claims go through extract/search/
   render — never byte-grepping (guarded; survivors: `%PDF-`/ZIP
   magic, encrypted-leak negatives, and the builder battery, whose
   byte emission IS its subject).
7. **One charter per battery.** Each battery's header names exactly
   what it alone proves; no two tests prove the same claim.
8. **Per-test timeouts + O(1) I/O guards always on.** `TestSource`
   throws on `readAt > 1 MiB`; `TestSink` on `write > 256KB`. Exceeds
   a budget → fix the algorithm, never the timeout.
9. **Tests must be able to fail.** Every assertion answers: "if the
   feature silently did nothing, does this go red?" If not, it is
   not a test.

A stress test counts; it never times. The test timeout is a hang guard
only. `stressTest` in `harness/stress.dart` runs the operation once
uncounted (it pays the first-call costs), then twice counted, and each
counted run must cross the transport exactly as the test states: how many
reads `TestSource` answered, how many bytes, how many writes `TestSink`
took and how many bytes. The engine reads its source in a pattern that is a
function of the input alone, so these numbers have no noise: a change in
them is a change in how the op reads or writes. The test states one set for
a browser (the same in every I/O mode) and one for the VM, where the engine
reads through a smaller cache. Each run must also boot exactly the
executors the test declares, with no failed reset and no slow transition.

A clock cannot do this job: runners behind one label are different CPUs, a
ratio against a calibration moved up to 2.5x between honest runs, and a
budget wide enough never to fail on noise cannot see a slowdown under an
order of magnitude. The engine's own work is counted by the fuel totals of
`make test-fuel` (see **Cancellation**) and its memory by `make test-memory`.
The harness proves itself on every row: an op that reads its source once
passes the counts of once, the same op twice fails them.

### Structure

```
test/
├── fixtures/                       DATA — three independent producers
│   ├── catalog.dart                spec + truths of every generated fixture
│   ├── generated/                  GITIGNORED — emitted by `make fixtures`
│   │   ├── .stamp                  input hash (existence is never proof)
│   │   ├── f_*.dart                base64 bytes + truth constants
│   │   └── f_photo_png.dart        the photo-like raster (seeded noise),
│   │                               built by the generator, fed into the
│   │                               image PDF fixtures
│   ├── third_party/
│   │   └── tp_encrypted.dart       committed qpdf AES-256 fixture
│   └── handwritten.dart            hand-authored micro fixtures + certs
│
├── harness/                        MACHINERY — not data
│   ├── asset_server.dart           HTTP server for web test assets
│   ├── stress.dart                 stressTest() — hang guard + exact transport counts
│   ├── slow_source.dart            Parks the engine on a read (cancel tests)
│   ├── fake_executors.dart         Fake executors, leases and booter (pool and router tests)
│   ├── test_source_sink.dart       TestSource + TestSink (O(1) guards, transport counts)
│   ├── timeouts.dart               t() — per-test timeout helper
│   └── streaming_guard_test.dart   Tests the guards themselves
│
├── ops/
│   ├── core/                       shared batteries (*_battery.dart —
│   │                               register-only, no main; runners call them)
│   ├── stress/                     stress batteries (1000-page)
│   ├── platform/                   guarantees only ONE platform can break
│   │   ├── native/                 finalizer, lease protocol and stale-answer
│   │   │                           batteries, dispose-exit payload
│   │   └── web/                    lease protocol, cancel channel, config
│   │                               inheritance, clean boot failure, dead-session
│   │                               reclamation, zero OPFS residue
│   └── runners/                    5 target runners (the ONLY entry points)
│       ├── native_runner_test.dart
│       ├── web_opfs_runner_test.dart
│       ├── web_jspi_runner_test.dart
│       ├── web_atomics_runner_test.dart
│       ├── web_asyncify_runner_test.dart
│       ├── web_auto_mode_test.dart         ← the mode auto-detection picks, with and without COOP/COEP
│       ├── web_content_policy_test.dart    ← cancel on a page whose content policy blocks blob:
│       └── web_io_measure_test.dart        ← timing of the sources and modes (skipped unless sized)
│
├── bridge/                         Unit tests (no engine)
│   ├── bridge_contract_test.dart
│   ├── shared_bridge_test.dart
│   └── protocol/
│       ├── binary_codec_test.dart
│       ├── codec_test.dart
│       └── wire_sync_test.dart     ← parity guard (see below)
│
├── runtime/                        Runtime unit tests (no engine)
│   ├── router_test.dart            ← router vs fake executors: placement,
│   │                                  pinning, dispose, cancel binding (incl.
│   │                                  the cancel-before-submit AND
│   │                                  dispose-before-submit races)
│   ├── pool_test.dart              ← pool and lane vs fake executors: lease
│   │                                  exclusivity, stale lease, drain then
│   │                                  reset, dead never reused, smallest heap
│   │                                  first, prewarm once, waiters in order,
│   │                                  budget frees at terminate
│   ├── keep_bytes_test.dart        ← kKeepBytes equals KEEP_BYTES in heap.rs
│   ├── wire_peek_test.dart         ← peeks + response builders
│   ├── adapter_decides_nothing_test.dart ← the four adapter files
│   ├── native/channel_buffers_test.dart  ← Dart↔Rust layout parity
│   └── web/executor_worker_sync_test.dart ← Dart↔worker protocol parity
│
├── io/                            MemorySource/MemorySink (pure, any
│                                   platform) + FileSource/FileSink
│                                   (native dart:io — VM-only tests)
│
├── hook/, keep/                    build-hook and trim unit tests
│
└── types/                          errors, page_info, pdf_rect +
                                    pdf_task (zone rules) + cancel_hook
```

### The parity guards

These guards stop a cross-boundary contract from drifting silently. The first
three and the fifth parse the OTHER side's source from disk, with no hardcoded
allowlists, so neither language can drift. The fourth keeps the
platform adapters honest. The last two prove the pool and the engine's shared
state.

- **`bridge/protocol/wire_sync_test.dart`** — every `EngineOp` has a Rust match
  arm; every Rust case maps back; sub-dispatches stay disjoint and never leak
  into top-level.
- **`runtime/web/executor_worker_sync_test.dart`** — `executor_worker.js` handles
  every Dart→worker tag, posts only known worker→Dart tags, uses only injected
  protocol codes, calls the wasm surface, and contains no routing logic.
- **`runtime/native/channel_buffers_test.dart`** — Dart's channel layout
  constants match Rust's `shared_buffer.rs` byte for byte.
- **`runtime/adapter_decides_nothing_test.dart`** — the four lease adapter files
  make no routing decisions (no op literals, no peeks, no pins).
- **`runtime/keep_bytes_test.dart`** — `kKeepBytes` equals `KEEP_BYTES` in
  `heap.rs`, the one home of the keep line.
- **`runtime/pool_test.dart`** and **`runtime/router_test.dart`** — the pool, the
  lane and the router against fake executors (`harness/fake_executors.dart`).
- **`engine_proofs/shared_state.rs`** — every static and thread-local of the
  engine is listed in `shared_state.txt` with its class, and the `executor` class
  holds only the pointer to the installed caches and the allocator's counters.
- **`tool/audit/sections/pdfa.dart`** (`make test-audit ONLY=pdfa`) — veraPDF, pinned in `tool/versions.env`, judges the conversion of every gate fixture at a1, a2 and a3: a row either is conformant (marked, and veraPDF passes it) or is refused (the conversion throws and nothing is converted), and `validatePdfA` never passes a file veraPDF fails; `test/ops/platform/native/native_pdfa_contract_battery.dart` holds every `pdfa*` fixture to the same contract at every level.
- **`tool/audit/sections/forms.dart`** (`make test-audit ONLY=forms`) — qpdf's `acroform` JSON and pdftotext judge reading, filling, flattening, exporting (FDF and XFDF) and removing form fields: names, kinds, values, widgets and the regenerated appearance text.
- **`tool/audit/sections/text.dart`** (`make test-audit ONLY=text`) — pdftotext judges `text` and `search`: the same words in the same order, and for three words per fixture the same hit count on the same pages.
- **`tool/audit/sections/images.dart`** (`make test-audit ONLY=images`) — pdfimages and qpdf judge `extractImages` (count, size, bits and decoded pixels against `pdfimages -png`), `reduceImages` (qpdf check, image count, stream sizes) and `pageImages` (count per page against every image `pdfimages -list` shows, through forms too).
- **`tool/audit/sections/build.dart`** (`make test-audit ONLY=build`) — each builder feature writes one document that qpdf, pdfinfo, pdftotext, pdffonts, pdfimages and qpdf's acroform view judge: page count and sizes, every string in order, every font embedded with a ToUnicode map, every form widget under its name.
- **`tool/audit/sections/decorate.dart`** (`make test-audit ONLY=decorate`) — stamps, watermark, image stamp, attachments, metadata, crop boxes and rotation, judged per page by pdftotext, pdfimages, pdfdetach and pdfinfo.
- **`tool/audit/sections/pdfua.dart`** (`make test-audit ONLY=pdfua`) — veraPDF's PDF/UA-1 profile judges every gate fixture, and `validatePdfUa` never passes a file veraPDF fails.
- **`tool/audit/sections/pdfa_corpus.dart`** (`make test-audit ONLY=pdfa-corpus`) — `validatePdfA` judges each file of the veraPDF test corpus (PDF_A-1b, PDF_A-2b and PDF_A-3b, the commit pinned in `tool/versions.env`, fetched by `tool/audit/fetch_corpus.sh`), and its verdict must equal the label in the file's name; a mismatch it still has is a `hollow` row of `tool/audit/tables/pdfa_corpus.tsv`.

Adding a Dart op without a Rust handler → test fails. Adding a decision to a
lease adapter → test fails. Adding state that outlives an executor without a
class → test fails.

---

## Upstream patches

### pdf_oxide — patched upstream files

Every modification carries a `── pdf_manipulator patch ──` boundary
pair. The marker grep in `UPDATING.md` is the authoritative inventory;
this table summarizes what each patched file carries and why.

| File | What the patches carry |
|---|---|
| `Cargo.toml` | `native-bridge` deps + `office_oxide`, `tiny-skia` and `ttf-parser` as path dependencies |
| `lib.rs` | The shared widget-appearance regeneration helpers, the `pdfa` gate, the two `public-api` gates, `pub mod host;` |
| `document.rs` | External reader variant + `from_external_reader()` (reads the source through a 64KB window; parsed objects live in a cache bounded at 8 MiB), info/encryption/permissions accessors, `collect_refs_of()` (zero-clone GC), streaming `to_docx/pptx/xlsx_writer_flow()`, scan-all `/Subtype` Form detection, raw source access for the incremental save (`source_len`, `read_source_at`, `header_offset`, `xref_repaired`, `object_generation`), the loader that reads an object through a growing window (a stream is its dictionary and an extent, `/Length` verified against `endstream` or repaired by a windowed scan, no size limit), `stream_head()` over `load_object()`, `reopen()` and `source_bytes_whole()` in place of the `source_bytes` field |
| `object.rs` + `objstm.rs` | `StreamBody::{Inline, Extent}`: an `Extent` is a window onto its document's bytes (`Source`) that decrypts itself when read (`raw_reader`, `read_whole_raw`, `decrypted_len`); `decode_stream_data()` is the one named whole read of decoded bytes; `parse_object_stream` and `decode_object_stream` take no decryption closure |
| `encryption/stream.rs` + `encryption/handler.rs` + `encryption/write_handler.rs` + `encryption/rc4.rs` + `crypto/` | `Decrypt` and `Encrypt` adapters (AES-CBC holding back the last block, RC4 as a keystream through the provider's new `rc4_stream`, which a FIPS provider refuses as it refuses `rc4`), `cipher_for` / `stream_cipher` (an object's key, no data) |
| `writer/object_serializer.rs` | `write_indirect`, `write_indirect_encrypted` and `write_stream_open`: an extent body is written in 64 KiB pieces, `/Length` counted from the decrypted length |
| `source.rs` | Fork-only: `Source` (the reader and the encryption handler behind one lock each), `SourceRead`, `SourceCursor`, `Window`, `Counter` |

| `editor/document_editor.rs` | State accessors, `merge_from_reader()` + shared merge core, zero-clone GC BFS that follows the save's page-prune plan (`host/page_prune.rs`: dropped pages, inner `/Pages` nodes and the dropped pages' own annotations are never written, kept pages are re-parented to the root with their inherited attributes, and destinations, outline items, links, `/OpenAction` and form fields that pointed at a dropped page are removed), `write_full_to_writer(PositionedWrite)` (function-wide streaming offsets), per-save page-ref cache, scoped destructive erase (`erase_regions_destructive`), appearance generation for AP-less annotation types, §12.5.5 appearance placement, `add_page_annotation()`, `all_media_boxes()`, image modifications applied in page space (`rewrite_content_stream_with_image_mods` composes with the enclosing CTM, matching `get_page_images`), `staged_or_source_object()` so the resource walk writes a staged XObject/ExtGState instead of the source copy (the sweep skips ids already written), form field properties reach the saved file (`flush_form_fields_to_modified_objects` writes every dirty wrapper's `/TU`, `/Rect`, `/MaxLen`, `/Q`, `/Ff`, `/MK`, `/BS`, `/DA`, not only `/V`) and `remove_deleted_form_fields_from_acroform` drops removed fields from `/Fields` and `/Annots`, `incremental_refusal()` / `incremental_value_only()` / `incremental_objects()` (what an append can carry, and the objects it appends), and the full-rewrite sweep never copies a source object stream or xref stream, and a full save of a source with no usable `/ID` writes one from the digest of the bytes it wrote |
| `redaction/sanitize.rs` + `editor/document_editor.rs` | `collect_ref_ids` is crate-visible, and `sanitize_document_cancellable` runs `host/sanitize_objects.rs`'s `sanitize_object` over every object: sanitize strips scripts, other actions, attachments, media annotations and metadata from every object, not only the catalog. The editor keeps what was asked (`sanitized`), so a document merged in later is read clean through its `staged` overlay |
| `content/graphics_state.rs` + `extractors/text.rs` + `redaction/text_engine.rs` | The text operators and the glyph advance are methods of `GraphicsState`, read by the extractor and the redactor alike, so `q`/`Q`, `gs` and a Type 3 `/FontMatrix` mean the same to both. A rule of text placement goes there, never into one of the two |
| `fonts/ink.rs` + `fonts/std14_widths.rs` | How far a glyph inks above and below its baseline, from the outlines of its font program, or from Adobe's AFM files for a standard font: the box a redaction tests, and the `ink` of a span. The advances of the standard fonts above ASCII |
| `extractors/images.rs` | `PdfImageHandle::object_ref()` and `ctm()` — the identity and composed placement the host image reducer groups and measures by; `extract_image_from_xobject` returns a JPEG's file (`jpeg_file`) while `extract_image_from_xobject_at` decodes it from its stream (`decode_dct_stream`, the Adobe CMYK inversion read from the marker segments); the fax arm reads the line decoder; a palette, a CIDToGIDMap and raw samples are read to their declared length; an illegal bit depth declines its image |
| `api/pdf_builder.rs` | `to_bytes` saves to memory, with no temporary file |
| `xfa/parser.rs` | Packets are read as XML events from a reader |
| `tests/` (nine timing guards) | Each guard reads the thread's CPU clock (`host::cpu_clock`) instead of the wall clock |
| `encryption/mod.rs` + `encryption/algorithms.rs` | Raw file key exposed to the writer (`file_key`, `build_with_key`) so streams encrypt with the key the dict advertises; PDF 2.0 Algorithm 10 (`/Perms` for R6) |
| `compliance/converter.rs` | Expose `convert_with_editor`, which stages its fixes like every edit (no whole-file commit, no final validation; `convert()` keeps both for the library), the XMP packet patched as XML events, the standard text fonts are embedded by `host/font_embed`, other names still read the system font database, and the identification and the output intent are staged only when no fix failed; a standard font is embedded only when every code the content draws with it has a character (`host/font_embed/usage.rs`) |
| `compliance/validators.rs` + `compliance/types.rs` + `compliance/pdf_a.rs` | A rule for the trailer `/ID`, and a rule that an embedded font program is of the kind its font's type takes, a rule that every annotation but a Popup, a Link, a Projection or one of zero size has an appearance, and level 1 answered as not checked |
| `writer/pdf_writer.rs` | `finish_to_writer(PositionedWrite)` — streaming save |
| `writer/document_builder.rs` | `build_to_writer(PositionedWrite)` + `assemble_writer()`; per-page state on the page record, a `PageBuilder` that applies page ops at once through `&mut self` (`FluentPageBuilder` wraps it), and `begin_page` / `end_page` / `page_mut` / `page_has_form_field` / `page_has_text` for the host |
| `writer/stamp.rs` + `writer/appearance_stream.rs` + `writer/annotation_builder.rs` | Rubber-stamp normal appearance (label + inline font + text escaping) and the appearance-generation dispatch |
| `converters/office/mod.rs` | Finalize-callback core refactor for streaming, `convert_X_reader_to_writer()`, `ir_to_pdf_writer()`, fallback-font loader visibility |
| `text/word_boundary.rs` | Geometric-gap threshold contract documentation |

### office_oxide — streaming OPC writer

Branch `office_kit/0.1.16-patches`. Marked with `── office_kit patch ──`.

| File | Patch |
|---|---|
| `core/opc.rs` | `OpcWriter<W: Write>` with `ZipWriter::new_stream` (streaming ZIP, no Seek) |
| `core/editable.rs` | `write_to` uses streaming ZIP |
| 10 other files | `Write + Seek` → `Write` bounds throughout |

Everything in `src/host/` is entirely ours — no patch markers needed.

### tiny-skia — a pixmap that is a window

Branch `pdf_manipulator/0.12.0-patches`. Marked with `── pdf_manipulator patch ──`;
every file of it is upstream code, so every change is between markers.

The page renderer paints a page in bands (2 MiB of raster at a time), and a
band must hold the bytes the whole page holds. A band is a `Pixmap` with an
`origin`; drawing is in the page's coordinates and the origin leaves after the
float mapping, in whole pixels.

| File | Patch |
|---|---|
| `pixmap.rs`, `mask.rs` | `origin`, `new_at`, `new_like`; sub-regions keep the plane's coordinates |
| `edge.rs`, `edge_builder.rs`, `scan/path.rs`, `scan/path_aa.rs` | Edges are built from the plane's floats and shifted in fixed point; a vertical clip advances the edge (`Edge::advance_to`) instead of chopping it; "contained" asks about columns |
| `scan/hairline.rs`, `scan/hairline_aa.rs`, `scan/mod.rs` | The same for hairlines and rects; rows above the window are dropped, not moved to its edge |
| `pipeline/{highp,lowp,blitter}.rs` | Shaders seed from the plane's coordinates (gradients, patterns, image sampling) |
| `painter.rs` | Tiles are windows (no float translation); `draw_pixmap` sits at the source's own origin |
| `tests/windows.rs` | The proof: windows equal the same rows of a whole canvas |

The limits of the exactness are in `docs/UPDATING.md`.

### ttf-parser — the width of a CID-keyed CFF glyph

Branch `pdf_manipulator/0.25.1-patches`. Marked with `── pdf_manipulator patch ──`;
every file of it is upstream code, so every change is between markers.

`cff::Table::glyph_width` returns `None` upstream for a CID-keyed font.
`validatePdfA` checks the widths of a font dictionary against the embedded
program, so it needs the number: the fork reads the default and nominal
widths from the Private DICT of the glyph's Font DICT.

| File | Patch |
|---|---|
| `src/tables/cff/cff1.rs` | `parse_cid_widths`; the `FontKind::CID` arm of `glyph_width` |
| `tests/tables/cff1.rs` | `cid_glyph_width`: a CID-keyed font with two Font DICTs |

---

## Trim — ship only the ops the app calls

The engine cannot be tree-shaken by Dart (the op name crosses FFI as
runtime data, so every dispatch arm looks reachable). Trim recreates the
contract at the source level: a detector proves which capabilities the
app can reach, the keep-set maps to cargo features that delete the
unreachable dispatch arms and modules, and Rust's LTO erases everything
behind them. Conservative by construction — anything not provably unused
is kept; the failure direction is a bigger binary, never a broken app.

### Vocabulary

Users speak capabilities, never cargo features. Core
(parse/write/edit/forms/builder) is always included.

| Capability | Gates |
|---|---|
| `render` | page rasterization, image re-compression; carries the 12 Liberation faces (1.9 MB, brotli-compressed) and the ZapfDingbats face (23 KB) a font with no face on the machine is drawn with, and the CJK CID→Unicode tables a CID font the file does not embed is drawn through |
| `signatures` | signing + verification |
| `pdfa` | PDF/A validation + conversion; a face of `PdfConfig.fonts` is embedded for a font the file does not embed, and with `render` the bundled faces for Helvetica, Times, Courier and ZapfDingbats |
| `office` | PDF ↔ DOCX/PPTX/XLSX (gates the office_oxide crate; requires `extract`) |
| `extract` | text extraction + search + page/document classification (includes the CJK CID→Unicode tables) |

Grammar (`hooks: user_defines: pdf_manipulator:` in the app pubspec) — three
flat keys: `keep` picks WHICH capabilities compile (`auto` detects · `all`/
absent keeps everything · `[render, …]` is an exact set); `detector` picks
HOW `auto` detects (`scan` default · `record-use`/`compare` experimental) and
is valid ONLY with `keep: auto`; `build` picks what the engine is optimized
for (`speed` default+prebuilt · `size` opt-level z · `debug` symbols kept).
Invalid configs are unrepresentable by design (`lib/src/hook/pdf_config.dart`,
the ONE parser): unknown keys, bad values, and the one cross-axis coupling
(`detector` without `keep: auto`) all fail the build LOUDLY — never a silent
change to what ships. All keys are read the SAME way for web and native: the
native hook gets them from `BuildInput.userDefines`; the web `setup` script
reads the same pubspec block itself (`lib/src/hook/user_defines.dart`), so the
command
never carries flags and there is one place to configure both.

The design rules behind that grammar:

1. One key, one artifact — auto and manual both produce a keep-set
   feeding one build pipeline; manual IS the detector override.
2. Users speak capabilities, never cargo features — names stay stable
   across engine bumps; internals (native-bridge, icc, …) are not
   expressible, so not droppable.
3. Keep-list, not drop-list — "ship only what I say" stated exactly;
   forgetting something fails safe via the typed error.
4. Core is always included; dependencies expand automatically
   (`keep: [office]` also keeps `extract`).
5. Config errors are loud — never a silent full binary.
6. One pubspec entry drives native and web identically.

### Detectors

| Detector | Status | How |
|---|---|---|
| `scan` (default) | stable | dependency-free text scan over the app source (`lib/src/keep/detector.dart`): once any file of the app imports the package, every file is searched for capability member names, and what a capability may need for some files is kept with it; errs toward over-keeping. It cannot see the text a call draws (without `render`, text the standard fonts cannot write needs a face in `PdfConfig.fonts`) or an import that reaches the package only through another package's re-export. Any unreadable file → full binary + warning (fail closed) |
| `record-use` | EXPERIMENTAL, internal | the SDK's `@RecordUse` recordings, read in the link hook after AOT; dormant until the SDK experiment activates |
| `compare` | internal | the scan trims; the link hook reports the recorded set for diffing |

The experimental detector is deliberately not documented for consumers yet —
both detectors ship so the RecordUse integration stays built, in sync,
and testable as the SDK matures, instead of being re-invented the day it
stabilizes. The public API does not get reworked for RecordUse's current
statics-only limit; the shim absorbs it.

### Build-mode behavior

| | debug build | release build |
|---|---|---|
| no trim | prebuilt download | prebuilt download |
| scan trim (auto or `keep:`) | compiles trimmed (Rust needed, once — cargo caches) | compiles trimmed |
| record-use trim | prebuilt full binary (debug skips linking) | link hook compiles trimmed |

The scan detector trims debug builds too, on purpose: a too-narrow
`keep:` surfaces its typed error naming the capability at the
developer's desk, not in release testing. Debug/release parity beats a
one-time compile.

Rust is required exactly when the resolution waterfall skips the GitHub
Release download: any custom (trimmed) feature set, version 0.0.0
consumers (git branch / path), or download failure — then the vendored
source in the pub tarball compiles locally.

### The machinery

- `lib/src/keep/` — capabilities + grammar (`capabilities.dart`), the
  text-scan detector (`detector.dart`), the RecordUse shim
  (`record_use_shim.dart`). Tooling-only: never exported by the barrel,
  zero bytes in consumer apps.
- `lib/src/hook/` — ONE compile path, two callers: `build_constants.dart`
  (build.json), `engine_compiler.dart` (CodeConfig → target mappings, NDK
  env, the cargo invocation), `pdf_config.dart` (the one config parser —
  keep/detector/build/scan-dirs/asyncify, mismatch-proof), `keep_plan.dart` (config → plan,
  recordings → keep-set), `engine_build.dart` (the `build:` axis),
  `asyncify_list.dart` (which functions the Asyncify wasm instruments).
  `hook/build.dart` and `hook/link.dart` are thin callers.
- The cutting doctrine: cut ROOTS and let LTO shake. Because the shipped
  artifact is a cdylib, only exported symbols are roots — gating a few
  dispatch entry fns lets LTO delete whole subsystems. Module-level cfg
  gates are the exception, needed only where core references pin data
  (the CID tables via font parsing) or where an optional dependency must
  not compile at all (office_oxide).
- Engine-side, each bridge op is a self-contained UNIT
  (`vendor/pdf_oxide/src/host/ops/`): a registry entry + handler on one
  shared calling convention + an exported `pdf_op_<name>_anchor` symbol
  (inert today; the referent a future Dart static-linking toolchain
  garbage-collects against). Each unit carries its own handler body in
  its unit file; `bridge_api.rs` is the door only (parse the request,
  dispatch through the registry). The op still travels as data through
  the single bridge door — the unit layer carries reachability, the door
  carries bytes. `registry.rs` is the one swappable backend (explicit
  table today, linker-driven collection when the platform arrives).
  Each droppable capability is a cargo feature; excluded handlers answer
  a typed "not enabled in this build" error (defense-in-depth — the
  detector should make it unreachable).
- `make shake-audit` keeps the guarantee durable across upstream rebases:
  full vs core-only builds, symbol autopsy, size ceiling, and runtime
  probes of the typed errors. It is also the measurement tool — the
  size-measuring recipe (audit modes, the README verifier, and why the
  linker map is the only trustworthy instrument) lives in
  [`UPDATING.md`](UPDATING.md).
- `make check-keep-sets` compiles every keep-set a user can write, both
  targets, with `cfg(test)` on, so the trim probes are checked too. The
  list is generated from `capabilities.dart`, one home for the requires
  graph. CI's `keepsets` job runs it on every PR that touches the
  engine or the keep vocabulary. It catches code that compiles at the
  full feature set and fails at a subset, such as upstream code that
  uses a module one of our feature gates removes.

## The one-line summary

> **Four layers. One router per instance; lanes lease executors from one pool;
> adapters decide nothing. One binary format. Native, and four web I/O modes
> auto-detected (Atomics > JSPI > OPFS > Asyncify), one wasm per mode. Dispose ends lanes and returns
> executors; an executor is terminated only when it is dead, over the keep line
> or surplus. Budgets queue, never fail. Bounded memory on every path but the
> Office import, measured, with one declared cost per text piece of the page
> being read.**
