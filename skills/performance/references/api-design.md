# API design for performance

Open this when designing or changing an interface on a hot path, or when the profile shows per-call overhead (boundary crossings, lock acquisitions, RPCs or queries, allocations per call) costing more than the work itself.

## Keep the optimisation behind the interface

**Rule.** Put significant functionality behind a narrow interface, so data structures and algorithms can change without touching callers.
Before adding a feature or guarantee to a widely used API, check what it forces on the implementation, because every caller pays for it.

**Signal.** A planned optimisation needs edits at many call sites.
Callers reach into internal fields or depend on the concrete container type.
An interface documents a guarantee (stable ordering, stable references, synchronisation) that few callers use, and the profile shows the cost of keeping it.

**Caveat.** The page's example is C++ containers that promise iterator stability:
typical implementations allocate far more to keep that promise, and many users never need it.
Removing a guarantee later is a breaking change, so the cheap moment to decide is before publishing it.

**Other languages.** TS: export functions and opaque types instead of the backing `Map` or array, and type parameters as `ReadonlyArray<T>` or `Iterable<T>` so the representation can change.
Python: return iterators or documented methods instead of exposing the internal `dict` or `list`.
A returned live mutable collection is a promise that it stays that collection.

**Source.** [API considerations](https://abseil.io/fast/hints.html#api-considerations)

## Bulk APIs

**Rule.** When callers invoke an operation once per item in a loop, add a variant that takes all the items.
The bulk variant pays the fixed cost (boundary crossing, lock, round trip, setup) once, and it can use an algorithm that only works when all inputs are known up front.

**Signal.** A loop whose body is one call across an expensive boundary:
a lock acquire and release, an RPC, a database query, a syscall, an FFI or IPC hop.
In the profile, time sits in lock, serialisation, network or dispatch frames, not in the operation's own logic.
In a trace, N near-identical spans or queries run back to back, differing only in a key.
The call count on the callee is a multiple of the request count.

**Caveat.** A bulk variant is one more entry point to maintain.
Decide its error semantics on purpose:
in the page's lookup example, callers only needed to know whether every key was found, so the bulk variant returns a boolean instead of a per-item status, which made it simpler than the single-item call.
Holding one lock across a large batch lengthens the time other threads wait, so cap batch size where latency matters.

**Other languages.** This is the N+1 query problem.
SQL: replace per-row `SELECT ... WHERE id = $1` with `WHERE id = ANY($1)` or `IN (...)`, and per-row inserts with a multi-row `INSERT`, `executemany` or `COPY`.
Redis: `MGET` or a pipeline.
GraphQL and other resolver trees: DataLoader collects the keys requested during one tick and makes a single batched fetch;
the same idea in Python is a small `asyncio` batcher that gathers keys and resolves their futures from one call.
`Promise.all` and `asyncio.gather` over N single-item calls run them concurrently but still send N requests;
that hides latency and leaves the load, so it is not a bulk API.
Node: batch calls into native addons, WASM and worker threads (`postMessage` once with an array, not once per element).
Python: one numpy call over an array instead of a Python-level loop of scalar calls.
For the algorithmic case, the page's example is heap construction:
building from all N items is O(N), pushing them one at a time is O(N log N).
Python's `heapq.heapify(items)` and Go's `heap.Init` are the bulk form;
a loop of `heappush` is the slow form.

**Source.** [Bulk APIs](https://abseil.io/fast/hints.html#bulk-apis)

## Batch internally and cache when callers cannot change

**Rule.** If the single-item signature has to stay, do the work in bulk inside the implementation on the first call and keep the results for later single-item calls.

**Signal.** Each single-item call repeats work that covers many items:
decoding a whole block to return one entry, parsing a whole file to read one field, fetching a page to return one row.
The profile shows the same decode or parse frames under every lookup.
There are too many callers, or callers you do not own, to migrate to a bulk API.

**Caveat.** The cache costs memory and needs a bound or an invalidation rule if the underlying data can change.
It only pays when later calls hit the same block;
random access over a huge key space will mostly miss.
In the page's example the cache is filled inside a read-only method, so concurrent readers then need synchronisation they did not need before.

**Other languages.** TS: a `Map<blockId, Entry[]>` filled on first access, or a lazily decoded field on the instance.
Python: `functools.cached_property` for a per-object decode, `functools.lru_cache(maxsize=...)` keyed on the block id, not on the item id.
DataLoader also caches per request, so repeated loads of one key cost one fetch.

**Source.** [Bulk APIs](https://abseil.io/fast/hints.html#bulk-apis)

## Process many items per operation

**Rule.** Inside a hot loop, handle a group of elements with one operation and fix up the edges afterwards, instead of deciding what to do element by element.
Where you control the data format, design it so a group can be encoded or decoded together.

**Signal.** The hot frame is a tight loop over bytes or small integers with a branch per element:
byte-at-a-time copying, shifting and masking, per-character scanning, per-integer varint decoding.
The profile is flat inside that one loop, and there is no slow callee to blame.

**Caveat.** Grouped code needs explicit handling for the tail (counts not divisible by the group size) and for reads past the end of the buffer.
A grouped wire format is a format change, so it needs versioning or a migration.
The page's wins range from modest to large:
chunked processing of interleaved buffers in a Reed-Solomon coder gained roughly 10–40% depending on configuration;
decoding four integers at once in a group-varint format took about a third of the time of four separate varint decodes.

**Other languages.** Hand-written SIMD, as in the page's hash table that compares 16 control bytes with one instruction, does not translate to TS or Python.
The translation is to hand the loop to a primitive that is already implemented that way.
TS/Node: `DataView.getUint32` or `Buffer.readUInt32BE` instead of assembling an integer from four byte reads;
`TypedArray.prototype.set`, `fill` and `copyWithin` instead of element loops;
`Buffer.indexOf` instead of scanning for a delimiter by hand.
Python: `int.from_bytes` and `int.to_bytes`, `struct.unpack` with a repeat count, `bytes.find`, `bytes.translate`, and numpy operations over whole arrays;
a per-byte `for` loop in Python is usually the slowest available option.
Go: `encoding/binary` and `bytes.IndexByte`.

**Source.** [Bulk operations](https://abseil.io/fast/hints.html#bulk-operations)

## View types for arguments

**Rule.** Take a non-owning view of the caller's data as the argument type unless the function is taking ownership.
A view avoids a copy at the call, and it lets each caller keep whatever container it already has.

**Signal.** Callers build a new array, string or buffer only to satisfy a parameter type (`slice`, spread, `Array.from`, `list(...)`, `bytes(...)` at the call site).
Allocation or copy frames appear directly under the call in the profile.
A parser or codec passes ever-smaller copies of the remaining input down the call chain.

**Caveat.** A view is only valid while the underlying data is alive and unchanged.
If the callee stores the argument beyond the call, it must copy, or the signature must say it takes ownership.
A small view can also keep a large buffer alive.

**Other languages.** TS/Node: `TypedArray.prototype.subarray` and `Buffer.subarray` share the underlying `ArrayBuffer`;
`TypedArray.prototype.slice` and `Array.prototype.slice` copy.
Pass `(buffer, offset, length)` or a `subarray`, and type read-only parameters as `ReadonlyArray<T>`, `Iterable<T>` or `ArrayBufferView`.
Python: `memoryview(data)[a:b]` slices without copying, while slicing `bytes`, `bytearray` or `list` copies;
numpy basic slices are views, and index-array or boolean-mask selections are copies.
Annotate parameters as `collections.abc.Sequence`, `Iterable` or `Buffer` so callers are not forced to convert.
Go: slices are already views; pass `[]T`, and copy only when retaining.

**Source.** [View types](https://abseil.io/fast/hints.html#view-types)

## Pre-allocated and pre-computed arguments

**Rule.** For a frequently called low-level routine, let the caller pass in what it already has:
a scratch buffer or output structure it owns, or a value the routine would otherwise recompute.

**Signal.** A leaf function called at high frequency allocates a temporary on every call, and allocation or GC time shows under it.
The callee recomputes something the caller computed a few lines earlier.
The page's example is a stats-recording function that read the clock on every RPC, although the caller already held the current time;
the fix was a variant that accepts the timestamp.

**Caveat.** Extra parameters make the API easier to misuse:
a stale timestamp, a buffer that is too small, a reused buffer that still holds the last result or is shared between concurrent calls.
Keep the simple signature for ordinary callers and add the extended variant for the hot ones.
Only worth doing when the profile shows the routine is hot.

**Other languages.** TS/Node: accept `now` as a parameter with one `Date.now()` or `performance.now()` per request or batch, instead of one per item;
accept an output buffer, as `TextEncoder.encodeInto(str, dest)` and `fs.read(fd, buffer, ...)` do, instead of returning a fresh one.
Note that an `async` function suspended at an `await` can interleave with another call using the same scratch buffer.
Python: `readinto` and `socket.recv_into` fill a caller-owned `bytearray` or `memoryview`;
numpy ufuncs take `out=` to write into an existing array;
pass a compiled `re.Pattern` or a pre-built lookup table instead of rebuilding it per call.
Go: the `AppendX(dst, ...)` convention, such as `strconv.AppendInt`, appends into the caller's slice.

**Source.** [Pre-allocated/pre-computed arguments](https://abseil.io/fast/hints.html#pre-allocatedpre-computed-arguments)

## Thread-compatible by default, thread-safe when typical use needs it

**Rule.** Make general-purpose types thread-compatible:
no internal locking, and callers synchronise when they share an instance.
Move the locking inside the type only when typical use needs it.

**Signal.** Uncontended lock acquire and release frames show under small accessors.
Every caller of a type already holds its own lock when calling in, so the internal lock is taken twice over.
The page's example removed a mutex from two trivial getters because all callers were already synchronised.
In the other direction: every call site wraps the type in the same locking boilerplate, or the profile shows contention on one coarse caller-side lock.
Then internal synchronisation is the better design.

**Caveat.** Removing an internal lock is only safe after checking every caller, and a caller added later without synchronisation becomes a data race.
The argument for internal locking, when most uses need it, is that the mechanism can later be tuned (the page mentions sharding to cut contention) without changing callers.

**Other languages.** Go is the closest match:
the built-in `map` is thread-compatible and `sync.Map` is thread-safe;
most types should document "not safe for concurrent use" and leave the `sync.Mutex` to the owner.
Python: do not add a `threading.Lock` to every class by default;
`queue.Queue` is a `collections.deque` wrapped in a lock and condition variables, so use the bare `deque` when one thread owns it.
TS/Node: mostly does not apply, because code on one event loop is not preempted between `await` points.
The analogue is an async mutex or serialising queue wrapped around every method;
apply it at the owner that needs ordering, not inside each helper.
Real shared-memory cases (`SharedArrayBuffer` with `Atomics`) follow the rule as written.

**Source.** [Thread-compatible vs. Thread-safe types](https://abseil.io/fast/hints.html#thread-compatible-vs-thread-safe-types)
