# C++ code size and containers

Open this when the project is C++ and the profile points at binary size, instruction-cache misses, small-container overhead, or `Status` plumbing on a hot path.

## Trim commonly inlined code

**Rule.** For a macro or inline function used at thousands of call sites, keep only the success test inline.
Move message formatting, object construction and destruction into one out-of-line function.

**Signal.** A per-symbol or per-line size report shows a check, logging or error-propagation macro near the top.
Disassembly of a trivial caller is dominated by string building for a failure that never happens.

**Caveat.** Only worth it for code that is expanded widely.
A helper with ten callers saves nothing measurable.

The page's examples:
a fatal-check macro stopped building a comparison object and moved its message formatting out of line,
an error-propagation macro shrank by 79 bytes per call site by not constructing a builder on the fast path,
and a comparison check got 4.5x faster while shrinking from 125 to 77 bytes per use.

```cpp
// Header: the fast path is one branch.
[[gnu::noinline]] [[noreturn]] void FailCheck(const Status& s, const char* expr);
#define CHECK_OK(expr) \
  do { if (const Status& s_ = (expr); !s_.ok()) FailCheck(s_, #expr); } while (0)
```

**Source.** <https://abseil.io/fast/hints.html#trim-commonly-inlined-code>

## Inline with care

**Rule.** Inline only where a benchmark shows a gain.
Split hot functions into an inlined fast path and a non-inlined slow path,
and move error paths, registration code and long routines out of headers.

**Signal.** A large `.text` section, high instruction-cache or iTLB miss counts,
or one header-defined function whose inlined copies add up to megabytes in a size report.
Call sites that build a `std::string` from a literal just to pass it are another sign.
Add a `const char*` overload marked `ABSL_ATTRIBUTE_NOINLINE` so the construction happens once.

**Caveat.** Un-inlining a small hot function adds call overhead and blocks later optimisation.
Measure both speed and size after the change.

The page's examples:
un-inlining cold code cut TensorFlow's symbols in a typical binary by 12.2%,
from 8,814,545 to 7,740,233 bytes.
Moving the multi-byte case of a varint length write out of line cut that source line's generated code
from 5,454,640 to 9,609 bytes in one binary, and made the binary faster.
The same treatment of `absl::flat_hash_map` internals shrank some large binaries by about 0.5%.

**Source.** <https://abseil.io/fast/hints.html#inline-with-care>

## Reduce template instantiations

**Rule.** Turn a template parameter into a runtime argument when the code barely depends on it.
Hoist code that does not depend on the template parameters into a non-template function or base class.

**Signal.** The symbol table holds many near-identical copies of one large function that differ only in template arguments.
A `template <bool B>` parameter that is read once or twice is the easy case.
A templated constructor with a long body is another.

**Caveat.** Keep the template when the parameter drives a per-element inner loop,
where a runtime branch or indirect call would cost more than the duplicated code.

The page's examples:
replacing a `bool` template parameter with a function argument cut instantiations of a large routine from 287 to 143.
Moving a bulky constructor body into a shared non-template base class cut instantiations
from one per `<T, Device, Rank>` combination to one per `<T>` and one per `<Rank>`.

**Source.** <https://abseil.io/fast/hints.html#reduce-template-instantiations>

## Reduce container operations

**Rule.** Count the generated code of each container call.
Replace long runs of single inserts with one bulk insert from an initializer list or array,
and keep long functions that make many container calls out of headers.

**Signal.** A table-initialisation function with hundreds of `m[k] = v` lines,
or a header-defined routine tens of lines long that is full of vector and map calls.

**Caveat.** This is a size fix for static tables and widely included headers.
It does nothing for a single insert in a loop.

The page's examples:
turning a run of map assignments for an emoji table into one `insert({...})`
shrank that code from 188 KB to 360 bytes in a library linked into many binaries.
An eighty-line routine using `absl::InlinedVector` moved from a header to a `.cc` file with no speed loss.

**Source.** <https://abseil.io/fast/hints.html#reduce-container-operations>

## Use absl::flat_hash_map and absl::flat_hash_set

**Rule.** Default to `absl::flat_hash_map` and `absl::flat_hash_set` for unordered lookups,
in place of `std::unordered_map`, `std::map` used without ordering, and older hash maps.

**Signal.** `std::unordered_map`, `__gnu_cxx::hash_map` or `dense_hash_map` lookups in the profile,
or allocator time from one node per entry.

**Caveat.** Flat tables move entries on rehash, so pointers and references to elements do not survive inserts.
Use `absl::node_hash_map` when callers hold element pointers.
Iteration order is unspecified and deliberately varies between runs.

Open source: these are public Abseil types.
The page's example: a language-code lookup went from 19.4 ns to 10.2 ns by switching from `__gnu_cxx::hash_map`.

**Source.** <https://abseil.io/fast/hints.html#abslflat_hash_map-and-set>

## Use absl::btree_map and absl::btree_set for ordered data

**Rule.** When you need ordering, use `absl::btree_map` or `absl::btree_set` in place of `std::map` or `std::set`.
Each node holds several entries, so there are fewer child pointers and neighbouring keys share cache lines.

**Signal.** Cache misses or allocator time under `std::map` or `std::set` operations,
especially on a heavily used ordered work queue, which is the page's example.

**Caveat.** Inserts and erases move entries within nodes,
so they invalidate iterators, pointers and references that `std::map` would keep valid.

Open source: public Abseil types.

**Source.** <https://abseil.io/fast/hints.html#abslbtree_mapabslbtree_set>

## Inline bit vectors

**Rule.** For short bit sets, use a type that stores the bits inside the object
and can jump to the next set bit a word at a time.
Iterate set bits directly, and do not test every index.

