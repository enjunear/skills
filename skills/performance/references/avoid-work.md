# Avoid unnecessary work

Open this when the profile has a clear hot spot doing work that is repeated, unneeded, or more general than the call site needs.

## Add a fast path for the common case

**Rule.** When one simple case dominates the inputs, test for it first and handle it with short straight-line code.
Leave the general routine as the fallback.

**Signal.** A general routine is hot, and logging or a histogram of its inputs shows most calls hit one easy case:
all-ASCII strings, a container with spare capacity, a count of zero, a small fixed arity.
A cheap test can also reject most inputs before an expensive one.
The page's example checks a 256-entry table indexed by the first byte before hashing the whole token.
A third form is a "nothing set" flag that lets a merge skip a whole array when no entry was ever written.

**Caveat.** Keep the fast path small.
The page shrank a varint parser's inlined fast path from the 1-byte and 2-byte cases to the 1-byte case alone, and it got faster because less code was inlined at every call site.
Check that the fast path covers the inputs you see in production.
The page's UTF-8 scanner skipped ASCII eight bytes at a time, so a 5-byte ASCII string still fell through to the slow routine until a byte-at-a-time tail loop was added.
The extra test must not slow the uncommon case by much.

**Other languages.** Translates directly.
In TS and Python the largest fast paths are usually an early return before an allocation, a regex, a parse, or an `await`.

```ts
function normalise(key: string): string {
  if (isLowerAsciiWord(key)) return key; // common case, no allocation
  return key.normalize("NFKC").toLowerCase();
}
```

In Node, put the slow path in a separate function so the hot function stays small enough for V8 to inline.
In Python, a membership test on a `frozenset` or a `str.isascii()` check is a cheap pre-filter in front of a regex or a parse.

**Source.** <https://abseil.io/fast/hints.html#fast-paths-for-common-cases>

## Precompute expensive information once

**Rule.** If a hot path keeps re-deriving the same answer from data that does not change, compute it once at construction or load time and store it.
Store a boolean, a small lookup table, or a combined flag.

**Signal.** The profile shows predicate or classification calls such as `isX(node)` inside a per-item loop, and their inputs were fixed when the object was built.
A pure function is called on a tiny input domain, such as one byte, many times.
A chain of `if isA … else if isB … else` runs per item although nearly all items are plain.
The page stores one precomputed "needs special handling" bit so the common node type takes a single branch.
It also builds a 256-entry table of results once and replaces a per-element function call with an array index.

**Caveat.** The stored value must be invalidated or recomputed if its inputs can change.
Only precompute what the hot path reads, because every stored field costs memory on every object.
The page adds a related rule.
Validate inputs once at the module boundary and do not repeat the checks inside.

**Other languages.** Translates directly.
TS: compute in the constructor into a `readonly` field, or build a module-level `Uint8Array` or `Float64Array` table indexed by byte or small integer.
Python: compute in `__init__`, use a module-level `list`, `bytes` or `dict` table, or `functools.cached_property` for a per-instance value.
Compile regexes at module level with `re.compile` in Python, and hoist `new RegExp(...)`, `Intl.DateTimeFormat` and `Intl.NumberFormat` construction out of the hot function in TS.

**Source.** <https://abseil.io/fast/hints.html#precompute-expensive-information-once>

## Move expensive computations outside loops

**Rule.** Hoist anything that gives the same result on every iteration out of the loop.
That includes loop bounds, base pointers, and the results of accessor calls.

**Signal.** The loop condition or body calls a method whose arguments do not change inside the loop.
The line-level profile attributes time to the loop header.
The same chained lookup, such as `a.b().c(d)`, appears on each iteration.

**Caveat.** The page gives none.
The hoisted value must really be invariant, so check that the loop body does not mutate what it was derived from.
Do not hoist a plain `arr.length` in JS for speed, because V8 already handles it.

**Other languages.** Matters more in TS and Python than in C++, because the runtime can rarely prove a call is invariant.
Python never hoists.
A repeated `self.config.limits.max` or `len(x)` in a `while` condition is re-evaluated every pass, so bind it to a local first.
TS: hoist getter calls, `Object.keys(obj)`, `array.slice()`, and regex or formatter construction.
In both, watch for an invariant query, `await`, or file read inside a loop.
That is the same mistake at a much higher cost per iteration.

