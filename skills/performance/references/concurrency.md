# Concurrency and synchronization

Open this when CPU is low but throughput is poor, when latency is dominated by waiting, or when locks, queues or thread pools show up in profiles.

Check the runtime model before picking a technique.
Node runs JavaScript on one thread per isolate, so there are no mutexes to contend on inside one event loop, and the usual problem is synchronous work blocking that loop.
Default CPython builds have the GIL, so threads help I/O and do not help pure-Python CPU work.
Go and C++ match the source page closely.

## Exploit parallelism

**Rule.** Split expensive work into independent items, run them on spare cores, and combine the results at the end.
Group items into batches first, so the cost of handing work to another thread is paid per batch and not per item.

**Signal.** One core is pegged while the others idle.
Wall time is close to CPU time for a job whose items don't depend on each other.
A loop makes independent calls one after another and waits for each.
The page's examples: four-way parallel token encoding ran about 3.6x faster, and decoding clusters in parallel instead of in a loop ran 5x faster.

**Caveat.** Measure the whole system, not just the function.
If there is no spare CPU, or memory bandwidth is already saturated, parallelism gives nothing or makes things slower.

**Other languages.**
Node: for I/O, start the promises together and bound how many are in flight.
For CPU work, use `worker_threads` through a pool such as `piscina`, because `Promise.all` over CPU-bound functions still runs them one at a time on the event loop.
Arguments to a worker are copied with structured clone unless transferred, so send batches and transfer `ArrayBuffer`s.

```ts
import pLimit from "p-limit";

const limit = pLimit(8);
const pages = await Promise.all(urls.map((url) => limit(() => fetchPage(url))));
```

Python: for I/O, use `asyncio.gather` or `asyncio.TaskGroup` with an `asyncio.Semaphore`, or `ThreadPoolExecutor`.
For CPU work, use `ProcessPoolExecutor` and pass `chunksize` to `map` so items are pickled in batches.
Threads do not speed up pure-Python CPU work on a default build.
The free-threaded build exists from 3.13 but is opt-in, so check `sys._is_gil_enabled()` before relying on it.
That function does not exist on 3.12 and earlier, where the GIL is always on.
C extensions such as numpy release the GIL inside many operations, so threads can help there.

```python
async def fetch_all(urls: list[str], max_in_flight: int = 8) -> list[bytes]:
    gate = asyncio.Semaphore(max_in_flight)

    async def fetch_one(url: str) -> bytes:
        async with gate:
            return await fetch_page(url)

    return await asyncio.gather(*(fetch_one(url) for url in urls))
```

Go: goroutines with `errgroup.Group` and `SetLimit`, one goroutine per batch.

