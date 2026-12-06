# Memory representation

Open this when the problem is memory footprint, cache misses, or heap size and GC scan time, and the fix is to change how the data is laid out rather than what the code does with it.

## Compact data structures

**Rule.** Give a compact representation to data that is read often or that makes up a large share of the process's memory.
Fewer bytes per element means fewer cache lines touched per operation.

**Signal.** A heap profile where one type or container dominates.
A CPU profile where time sits in plain loads and pointer chasing over a big structure, not in computation.
Throughput that drops sharply once the data outgrows a cache level.

**Caveat.** Packing data that several threads write can put their fields on one cache line, and the threads then contend for it (false sharing).
See the page's section on reducing false sharing before compacting concurrently written data.

**Other languages.** In JS and Python every object carries a header and every field is a pointer-sized slot, so the compact form is usually a different container, not a tighter struct.
TS/Node: store numeric columns in TypedArrays (`Float64Array`, `Int32Array`, `Uint8Array`), one array per field (struct-of-arrays).
An array of a million `{x, y, id}` objects becomes three typed arrays with no per-element object.
Python: `__slots__` (or `@dataclass(slots=True)`, 3.10+) removes the per-instance `__dict__`.
For numeric data use `array.array`, `bytearray` or numpy with an explicit `dtype`; a `list` of ints stores an 8-byte pointer per element plus a separate int object for most values.
Go: prefer `[]T` over `[]*T`, and size integer fields deliberately.