**Source.** <https://abseil.io/fast/hints.html#move-expensive-computations-outside-loops>

## Defer expensive computation

**Rule.** Compute a value only on the branch that uses it.
Run the cheap test first and the expensive call second.
Size up-front work for the typical case, not the worst case.

**Signal.** An expensive call's result is consumed only inside a later `if` that is usually false.
A condition reads `expensive(x) && cheapCheck`.
Setup code prepares capacity or state that most requests never touch.
The page has three examples.
Moving one expensive call inside the `if` that needed it cut 43 s of CPU to 2 s.
Shrinking an initial per-query node pool from 200 entries to 10 cut a web server's CPU use by 7.5%.
Searching the large index tier before its small subset tier gave 19% more throughput,
because finishing the large tier often made the second search unnecessary.

**Caveat.** Reordering is only safe when the deferred call has no side effects the other branch relies on.
The cheapest step is not always the right one to run first.
In the search-order example the more expensive step went first because its result could cancel the other step entirely.
Measure the average cost of each order.
Laziness that adds a check on every access can cost more than the eager computation when the value is nearly always used.

**Other languages.** Translates directly.
`&&`, `||`, `and` and `or` short-circuit, so put the cheap operand first.
Python: generators and `itertools` avoid building intermediate lists that a caller may only partly consume.
Use `functools.cached_property` for compute-on-first-use;
it needs an instance `__dict__`, so it fails on a class with `__slots__` unless `__dict__` is one of the slots.
Move a heavy `import` into the function that needs it when startup time is the problem.
TS: a lazy getter that caches into a field, `await import()` for rarely used modules,
and no call to an async function until a branch needs its result, because the work starts at the call, not at the `await`.
Do not build a large default object as a function argument when most calls ignore it.

**Source.** <https://abseil.io/fast/hints.html#defer-expensive-computation>

## Specialize code

**Rule.** When a hot call site uses a small part of a general-purpose routine, write a narrow version for that call site.
Keep the general routine as the fallback for inputs the narrow version does not cover.

**Signal.** The profile shows time inside a formatter, regex engine, serializer, or generic helper, and the call site passes a constant format, a trivial pattern, or one known type.
The page's examples: hand-written number formatting for histogram bucket labels ran 4x as fast as `sprintf`-style formatting.
A regex whose only metacharacters were a trailing `.*` became a plain prefix comparison.
An IPv4 address was built by concatenating four integers and not by a format string.
Per-level entry points for a logging check removed an argument from nearly every call site.

**Caveat.** Do this only where a measurement shows a gain, because the narrow version is extra code that must stay equivalent to the general one.
Assert the assumptions the narrow version relies on, as the page's formatter asserts it only receives the two formats it handles.
Route everything else to the general code.

**Other languages.** Translates well.
TS and Python: replace a regex with `startsWith`, `endsWith`, `includes` or `indexOf`, or with `str.startswith`, `in` and `str.partition`.
Classify a user-supplied pattern once at setup as exact, prefix, or regex, and dispatch on that tag.
TS: template literals or `+` in place of a general formatting library, and `Intl` formatters only where locale rules are needed.
A hand-written serializer for a fixed shape can beat `JSON.stringify`, but measure it, because `JSON.stringify` is native code.
Python: the reverse often holds.
A general builtin implemented in C, such as `str.join`, `sorted`, `sum` or `json.dumps`, usually beats a specialised pure-Python loop.
Specialise by choosing a narrower builtin, not by writing more Python.

**Source.** <https://abseil.io/fast/hints.html#specialize-code>

## Cache results of repeated work

**Rule.** When the same expensive computation recurs with the same input, keep the result in a map keyed by a cheap identifier of that input.

**Signal.** The profile shows parsing, deserialising, compiling, or resolving, and logging the inputs shows a small set of distinct values repeating.
The page's example parsed the same large serialized message once per operation.
It switched to a process-wide map from a precomputed fingerprint of the bytes to the parsed result.

