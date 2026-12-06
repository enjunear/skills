# Reducing allocations

Open this when an allocation or heap profile shows a hot path creating many objects, or when GC or allocator time is a visible share of the CPU profile.

## Avoid unnecessary allocations

**Rule.** Remove allocations the hot path doesn't need.
Share one immutable instance for the default or empty case instead of building a fresh one per call.
Keep a static buffer for the common size and allocate only when a request exceeds it.
Where an object's lifetime ends with the scope, keep it on the stack.

**Signal.** Allocator or GC frames in the CPU profile.
An allocation profile where one call site accounts for most objects
(Node: `--heap-prof`, or allocation sampling in DevTools; Python: `tracemalloc`; Go: `go test -benchmem` and `go tool pprof -sample_index=alloc_objects`).
Code that constructs a default value in a fallback branch, or zero-fills a scratch buffer on every call.
An allocation costs three ways: allocator time, initialisation and later destruction, and a wider cache footprint because separate allocations land on separate cache lines.

**Caveat.** Large objects on the stack can blow the stack frame size.
The page notes that garbage-collected runtimes sometimes avoid the cache-footprint cost by placing consecutive allocations next to each other, so in JS, Python and Go expect a smaller win than in C++ and measure it.

**Other languages.** TS/Node: hoist the fallback to a module-level frozen constant.

```ts
const NO_TAGS: readonly string[] = Object.freeze([]);

function tagsOf(item: Item): readonly string[] {
  return item.tags ?? NO_TAGS; // was: item.tags ?? []
}
```

In hot loops, watch for hidden allocations: object and array literals, closures, rest parameters, destructuring into new objects, and chains like `.map().filter()` that build an array per step.
A single `for` loop does the same work with no intermediates.
Python: share immutable defaults (`()`, `frozenset()`, a module-level constant); never share a mutable one.
Feed consumers that take any iterable (`sum`, `any`, `max`, `set`, `dict`) a generator expression instead of building a list first.
`str.join` is the exception: it materialises its input anyway, and a list comprehension is slightly faster there.
Go: `go build -gcflags=-m` reports what escapes to the heap; returning small structs by value and avoiding interface boxing in hot loops keeps them on the stack.

