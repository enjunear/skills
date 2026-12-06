# Algorithmic improvements

Open this when time grows faster than input size, or a code read finds nested loops, repeated searches or per-item rebuilds over inputs that grow.

## Confirm the complexity class before rewriting

**Rule.** Time the suspect code at two or three input sizes before changing it, and again afterwards.
Change the algorithm when the growth is super-linear and real inputs are large enough to be on the steep part of the curve.

**Signal.** Doubling the input roughly quadruples the time (quadratic), or worse.
A workload that was fine at 1k items is unusable at 100k.
The profile shows one frame whose share grows with input size, and it is often a cheap-looking primitive called a huge number of times (a comparison, a membership test, an element shift).
Code read: a loop over a collection that calls something which itself walks a collection, or a hard-coded size limit with a comment about performance.

**Caveat.** At small N the simpler algorithm can win on constant factors, so measure at production sizes, not only at benchmark sizes.
An asymptotic fix in code that handles 20 items will not move the profile.
The page ranks these as the most important wins and also says they are rare in stable code,
so look hardest at new code and at code whose input sizes have grown since it was written.

**Other languages.** The check is the same everywhere:
run sizes N, 2N and 4N (or 1k, 10k, 100k) and compare ratios.
A 2x ratio per doubling is linear, slightly over 2x is N log N, 4x is quadratic.
Python: `timeit` or `time.perf_counter()` around the call.
Node: `performance.now()`, or a parameterised benchmark in `vitest bench` or `tinybench`.
Go: sub-benchmarks with `b.Run` per size.
Generate inputs with a realistic shape;
sorted or all-identical inputs can hide or exaggerate the problem.