**Caveat.** The page gives none.
Its example shows the costs to plan for.
The key must be cheap, which is why it uses a fingerprint computed earlier and not the bytes themselves.
Shared access needs a lock in threaded code.
Callers share the cached value, so it must be immutable or treated as read-only.
The example's map never evicts, which is only safe when the set of distinct keys is small and bounded.
Record the hit rate before keeping the cache.

**Other languages.** Python: `functools.cache`, or `functools.lru_cache(maxsize=N)` when the key space is unbounded.
Arguments must be hashable.
On a method, the cache holds a reference to `self` and keeps instances alive.
TS has no built-in memoiser.
Use a module-level `Map` keyed by a string or number.
Use a `WeakMap` when the key is an object, so the entry is collected with the key.
For async work, cache the promise and not the resolved value, so concurrent callers share one in-flight request.
Remove the entry if the promise rejects.

**Source.** <https://abseil.io/fast/hints.html#use-caching-to-avoid-repeated-work>

## Make the compiler's job easier

**Rule.** In a routine the profile proves is critical, rewrite the code at a lower level so the optimizer has less to prove.
The page lists four moves.
Avoid function calls inside the hot function.
Move slow-path code into a separate function that is not inlined.
Copy small amounts of heavily used data into locals.
Hand-unroll very hot loops.

**Signal.** A small routine dominates the profile and the algorithm is already right.
In compiled languages, the annotated disassembly shows frame setup, repeated reloads through a pointer, or a loop that did not vectorize.
The page's examples replace span objects with raw pointers in a per-element state struct,
unroll a CRC loop from 4 bytes to 16 bytes per iteration,
scan for a separator four characters at a time,
and turn a fatal-log call in an inlined `switch` default into a debug-only assertion so the hot function needs no stack frame.

**Caveat.** The page says to do this only when profiles show a problem, because compilers usually get it right alone.
Inspect the generated code before and after.
The result is harder to read and can get slower with the next compiler or runtime release, so keep the benchmark next to it.

**Other languages.** Node: the equivalent is keeping code friendly to V8's JIT.
Keep hot call sites and property accesses monomorphic.
Pass objects of one shape, meaning the same properties initialised in the same order, to a hot function.
A site that sees a few shapes is polymorphic and slower.
One that sees many becomes megamorphic and falls back to a generic lookup.
Keep object shapes stable.
Initialise every field in the constructor, do not add properties later, and do not `delete` them.
Assign `undefined` or use a `Map` for keyed collections that grow and shrink.
Keep arrays dense and of one element kind.
Avoid holes and avoid mixing integers, doubles and objects in a hot numeric array.
Use typed arrays for numeric data.
Keep the hot function small and the slow path in a separate function.
`node --trace-deopt` reports functions that V8 optimised and then abandoned.
Manual unrolling rarely pays in JS.
Python: CPython has little equivalent.
It does not inline, unroll or vectorize.
What remains is hoisting.
Bind a loop-invariant attribute chain to a local before the loop, such as `limit = self.config.limits.max`,
and keep hot loops inside functions, because local variable access is faster than global access.
CPython 3.11 and later specialises bytecode for the types it observes, so type-stable code runs faster,
and the older tricks of binding a method (`append = out.append`) or a builtin (`_len = len`) to a local gain little and can run slower, so benchmark them before use.
The larger win in Python is moving the loop into C with a builtin, a comprehension, or numpy.
Go: `go build -gcflags=-m` prints inlining and escape-analysis decisions.
Keeping hot functions small enough to inline and letting the compiler prove slice bounds are the nearest counterparts.

**Source.** <https://abseil.io/fast/hints.html#make-the-compilers-job-easier>

## Drop stats nobody reads, or compute them on demand

**Rule.** Weigh each counter and histogram on a hot path against what it costs to maintain.
Delete the ones nobody uses.
For the rest, derive the value when someone asks for it, and do not update it on every operation.