**Signal.** `std::vector<bool>` allocated per call or per object,
or a loop of the shape `for (i...) if (bits[i])` over a sparse bit set.

**Caveat.** The inline capacity is paid by every instance, so size it to the common case.

Open source: `util::bitmap::InlinedBitVector` is Google-internal.
The idea is inline storage up to N bits plus a find-next-set-bit scan.
`std::bitset<N>` gives inline storage when the bound is a compile-time constant.
For the scan, keep `uint64_t` words and use C++20 `std::countr_zero`.

**Source.** <https://abseil.io/fast/hints.html#utilbitmapinlinedbitvector>

## Use absl::InlinedVector for usually-small sequences

**Rule.** Use `absl::InlinedVector<T, N>` when a vector almost always holds N or fewer elements.
Those elements live inside the object, so there is no heap allocation and no extra cache line.

**Signal.** Many short-lived or per-object `std::vector`s whose size is typically 0 to a few,
with allocation or cache misses in the profile.
The page's example changes a per-object instruction list to an inline capacity of 2.

**Caveat.** `sizeof` grows by N elements for every instance, including empty ones.
Too large an N wastes memory and stack.
Too small an N gives you the allocation anyway.

Open source: public Abseil type.
This section overlaps with <https://abseil.io/fast/hints.html#inlined-storage>.

**Source.** <https://abseil.io/fast/hints.html#abslinlinedvector>

## 32-bit vector headers

**Rule.** When a type is instantiated in huge numbers and each instance holds a vector that never exceeds 2^32 elements,
use a vector with 32-bit size and capacity to shrink the header.

**Signal.** A heap profile shows millions of small objects where the three-word `std::vector` header
is a visible share of each object.

**Caveat.** A per-object saving of a few bytes only matters at very high instance counts.
Check field order as well, because padding can swallow the saving.

Open source: `gtl::vector32` is Google-internal.
The idea is a pointer plus two 32-bit fields, 16 bytes in place of 24 on 64-bit targets.
The page's example: this one type change saved about 8 TiB of memory in Spanner.
Exposing the field as `absl::Span<const T>` kept callers independent of the vector type.

**Source.** <https://abseil.io/fast/hints.html#gtlvector32>

## Small maps with inline storage

**Rule.** For maps that usually hold a handful of entries,
use a container that keeps the first N entries in an inline array, searched linearly,
and switches to a real map only when it overflows.

**Signal.** Many map instances with single-digit sizes,
and hashing, allocation or cache misses from them in the profile.

**Caveat.** If the map often overflows N you pay for both representations.

Open source: `gtl::small_map` is Google-internal.
Chromium's `base::small_map` has the same design.
`boost::container::small_flat_map` and `llvm::SmallDenseMap` cover the same need with inline storage,
though they spill to the heap in their own layout and do not wrap a map type you choose.

**Source.** <https://abseil.io/fast/hints.html#gtlsmall_map>

## Small ordered sets with inline storage

**Rule.** For ordered sets that are usually small, keep the first N elements in a fixed inline array
and fall back to `std::set` or a btree set only on overflow.

**Signal.** A `std::set` of a few pointers, such as a listener list,
often read under a mutex where node chasing lengthens the critical section.
The page's example uses an inline capacity of 10 for exactly that case.

**Caveat.** Tree sets are tuned for large data.
The gain disappears once sets routinely exceed the inline capacity.

Open source: `gtl::small_ordered_set` is Google-internal.
`boost::container::small_flat_set` and `llvm::SmallSet` are the nearest public equivalents.
`llvm::SmallSet` does not iterate in sorted order while it is in its inline representation, so use it only where order is not relied on.

**Source.** <https://abseil.io/fast/hints.html#gtlsmall_ordered_set>

## Intrusive lists

**Rule.** When objects already exist and need to sit in a list,
embed the prev and next pointers in the object.
Do not keep a separate container of pointers or IDs.

**Signal.** `std::list<T*>` or a `std::set` of IDs used only to track membership, such as in-flight requests.
Each element costs an extra node allocation and an extra cache line to reach.

**Caveat.** An object can be in only one list per embedded link,
and the list does not own its elements, so lifetime is your job.

Open source: `gtl::intrusive_list` is Google-internal.
`boost::intrusive::list` is the public equivalent.

**Source.** <https://abseil.io/fast/hints.html#gtl-intrusive_list>

## Limit absl::Status and absl::StatusOr on hot paths

**Rule.** Do not return `absl::Status` or `absl::StatusOr<T>` from hot functions that cannot fail
or whose callers need no error detail.
Return the plain value with debug-only precondition checks, a `bool`, or a small enum with an out-parameter.

**Signal.** `Status` construction, destruction or `StatusOr` unwrapping visible in a hot leaf function,
or a per-element callback typed to return `StatusOr<bool>`.
Comparing against a freshly built OK status when `.ok()` would do is the same problem.

**Caveat.** `Status` is cheap on success but not free, and that is all this fixes.
Keep it wherever callers act on the error or failures are real.
Turning a checked precondition into a `DCHECK` moves the obligation to the caller, so document it in the signature's contract.

The page's examples:
removing `StatusOr` from an RPC hot path undid a 14% CPU regression.
A per-index visitor gained a no-status variant so a tensor copy stopped creating one status object per element.

```cpp
enum class Lookup { kOk, kMissing, kExpired };
Lookup Find(const Key& k, Value* out);  // was: absl::StatusOr<Value> Find(const Key&)
```

**Source.** <https://abseil.io/fast/hints.html#limit-abslstatus-and-abslstatusor-usage>