**Source.** [Avoid unnecessary allocations](https://abseil.io/fast/hints.html#avoid-unnecessary-allocations)
The page's example, sharing one empty default object instead of allocating one per construction, raised benchmark throughput by 21%.

## Resize or reserve containers

**Rule.** When the final or maximum size is known before filling a container, size its backing store once up front, then fill it.

**Signal.** A loop that appends a known number of elements.
Reallocation or copy frames under the append call in the profile.

**Caveat.** Never reserve or resize one element at a time as the container grows: that defeats geometric growth and makes the loop quadratic.
When elements are expensive to construct, reserve capacity and append, instead of resizing and overwriting, because resize constructs every element once and the overwrite constructs it again.

**Other languages.** TS/Node: for numeric data, allocate a TypedArray of the final length and write by index; this is the clear win.
For plain arrays, `push` is amortised and usually fine.
`new Array(n)` reserves space but creates a holey array, and V8 keeps treating it as holey after it is filled, so benchmark it against `push` before switching.
`Map` and `Set` have no reserve.
The quadratic form of the caveat is common in JS: `acc = acc.concat(x)`, `acc = [...acc, x]`, and `reduce` with `{ ...acc, [k]: v }` all copy the whole accumulator on every iteration.
Python: `[None] * n` then assign by index, or `bytearray(n)`, or `np.empty(n, dtype)`.
A list comprehension does not pre-size, but it is faster than an `append` loop; `list(iterable)` does pre-size when the iterable reports a length.
`np.append` and `np.concatenate` inside a loop copy the whole array every time: collect into a list and convert once.
Go: `make([]T, 0, n)`, `make(map[K]V, n)`, `strings.Builder.Grow(n)`.

**Source.** [Resize or reserve containers](https://abseil.io/fast/hints.html#resize-or-reserve-containers)

## Avoid copying when possible

**Rule.** Move data instead of copying it.
In transient structures (a lookup map built for one request, a sort buffer), hold references or indices to the original objects, not copies.
To sort large records, sort an array of indices or pointers.
Use an unstable sort when stability isn't needed, since the stable variant may copy internally.

**Signal.** Copy constructors, `memcpy`, or clone and serialise calls high in the profile.
Large objects passed or returned by value.
A temporary collection populated with full copies of its inputs.

**Caveat.** Holding a reference or index instead of a copy is only safe while the original outlives the holder and isn't mutated underneath it.

**Other languages.** TS/Node: objects are passed by reference, so there is no move to add; the copies are the ones you write.
Look for spread (`{ ...o }`, `[...a]`), `slice`, `concat`, `structuredClone`, `JSON.parse(JSON.stringify(x))` and `Buffer.concat` inside loops.
On typed arrays and Buffers, `subarray` returns a view on the same memory while `TypedArray.prototype.slice` copies.
`Buffer.prototype.slice` is the exception: it is deprecated and returns a view, so use `Buffer.from(buf)` when a copy is needed.
`toSorted`, `toReversed` and `toSpliced` copy; `sort`, `reverse` and `splice` work in place.
Sorting an array of objects only moves references, so index sorting helps only when the data lives in typed arrays.
`Array.prototype.sort` is stable by specification and there is no unstable variant, so that part does not translate.
String building: `+=` in a loop is fine in V8, which represents concatenations lazily as ropes; `parts.join("")` is not automatically faster.
Python: slicing a `list`, `bytes` or `str` copies; `memoryview` slices bytes-like data without copying.
numpy basic slices are views, while fancy and boolean indexing copy.
`copy.deepcopy` is slow enough to show up in profiles on its own.
`list.sort()` sorts in place, `sorted()` builds a new list; both are always stable.
String building: `+=` in a loop can be quadratic, so collect the pieces and call `"".join(parts)`, or write to `io.StringIO`.
Go: pass large structs by pointer, build strings with `strings.Builder`, and prefer `slices.SortFunc` to `slices.SortStableFunc` when order among equals doesn't matter.

**Source.** [Avoid copying when possible](https://abseil.io/fast/hints.html#avoid-copying-when-possible)
The page's example, removing one extra copy when receiving a roughly 400 KB tensor over RPC, sped the benchmark up by about 10–15%.

## Reuse temporary objects

**Rule.** Hoist a container or object that is declared inside a loop to outside it, and clear it at the top of each iteration, so its allocated storage is reused.
For a function called in a loop, let the caller pass a scratch buffer that the function clears and fills, instead of returning a fresh one.

**Signal.** Constructor, destructor and resize frames under a loop body.
A helper that builds and returns a new buffer or string on every call from a hot loop.
Compilers rarely do this hoisting themselves, so it is worth checking by hand.

**Caveat.** A reused container keeps the capacity of the largest value it ever held.
Recreate it periodically, for example every N uses, to bound memory and the cost of clearing it.
Reuse also introduces shared mutable state: clear it before every use, and don't let a reference to the scratch object outlive the iteration.

**Other languages.** TS/Node: hoist scratch arrays, `Map`s and `Set`s and reset them with `arr.length = 0` or `map.clear()`.
Hoist objects that are expensive to construct: `Intl.NumberFormat`, `Intl.DateTimeFormat`, `TextEncoder`, `TextDecoder`, and regular expressions built with `new RegExp(...)`
(a hoisted regex with the `g` or `y` flag carries `lastIndex` between calls).
Write into an existing buffer with `TextEncoder.encodeInto` or `buf.write` instead of allocating one per message.
Object pools are a last resort: V8's young-generation collector makes short-lived small objects cheap, while pooled objects get promoted to the old generation and can leak stale fields between uses.
Add a pool only when a profile shows GC time that the pool then measurably removes.
Python: `list.clear()` releases the list's storage, so hoisting a list buys little.
Reuse pays for preallocated `bytearray`s (fill with `readinto` or `recv_into`), numpy arrays (pass `out=`), and objects that are costly to build, such as compiled regexes, `struct.Struct` instances and HTTP sessions.
Go: `buf.Reset()`, `s = s[:0]`, and `sync.Pool` for buffers shared across goroutines; apply the caveat by not returning oversized buffers to the pool.

**Source.** [Reuse temporary objects](https://abseil.io/fast/hints.html#reuse-temporary-objects)