**Signal.** Counter, histogram, or time-windowed stat updates appear in the profile of a function called per request, per allocation, or per packet.
The stat can be derived from state the system already keeps, such as a container's size.
In the page's example, removing two time-windowed stats on alarm and closure counts was part of a change that took setting an alarm from 771 ns to 271 ns.
The on-demand form comes from the page's section on deferring computation: its example stops updating allocator stats on every allocate and free, and computes them inside the rarely called stats method.

**Caveat.** The page notes that this information helps people understand and improve high-level behaviour, so confirm that no dashboard or alert reads a stat before deleting it.
On-demand computation moves the cost to the reader.
That only pays when reads are far rarer than updates, and the read must tolerate walking live state.

**Other languages.** Translates directly.
Node: prom-client and OpenTelemetry both support gauges that are read at collection time.
In prom-client pass a `collect()` function to the gauge.
In OpenTelemetry use an observable gauge with a callback.
Python: `prometheus_client` gauges accept `set_function`, and OpenTelemetry has the same observable instruments.
Check label cardinality too, because building a label object or string per call is often the real cost.

**Source.** <https://abseil.io/fast/hints.html#reduce-stats-collection-costs>

## Sample stats

**Rule.** When a stat must stay, record it for a fraction of events.
Make the sampling decision itself cheap, and lower the rate if the cost still shows.

**Signal.** Per-event instrumentation touches many histograms or makes an expensive measurement call, such as reading thread CPU time, and the consumer only needs a distribution.
In the page's example, one request path updated 39 histograms on every request until sampling skipped them for most requests.
A per-packet path went from 224 ns to 85 ns of overhead after three changes.
The sampling rate dropped from 1 in 10 to 1 in 32.
The modulus became a power of two.
The execution-time histogram was recorded only for sampled events.

**Caveat.** The page gives none.
Sampled counts must be scaled by the rate when reported, and rare events can be missed entirely.
A fixed every-Nth sample can lock onto periodic traffic.
Do not sample values that must be exact, such as billing or error counts.

**Other languages.** Translates directly.
Use a counter with a power-of-two mask, as below, or a random draw.

```ts
if ((++seen & 31) === 0) recordDetailedStats(event); // 1 in 32
```

For traces, configure sampling in the SDK and do not hand-roll it.
OpenTelemetry provides ratio-based samplers such as `TraceIdRatioBasedSampler` in JS and `TraceIdRatioBased` in Python.

**Source.** <https://abseil.io/fast/hints.html#reduce-stats-collection-costs>

## Avoid logging on hot code paths

**Rule.** Remove log statements from the innermost hot code.
Where a log line must stay, read the level once outside the loop and guard the statement with that boolean, so a disabled log builds no message.

**Signal.** Logger frames, string formatting, or serialisation appear under a hot function in the profile while that level is disabled.
A debug statement sits inside a nested loop or in a helper called per element.
The page says a disabled log statement still costs a load and a compare and can block compiler optimisations.
Hoisting one level check out of a nested image loop gave about 8 to 10% in the page's benchmark.
Another example reads the check once and passes the boolean into helper routines.
A third deletes verbose logging from the inside of a memory allocator.

**Caveat.** The page gives none.
A hoisted level check will not see a level change made while the loop runs.
Passing a flag through helpers widens their signatures, so do it only for routines that are hot.
Deleting logs loses diagnostics, so keep the ones outside the hot region.

**Other languages.** The larger cost in TS and Python is building the message, because arguments are evaluated before the logger checks the level.
Python: pass arguments for lazy `%`-style formatting, as in `log.debug("got %s rows", n)`.
Do not pre-format with an f-string or `%`.
The arguments themselves are still evaluated, so guard expensive ones.

```python
debug = log.isEnabledFor(logging.DEBUG)  # once, outside the loop
for row in rows:
    if debug:
        log.debug("row %s", summarise(row))
```

Node: check the level before building the payload.
pino and winston both expose `logger.isLevelEnabled("debug")`.
A template literal or `JSON.stringify` in the argument runs even when the level is off.
Go: `slog` evaluates arguments eagerly too.
Guard with `logger.Enabled(ctx, slog.LevelDebug)` or defer the work behind a `slog.LogValuer`.

**Source.** <https://abseil.io/fast/hints.html#avoid-logging-on-hot-code-paths>