**Source.** [Exploit parallelism](https://abseil.io/fast/hints.html#exploit-parallelism)

## Amortize lock acquisition

**Rule.** In a hot path, take the lock once around a group of operations instead of once per element.
The page's example frees a whole tree of nodes under one acquisition, where the old code locked the pool again for every node.

**Signal.** Mutex lock and unlock functions are a visible share of a CPU profile even though the lock is rarely contended.
A loop or recursion calls a thread-safe method on every iteration.

**Caveat.** Only do this when it does not increase contention.
One long hold can cost other threads more than many short holds cost this one, so check waiters before and after.

**Other languages.**
Go: move `mu.Lock()` outside the loop, or collect items locally and append them under one acquisition.
Python: the same applies to `threading.Lock` and to `queue.Queue`, which locks on every `put` and `get`, so pass lists of items through the queue.
With `multiprocessing`, every item crossing a process boundary also pays pickling and a pipe write, so batching matters more.
Node: there is no in-process lock to amortize.
The matching cost is the per-message overhead of `postMessage`, IPC, or a database round trip, and the fix is the same: send one batch.

**Source.** [Amortize lock acquisition](https://abseil.io/fast/hints.html#amortize-lock-acquisition)

## Keep critical sections short

**Rule.** Do only the shared-state update while holding a lock.
Copy what you need under the lock, release it, then do RPCs, file access, logging and other slow work.
Also reduce how much memory the locked code touches.

**Signal.** A contention or off-CPU profile shows threads parked on one mutex.
The code holding that mutex calls something that looks harmless and does network or disk I/O underneath.
The page's example moved a progress-reporting RPC out from under a mutex by recording a flag and a step number under the lock and making the call after release.
A second example cut the cache lines touched in a critical section from roughly 2 plus one per outgoing edge down to 1 or 2, which made an ML training run 3.3% faster.

**Caveat.** The page gives none for the rule itself.
It does warn about C++ destructors that run before the scoped lock is released.
Declare objects with expensive destructors before the lock guard so they are destroyed after the unlock, if that is thread-safe.

**Other languages.**
Go: a `defer mu.Unlock()` holds the lock until the function returns, so a slow call later in the function runs under it.
Use a small helper function or an explicit unlock before the slow part.
Node: the event loop is the critical section.
Any synchronous stretch, such as `JSON.parse` on a large payload, a sync `fs` or `crypto` call, or a long loop, stalls every other request.
Measure it with `perf_hooks.monitorEventLoopDelay()`, calling `.enable()` on the histogram it returns, then move the work to a worker or split it into chunks.
Where code uses an async mutex or a database transaction, don't `await` unrelated I/O while holding it.
Python: don't `await` slow calls inside `async with lock:`, and don't do blocking I/O while holding a `threading.Lock`.
In asyncio, a blocking call anywhere stalls the loop the same way as in Node.
Use `asyncio.to_thread` for blocking calls.

**Source.** [Keep critical sections short](https://abseil.io/fast/hints.html#keep-critical-sections-short)

## Reduce contention by sharding

**Rule.** When one mutex guarding one data structure is heavily contended, split the structure into N shards, each with its own mutex, and pick the shard from a hash of the key.
For a map, consider a ready-made concurrent hash map first.

**Signal.** Throughput stops rising or falls as threads are added.
A contention profile points at one lock, and operations on different keys don't need to see each other.
The page's examples: sharding a cache 16 ways roughly doubled throughput under multi-threaded load.
Splitting a call-tracking map into 64 shards cut benchmark wall time by 69% at 8192 fibers, from about 11.9 s to 3.7 s.

**Caveat.** It only works when no invariant spans shards.
A global size limit, a global LRU order, or an operation that must see every key atomically breaks this.
Don't pick the shard with the same hash bits the shard's own hash table uses later.
Each shard would then hold keys whose bits are skewed, and the inner table performs badly.
Mix in a salt or rehash for shard selection.

**Other languages.**
Go: an array of `struct{ mu sync.Mutex; m map[K]V }` indexed by key hash.
`sync.Map` suits keys that are written once and read many times.
Python: on a default build the GIL already serialises bytecode, so sharding a `threading.Lock` rarely buys anything for CPU work.
It can help when the lock is held across I/O, and it becomes relevant on free-threaded builds.
The practical form is partitioning by key across processes, so each worker owns its keys and needs no lock.
Node: no in-process lock exists to shard.
The same idea applies as routing by key to a fixed worker or process, so state stays local to it.
In both languages the contended lock is often outside the process, such as a hot database row, a single Redis key, or one connection.
Splitting that resource by key is the same technique.

**Source.** [Reduce contention by sharding](https://abseil.io/fast/hints.html#reduce-contention-by-sharding)

## SIMD instructions

**Rule.** For hot loops that apply the same operation to many items, check whether processing several items per instruction gives a speedup.
The page points to the SIMD group probing in `absl::flat_hash_map` as an example.

**Signal.** A profile is dominated by a tight loop over a contiguous array of numbers or bytes, with simple branch-free work per element.

**Caveat.** The page only says to explore it, so treat it as a measured experiment.
Hand-written intrinsics are hard to maintain and tie code to a CPU family.

**Other languages.**
TypeScript and Python have no practical way to write SIMD by hand.
Python: move the loop into numpy, or another vectorised library such as polars or pyarrow, whose kernels use SIMD.
A Python-level `for` loop over a numpy array gets none of it.
Node: V8 does not auto-vectorise JavaScript loops.
Typed arrays give contiguous memory but not SIMD.
The route is a native addon or a WebAssembly module built with SIMD, usually by adopting a library that already ships one.
Go: the compiler does not auto-vectorise either, so use libraries with assembly kernels.

**Source.** [SIMD Instructions](https://abseil.io/fast/hints.html#simd-instructions)

## Reduce false sharing

**Rule.** When different threads write different fields, put those fields on different cache lines.
Group the frequently written fields together, away from fields that other threads only read.

**Signal.** A multi-threaded benchmark scales badly even though no lock is contended.
Hardware counters, for example `perf c2c`, show cache-line bouncing on a struct that holds per-thread counters or one hot mutable field next to read-mostly fields.
The page's example moves a histogram's buckets and running totals onto their own cache line with `alignas`.

**Caveat.** Alignment directives are easy to misuse and can make objects much larger.
Add them only when a measurement shows the win.

**Other languages.**
Go: pad between fields, for example with `cpu.CacheLinePad` from `golang.org/x/sys/cpu`, or give each goroutine its own accumulator and merge at the end.
TypeScript and Python: no practical equivalent.
You don't control object layout, and outside free-threaded Python, ordinary objects are not written by several threads at once.
The only case is several workers writing neighbouring slots of one `SharedArrayBuffer` or shared-memory numpy array.
Give each worker its own contiguous range, or have each return a local result to be merged.

**Source.** [Reduce false sharing](https://abseil.io/fast/hints.html#reduce-false-sharing)

## Reduce frequency of context switches

**Rule.** Run small work items inline on the calling thread.
Hand work to a pool only above a size threshold where the work outweighs the handoff.
The page's example does a type cast inline when the input and output together are under 16 KB, and uses the thread pool above that.

**Signal.** High system time, a high context-switch rate in `pidstat -w` or `perf sched`, or a profile where scheduling, wake-up and queue code outweigh the work itself.
Throughput gets worse when a pool is added for tiny tasks.

**Caveat.** The page gives none.
The threshold is a magic number, so pick it from a benchmark.

**Other languages.**
Go: goroutines are cheap but not free.
Don't start one per tiny item, process a chunk per goroutine.
Node: sending a small job to a worker costs a structured clone each way plus a thread hop, which is often more than the job.
Do small jobs inline and keep workers for jobs measured in milliseconds.
Don't split a tight synchronous loop into one `await` or `setImmediate` per item.
Yield once per chunk.
Python: a `ProcessPoolExecutor` task costs pickling and a pipe round trip, and `asyncio.to_thread` costs a thread handoff.
Call small functions directly and raise `chunksize` for many small items.

**Source.** [Reduce frequency of context switches](https://abseil.io/fast/hints.html#reduce-frequency-of-context-switches)

## Use buffered channels for pipelining

**Rule.** Give the channel between two pipeline stages a buffer, so the producer can keep working while the consumer is busy.
With an unbuffered channel every send waits for a receiver, and the stages run in lockstep.

**Signal.** A producer and consumer pipeline where both stages show idle time and neither is saturated.
A blocking profile shows the producer parked on send.

**Caveat.** Unbuffered channels are right when the channel is there for synchronization, where the sender needs to know the receiver has taken the item.
Keep the buffer bounded so a slow consumer still pushes back on the producer.

**Other languages.**
Go: `make(chan T, n)` instead of `make(chan T)`.
Python: `asyncio.Queue(maxsize=n)` or `queue.Queue(maxsize=n)` between stages.
`maxsize=0` means unbounded, which removes backpressure.
Node: streams buffer up to `highWaterMark`, so use `stream.pipeline` and raise `highWaterMark` when stages stall on each other.
A plain `for await` over an async generator has no buffer, and the producer does not advance until the consumer asks for the next item.

**Source.** [Use buffered channels for pipelining](https://abseil.io/fast/hints.html#use-buffered-channels-for-pipelining)

## Consider lock-free approaches

**Rule.** For a structure that is read constantly and changed rarely, try an existing lock-free or concurrent container in place of a mutex-guarded one.
Use a high-level abstraction and don't write your own atomics.

**Signal.** A read-mostly map or cache shows up in a contention profile, or its lock and unlock calls are a measurable part of each read.
The page's example is an RPC stub cache read thousands of times a second and rarely modified.
Moving it to a lock-free map cut lookup latency by 3% to 5%.

**Caveat.** Direct manipulation of atomic variables is easy to get wrong, and the page links a [warning](https://abseil.io/docs/cpp/atomic_danger) about it.
The one gain the page quantifies is a few percent, so try shorter critical sections and sharding first.

**Other languages.**
Go: publish an immutable snapshot through `atomic.Pointer[T]` and replace the whole snapshot on write, or use `sync.Map` for read-mostly keys.
`sync.RWMutex` is the simpler first step.
Python: build a new dict and rebind the name or attribute to it.
Readers see the old or the new dict without taking a lock, and that rebinding is safe on both default and free-threaded builds.
Don't mutate the shared dict in place while others iterate over it.
Node: inside one isolate there is nothing to lock, so the technique doesn't apply.
`Atomics` over a `SharedArrayBuffer` is the low-level atomics the page warns about and is rarely the answer.
Pass messages between workers instead.

**Source.** [Consider lock-free approaches](https://abseil.io/fast/hints.html#consider-lock-free-approaches)