**Source.** [Algorithmic improvements](https://abseil.io/fast/hints.html#algorithmic-improvements)

## Build from the whole input, in a helpful order

**Rule.** When a structure maintains an invariant on every insert, and you have all the items up front, add a bulk initialiser that orders the input so the invariant holds by construction.

**Signal.** An initialisation loop calls an incremental `add` or `insert` whose cost depends on what is already present:
re-sorting, rebalancing, re-ranking, re-validating.
Setup time dominates and grows super-linearly with the number of items.
The page's example loaded a graph into an incremental cycle detector one edge at a time, with costly reordering work per edge.
The fix added an initialiser that takes the whole graph, ranks nodes in reverse post-order from one depth-first traversal, and then adds the edges;
with ranks already topological, a cycle shows up as an edge whose source does not rank before its destination.

**Caveat.** The page's bulk initialiser requires an empty structure.
Later single inserts still take the incremental path, so this only helps when most of the data arrives at once.
State the precondition in the signature or assert it.

**Other languages.** Python: `heapq.heapify(items)` is O(N) where N `heappush` calls are O(N log N);
`sorted(items)` once instead of `bisect.insort` per item, which is O(N) per insert;
`graphlib.TopologicalSorter` for dependency ordering, which also reports cycles.
TS: collect, then `sort` once, instead of `splice` into a sorted array per item;
build a `Map` from an array of entries in one pass.
SQL: load rows first and create indexes afterwards.
Go: `heap.Init` after filling the slice.

**Source.** [Algorithmic improvements](https://abseil.io/fast/hints.html#algorithmic-improvements)

## Replace the algorithm with a better known one

**Rule.** When a component's cost is inherent in its algorithm, look for a published algorithm with better time and space bounds for the shape of your data, and swap it in behind the same interface.

**Signal.** The code enforces an artificial cap ("at most 2,000 tracked", "skip if more than N") that exists to stay off a performance cliff.
Memory is O(N²), such as a dense matrix or bitmap over pairs, while the real relationships are sparse.
Benchmarks at increasing sizes show per-operation time climbing steeply.
In the page's example, a mutex deadlock detector cost about 23 µs per edge insert at 2k nodes, 46 µs at 4k and 777 µs at 16k.

**Caveat.** A replacement algorithm is new code on a path where correctness matters, so keep the old tests and add differential tests against the old implementation where that is feasible.
Check the constant factors and how much code it takes;
the page notes its replacement was about 100 lines.
Lifting a cap can also change behaviour:
in the page's example, removing the 2k limit exposed latent deadlocks in real programs that the capped detector had never looked at.

**Other languages.** Language-independent.
Check whether the standard library or a maintained package already has the better algorithm before writing one.
The page's result: a dynamic topological sort (Pearce and Kelly) made the detector about 50x faster at the old limit, 0.5 µs against 22 µs per insert,
held at roughly 0.4–0.5 µs up to a million nodes,
and used O(V+E) space in place of O(V²) bits.

**Source.** [Algorithmic improvements](https://abseil.io/fast/hints.html#algorithmic-improvements)

## Use a hash table when you do not need the order

**Rule.** If an ordered structure (tree map, interval map, sorted array with binary search) is used only for exact-key lookups, replace it with a hash table.
Before accepting that order is needed, check whether the "neighbour" queries can be turned into exact lookups by storing a little more per entry.

**Signal.** The profile shows tree traversal, comparator or binary search frames on a hot lookup path.
Code read: the ordered structure is never iterated in order and never asked a range or nearest-key question, or it is asked only one narrow neighbour question.
The page's example is an allocator that kept blocks in an interval map so it could merge adjacent free blocks.
Each entry now records its own length and the previous block's length, so both neighbours' start addresses can be computed and looked up directly in a hash table.
That change, with others in the same commit, made the allocator about 4x faster.

**Caveat.** Keep the ordered structure when you really iterate in order, run range queries, or need nearest-key lookups.
A hash table also gives up predictable iteration order in some languages, and it uses more memory per entry at small sizes.
The page's version came with a cheap custom hash for integer offsets, so part of the gain was in the hash function.

**Other languages.** TS: `Map` and `Set` are hash tables that iterate in insertion order;
use them instead of a sorted array with binary search or a tree library when lookups are by exact key.
Python: `dict` and `set` instead of `bisect` over a sorted list or `sortedcontainers` types.
Go: the built-in `map` instead of a B-tree or a sorted slice.

**Source.** [Algorithmic improvements](https://abseil.io/fast/hints.html#algorithmic-improvements)

## Replace sorted intersection and repeated scans with hash lookups

**Rule.** To test whether two collections overlap, or to find their common elements, put one side in a hash set and probe it with the other.
Do not sort both sides and merge, and do not scan one side for each element of the other.

**Signal.** Sort frames appear under code that only answers "do these share an element" or "is X in here".
Code read: a linear search inside a loop over another collection, or two sorts followed by a merge walk.
The page's example found shared sources between graph nodes by fetching each node's sources sorted and intersecting them;
switching to a hash set of one node's sources, probed by the other's, cut a large compile benchmark from 28.5 s to 22.4 s (about 22%).

**Caveat.** If the inputs are already sorted for another reason, a merge walk is linear and allocates nothing, so it may be the faster choice.
For very small collections a linear scan beats building a set.
When the same side is probed repeatedly, build its set once outside the loop, not per comparison.

**Other languages.** This is the most common accidental quadratic in application code.
TS: `array.includes`, `indexOf`, `find` or `some` inside a loop or inside `filter` and `map` callbacks;
build a `Set` (or a `Map` keyed by id) once and use `has` or `get`.
Python: `x in some_list` inside a loop;
convert to a `set` once, or use `set` operations (`&`, `isdisjoint`) directly.
For joining two record lists, index one side in a `dict` or `Map` by key.
Go: `map[K]struct{}` as the set.

**Source.** [Algorithmic improvements](https://abseil.io/fast/hints.html#algorithmic-improvements)

## Fix the hash function

**Rule.** When hash table operations are slow, check the key's hash before replacing the table.
The hash must mix in every field that commonly distinguishes keys;
otherwise many keys land in one bucket and each lookup degrades from O(1) towards O(N).

**Signal.** Equality-comparison frames dominate under hash lookups, with many comparisons per lookup.
Lookup time grows with table size.
Code read: a custom hash that uses one field while equality compares several.
The page's example hashed a location object by its address string alone, although many distinct locations shared an address;
the fix hashes the other distinguishing fields as well.

**Caveat.** Objects that compare equal must hash equal.
It is correct to leave a field out of the hash, and the page's fix skips one set-valued field because an order-insensitive and duplicate-insensitive hash for it would have been complicated.
Leaving out a field only costs collisions among keys that differ in that field alone.
A hash that walks a lot of data is slow in its own right, so hash enough to separate real keys and no more.

**Other languages.** Python: check any hand-written `__hash__`.
A constant, or a hash of one low-cardinality field, makes every `dict` and `set` operation on that type linear.
Hash a tuple of the fields `__eq__` compares, or use `@dataclass(frozen=True)`, which derives both from the same fields.
Java, C++ and Rust: the same check applies to `hashCode`, `std::hash` specialisations and manual `Hash` impls.
TS: does not translate directly, because `Map` and `Set` compare objects by identity and there is no user-defined hash.
The equivalent is the key you construct:
a composite string key has to include every distinguishing field, and an expensive one (`JSON.stringify` of a large object per lookup) is the slow hash in disguise.
Go: map keys use the runtime's hash over the whole comparable value, so there is nothing to tune;
the analogue again is how you build a composite key.

**Source.** [Algorithmic improvements](https://abseil.io/fast/hints.html#algorithmic-improvements)