**Source.** [Compact data structures](https://abseil.io/fast/hints.html#compact-data-structures)

## Memory layout

**Rule.** For types with a large memory or cache footprint, design the layout:

- Order fields so that differing alignments leave little padding.
- Use the smallest numeric type the values fit in, including for enums (one byte instead of a word).
- Put fields that are read together next to each other.
- Keep hot read-only fields away from hot mutable fields, so writes don't evict the read-only data from other cores' caches.
- Move cold fields out of the hot path: to the end of the struct, behind a pointer, or into a separate array.
- Pack into bits and bytes only as a last step.

**Signal.** A struct that exists in millions of instances or sits in a hot loop.
A size report that shows padding (`pahole` for C++, `unsafe.Sizeof` or the `fieldalignment` analyzer for Go).
A hot loop that reads two fields of a wide record and drags the rest through the cache.

**Caveat.** Bit and byte packing is complicated.
The page restricts it to data hidden inside a well-tested module, where the memory saved is significant.
Packed data can end up under-aligned, and the access code gets more expensive, so benchmark the change.

**Other languages.** TS/Node and Python give no control over padding or field order, so most of this list does not translate.
The hot/cold split does: keep the fields the hot loop reads in their own typed arrays or numpy columns, and leave rarely read fields in a separate object or array looked up by the same index.
"Smaller numeric type" becomes the choice of TypedArray or numpy `dtype` (`Uint8Array` or `np.uint8` for an enum column).
In V8, keep objects of one kind the same shape: initialise every field in the constructor, in the same order, and don't `delete` properties.
Objects that differ in shape make the property accesses that see them polymorphic and slower; `delete` can push an object into slow dictionary mode.
Go: field order is the declaration order, so reordering by hand works exactly as in C++.

**Source.** [Memory layout](https://abseil.io/fast/hints.html#memory-layout)

## Indices instead of pointers

**Rule.** In a pointer-rich structure, store the elements in one array and refer to them by integer index.
A 32-bit index is half the size of a 64-bit pointer, and the elements end up contiguous.

**Signal.** Graphs, trees and linked structures where each node holds several references to other nodes.
Memory dominated by the links, not the payload.

**Caveat.** The page gives none.
The saving only appears when the index type is narrower than a pointer, so check the element count fits.

**Other languages.** TS/Node: keep node fields in parallel arrays and links in an `Int32Array` or `Uint32Array`.
An adjacency list becomes two typed arrays, offsets and targets, instead of an array of arrays.

```ts
// Children of node i are targets[offsets[i] .. offsets[i + 1]].
const offsets = new Uint32Array(nodeCount + 1);
const targets = new Uint32Array(edgeCount);
```

Python: the same layout with numpy index arrays; with plain lists the gain is small, because a list of ints is still a list of pointers.
Go: index-linked slices of pointer-free structs are also skipped by the garbage collector's scan, which cuts GC time on large heaps.

**Source.** [Indices instead of pointers](https://abseil.io/fast/hints.html#indices-instead-of-pointers)

## Batched storage

**Rule.** Avoid containers that allocate one object per element.
Use flat or chunked containers that keep many elements next to each other.
For a custom structure, group elements into fixed-size chunks: the cache footprint shrinks and the asymptotic behaviour stays.

**Signal.** A node-based container (C++ `std::map`, `std::unordered_map`, `std::list`, a hand-written linked list or tree) on a hot path.
Allocator time proportional to the element count.

**Caveat.** The page gives none.

**Other languages.** TS/Node: arrays, `Map` and `Set` are already backed by contiguous stores, so the thing to remove is the hand-rolled linked list or one-object-per-entry tree.
Replace it with an array, or with a tree whose nodes each hold a block of entries.
Python: `list` and `dict` are flat tables of pointers, and `collections.deque` is already chunked; avoid linked structures built from small objects.
Go: `[]T` and the built-in `map` are batched; `container/list` is not.

**Source.** [Batched storage](https://abseil.io/fast/hints.html#batched-storage)

## Inlined storage

**Rule.** When a container usually holds a handful of elements, use a type that keeps the first few inside the container object itself, so the common case allocates nothing (in C++, `absl::InlinedVector`).

**Signal.** Many live instances of a small container, or one constructed on every call of a hot function.
An allocation profile full of tiny vector backing stores.

**Caveat.** If the element type is large, the inline buffer makes every instance large, used or not.

**Other languages.** No direct equivalent in TS/Node or Python: every array or list is its own heap object.
The nearest move is to avoid creating the container for the zero- and one-element cases,
for example a field that is `undefined`, a single value, or an array only when there are several, or a shared frozen empty array instead of a fresh `[]` per instance.
That costs a branch at every use and makes the field's type a union, so do it only for a measured hot type.
Go: a fixed-size array field (`[4]T` plus a length) lives inside the struct, and a slice made with a small constant capacity can stay on the stack if it doesn't escape.

**Source.** [Inlined storage](https://abseil.io/fast/hints.html#inlined-storage)

## Unnecessarily nested maps

**Rule.** Replace a map of maps with one map keyed by the compound key `(a, b)` when you don't need the inner maps as units.
One lookup replaces two, and the per-inner-map allocations go away.

**Signal.** `outer.get(a).get(b)` on a hot path.
Many small inner maps in the heap profile.

**Caveat.** If the first key is large and shared by many entries, nesting is the better layout, because the single-level map stores that key once per entry.
The page's example went the other way for this reason: a table keyed by a string path plus numeric sub-keys, with about 1000 entries per path, was split into two levels.
Path storage fell by a factor of 1000, and a microbenchmark improved 76% because sub-keys of one path were usually read together.

**Other languages.** Python: tuple keys work as-is, `d[(a, b)]`.
TS/Node: `Map` compares object and array keys by identity, so `map.get([a, b])` never matches.
The options are:

- Two small integers: pack them into one number, `a * width + b`, which is exact while the result stays below 2^53.
- Strings: join them, `` `${a}\u0000${b}` ``, with a separator that cannot occur in either part.
  Without one, `("ab", "c")` and `("a", "bc")` collide.
  The joined key allocates a string on every lookup, which can cost more than the second lookup it saves, so benchmark against the nested form.

Go: a struct of comparable fields is a valid map key.

**Source.** [Unnecessarily nested maps](https://abseil.io/fast/hints.html#unnecessarily-nested-maps)

## Arenas

**Rule.** Allocate the many sub-objects of a complex structure from one arena.
Allocation gets cheaper, the objects sit next to each other, and teardown frees the arena in one step instead of destroying each object.
Give the arena a sensible initial size.

**Signal.** A structure with many small sub-objects that are built together and die together, such as a parsed request or an AST.
Profile time in the allocator and in destructors.

**Caveat.** Short-lived objects put into a long-lived arena are not freed until the arena is, so memory bloats.
Match the arena's lifetime to the objects in it.

**Other languages.** Does not translate to TS/Node or Python: the runtime owns allocation, and V8's young generation already places consecutive allocations next to each other.
The closest equivalent is to stop allocating per object at all: keep the records as rows in one `ArrayBuffer` or numpy array and drop the whole buffer when done.

**Source.** [Arenas](https://abseil.io/fast/hints.html#arenas)

## Arrays instead of maps

**Rule.** When the keys are small integers or enum values, or the map has only a few entries, replace the map with an array indexed by key (or a short array scanned linearly).

**Signal.** Hashing and probing in the profile for a map whose key range is small and known, such as an opcode, a payload type under 128, or a weekday.

**Caveat.** The page gives none.
The array needs a value that means "absent", and a slot for every possible key, so the key range must be dense and bounded.

**Other languages.** TS/Node: for dense keys from 0 to n, a plain array or a TypedArray beats both `Map` and an object.
Fill it without gaps; an array with holes stays on V8's slower holey element paths, and one with far-apart indices drops to dictionary mode.
Among the keyed options, use `Map` when keys are added and removed at runtime, and an object literal for a fixed set of keys known up front.
Python: `dict` lookups with int keys are already fast, so a `list` indexed by key (or by `IntEnum` value) is a modest gain; the larger gain is memory, or moving the table into numpy.
Go: `[N]T` indexed by a small integer type instead of `map[K]T`.

**Source.** [Arrays instead of maps](https://abseil.io/fast/hints.html#arrays-instead-of-maps)

## Bit vectors instead of sets

**Rule.** When set members come from a small integer domain, represent the set as a bit vector.
Union, intersection and difference become bitwise OR, AND and AND-NOT over whole words.
For members that aren't small integers, assign dense ids first, then use a bit vector or a bit matrix for relations between them.

**Signal.** Hash-set inserts, lookups or set algebra in the profile, over ids, enum values or flags.
A map from element to set of elements used for reachability or a similar relation.

**Caveat.** The page gives none.
The cost is one bit per possible member whether present or not, so a sparse set over a large domain is the wrong fit.

**Other languages.** TS/Node: bitwise operators work on 32-bit integers, so one `number` holds a set of up to 32 members.
Bit 31 makes the value negative, so compare with `!== 0`, not `> 0`.
For larger domains use a `Uint32Array` with word `i >>> 5` and bit `1 << (i & 31)`.
`BigInt` masks work but each operation allocates, so they lose to the typed array.
Python: an `int` is an arbitrary-width bitmask; use `|`, `&`, `mask >> i & 1`, and `int.bit_count()` (3.10+) for the size.
`enum.IntFlag` gives named bits.

**Source.** [Bit vectors instead of sets](https://abseil.io/fast/hints.html#bit-vectors-instead-of-sets)
The page's example replaced a hash set of zone ids with a 256-bit inlined bit vector and measured 27–32% faster evaluation across its benchmark sizes.
