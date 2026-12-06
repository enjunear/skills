# Estimation

Open this before writing or optimising code, to decide how much performance effort the code justifies and to rule out designs with arithmetic instead of implementing them.

## Classify the code

**Rule.** Decide which of three kinds of code you are touching, and spend effort accordingly.

| Kind | What to care about | Effort |
| --- | --- | --- |
| Test code | Asymptotic complexity of algorithms and data structures, and total suite run time. | Low. Fix anything quadratic; skip micro-tuning. |
| Application code | Whether this code is setup/initialisation or on a hot path (runs per request, per row, per frame). | Setup: low. Hot path: measure, then optimise. |
| Library code used by many callers | You can't know which caller will make it hot. | Apply the cheap, local techniques by default (right container, no needless copies or allocations). |

When two ways of writing something are equally readable, write the faster one.
"Write it simply, profile later" fails for four reasons the page gives:

- Ignoring performance everywhere produces a flat profile with no hotspot to attack.
- Library users who hit the slowness usually can't fix it; they have to understand and negotiate changes to someone else's code.
- Large changes get harder once the system is in heavy use.
- Without an idea of what a cheap fix would be, teams pay for over-provisioning or replication instead.

**Signal.** You are about to add complexity for speed, or about to dismiss a performance concern, without knowing which of the three kinds the code is.
**Caveat.** The page's bar for the default-faster choice is that it doesn't noticeably hurt readability or add non-local complexity.
Anything beyond that needs an estimate or a measurement first.
The page builds on Knuth's point that the critical ~3% of code deserves the effort, and that an easily obtained 12% is worth taking.
**Other languages.** The classification is language-independent.
The "cheap local technique" in TS is things like `Map`/`Set` instead of array scans, and not rebuilding objects in loops; in Python, a `set`/`dict` lookup instead of `in list`, a comprehension instead of repeated `append` where it reads as well.
**Source.** [The importance of thinking about performance](https://abseil.io/fast/hints.html#the-importance-of-thinking-about-performance), [Estimation](https://abseil.io/fast/hints.html#estimation)

## Method: back-of-the-envelope

**Rule.** Before implementing competing designs, estimate each one and discard the losers.

1. Count the expensive low-level operations each design needs: disk seeks, network round trips, bytes read or sent, cache-missing memory accesses, mispredicted branches.
2. Multiply each count by its rough cost from the table below and sum.
   The sum is the resource cost.
3. For latency, account for concurrency: costs that overlap in time don't add.
   Parallel work across K independent devices divides latency by roughly K while the resource cost stays the same.

Write the estimate down (in the MR description or your reply) as `count × unit cost = total` lines, so the measurement can later confirm or refute it.

**Signal.** Choosing between designs that differ in I/O pattern, round trips or data volume; or a measurement that looks wrong and needs a sanity bound.
**Caveat.** The result is an order-of-magnitude figure.
Use it to eliminate options that are 10× worse, not to choose between options within 2× of each other; measure those.
The table covers hardware-level operations only.
Keep your own numbers for the higher-level operations in your system (a point read from the SQL database, a call to a cloud API, rendering one page); without them the estimate has nothing to multiply.
**Other languages.** The hardware costs are the same under Node and Python, but interpreter overhead sits on top: a Python bytecode operation costs tens of nanoseconds, so a "main memory reference"-scale step in pure Python is slower than the table suggests.
I/O-dominated estimates (seeks, round trips, bytes) carry over unchanged.
**Source.** [Estimation](https://abseil.io/fast/hints.html#estimation)

## Latency table

Rough costs from the page (an update of Jeff Dean's 2007 Stanford talk table), regrouped by scale.

| Operation | Cost | In other units |
| --- | ---: | --- |
| **CPU and memory** | | |
| L1 cache reference | 0.5 ns | |
| L2 cache reference | 3 ns | |
| Branch mispredict | 5 ns | |
| Mutex lock/unlock, uncontended | 15 ns | |
| Main memory reference | 50 ns | 100× an L1 hit |
| Compress 1 KB with Snappy | 1,000 ns | 1 µs |
| Read 1 MB sequentially from memory | 64,000 ns | 64 µs (~16 GB/s) |
| **SSD and datacenter network** | | |
| Read 4 KB from SSD | 20,000 ns | 20 µs |
| Round trip within one datacenter | 50,000 ns | 50 µs |
| Read 1 MB over a 100 Gbps network | 100,000 ns | 100 µs |
| Read 1 MB from SSD | 1,000,000 ns | 1 ms |
| **Spinning disk and WAN** | | |
| Disk seek | 5,000,000 ns | 5 ms |
| Read 1 MB sequentially from disk | 10,000,000 ns | 10 ms |
| Packet California → Netherlands → California | 150,000,000 ns | 150 ms |

Ratios to remember: memory is ~100× slower than L1; an SSD random read is ~400× slower than a memory reference; a disk seek is ~250× slower than an SSD read; a cross-continent round trip is 3,000× a same-datacenter one.

**Source.** [Estimation](https://abseil.io/fast/hints.html#estimation)

## Worked example: quicksort a billion 4-byte integers

Method: find the two dominant costs, estimate each, add.

- Passes: quicksort makes about log2(N) passes over the array; N ≈ 2^30, so ~30 passes.
- Memory traffic: the array is 4 GB; at ~16 GB/s per core one pass takes ~0.25 s; 30 passes ≈ 7.5 s.
- Branch mispredictions: N × log2(N) ≈ 30 billion comparisons; assume half mispredict; 15 billion × 5 ns = 75 s.
- Total ≈ 82.5 s, and mispredictions are ~90% of it.

Refinement: with a 32 MB L3 cache (2^23 integers), the last 22 passes run on data already in cache, so only ~10 passes pay for memory transfer, cutting that term from 7.5 s to 2.5 s.
The refinement barely moves the total, which is the lesson: estimate the terms first, then refine only the dominant one.
Here the estimate says to attack branch predictability, not memory bandwidth.

**Source.** [Example: Time to quicksort a billion 4 byte numbers](https://abseil.io/fast/hints.html#example-time-to-quicksort-a-billion-4-byte-numbers)

## Worked example: a page with 30 image thumbnails

Method: cost one unit of work, multiply, then ask what concurrency or different hardware changes.
Each source image is ~1 MB.

| Design | Per image | Latency for 30 |
| --- | --- | --- |
| Serial reads from one disk | 5 ms seek + 10 ms transfer = 15 ms | ~450 ms |
| Parallel reads, images spread over K disks | same resource cost | ~450 ms / K; ~15 ms with hundreds of disks |
| Serial reads from one SSD | 20 µs + 1 ms | ~30 ms |

Parallelism changes latency, not resource cost, and its estimate ignores variance: some disk will hold more than its 1/K share.
Changing the storage medium gives a similar win with no concurrency at all.

**Other languages.** In Node the parallel design is `await Promise.all(paths.map(read))`, and in Python `asyncio.gather` or a `ThreadPoolExecutor` for blocking I/O; the same arithmetic applies to any fan-out of independent I/O calls, such as 30 sequential `await`ed HTTP or database round trips.
**Source.** [Example: Time to generate a web page with 30 image thumbnails](https://abseil.io/fast/hints.html#example-time-to-generate-a-web-page-with-30-image-thumbnails)

## Further reading

The page's own list, for when the skill's references run out.

- Agner Fog, [Optimizing software in C++](https://www.agner.org/optimize/optimizing_cpp.pdf): low-level techniques.
- Richard L. Sites, [Understanding Software Dynamics](https://www.oreilly.com/library/view/understanding-software-dynamics/9780137589692/): diagnosing performance problems with advanced tooling.
- [Performance tips of the week](https://abseil.io/fast/): the Abseil tip series the hints page links into.
- Travis Downs, [Performance Matters](https://travisdowns.github.io/): articles on low-level performance.
- [Daniel Lemire's blog](https://lemire.me/blog/): fast implementations of common algorithms.
- Jeff Dean, [Building Software Systems at Google and Lessons Learned](https://www.youtube.com/watch?v=modXC5IWTJI): talk covering the latency table and system-level issues.
- Jon Bentley, *Programming Pearls* and *More Programming Pearls*: from algorithm to simple, efficient implementation.
- Henry S. Warren, *Hacker's Delight*: bit-level and arithmetic algorithms.
- Hennessy and Patterson, *Computer Architecture: A Quantitative Approach*: caches, branch predictors, TLBs.

**Source.** [Further reading](https://abseil.io/fast/hints.html#further-reading)
