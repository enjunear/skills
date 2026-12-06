# Measurement

Open this before changing code for speed, to get a profile and a benchmark you can trust, and again when the profile shows no obvious hotspot.

## Profile before changing anything

**Rule.** Get a CPU profile of a realistic workload first, and pick the target from it.
Profile an optimised build with debug symbols or source maps, not a debug build.
**Signal.** You are about to optimise from reading the code alone.
Also use it on unfamiliar code: the hottest functions in the call graph show what the program does at run time, which makes changes there safer.
**Caveat.** A sampling profile shows where CPU time goes.
It doesn't show time spent waiting (I/O, locks, an idle event loop); see "Low CPU can mean contention" below.
**Other languages.** Concrete commands:

Node/TS:

```sh
node --cpu-prof --cpu-prof-dir=/tmp/prof dist/main.js   # writes a .cpuprofile
node --heap-prof --heap-prof-dir=/tmp/prof dist/main.js # sampled allocation profile, .heapprofile
npx 0x -- node dist/main.js                             # flame graph as HTML
node --inspect-brk dist/main.js                         # then chrome://inspect, Performance or Memory tab
```

Load `.cpuprofile` and `.heapprofile` files in Chrome DevTools (Performance and Memory panels) or VS Code.
Profile the compiled, unminified JS output (not `ts-node`/`tsx` in watch mode), so frames carry real function names and the transpiler isn't in the profile.
For a browser page, record in the DevTools Performance panel with CPU throttling set to match target devices.

Python:

```sh
py-spy record -o /tmp/prof.svg -- python app.py     # sampling flame graph, no code changes
py-spy record --format speedscope -o /tmp/prof.json --pid 1234   # attach to a running process
py-spy top --pid 1234                               # live view
python -m cProfile -o /tmp/app.prof app.py && snakeviz /tmp/app.prof   # deterministic, call counts
```

Prefer `py-spy` for anything long-running or in production: `cProfile` instruments every call and inflates the cost of small functions.
Add `--native` to `py-spy` to see time inside C extensions.

C++/Go (what the page names): `pprof` is the first tool to reach for, locally and in production, and `perf` gives more detail.
In Go: `go test -bench=X -cpuprofile cpu.out` then `go tool pprof -http=:8080 cpu.out`, or `net/http/pprof` on a live service.
In C++: `perf record -g ./bin && perf report`, building with `-O2 -g`.
For ML workloads the page points to the framework's own profiler.
**Source.** [Measurement](https://abseil.io/fast/hints.html#measurement), [Profiling tools and tips](https://abseil.io/fast/hints.html#profiling-tools-and-tips)

## Write a microbenchmark for the code you are improving

**Rule.** When the hot code can be isolated, write a microbenchmark that covers it and keep it in the repo.
It shortens the edit-measure loop, proves the size of the win, and guards against regressions.
**Signal.** The profile points at one function or data structure, and a full-system run takes too long or is too noisy to show a few-percent change.
**Caveat.** A microbenchmark is a lower-fidelity stand-in; see the pitfalls in the next section.
Confirm the result on the real workload before claiming it.
**Other languages.**

Node/TS: `mitata` or `tinybench` (Vitest's `bench()` runs on tinybench).

```ts
import { bench, run } from "mitata";
bench("parse small", () => parse(smallInput));
bench("parse large", () => parse(largeInput));
await run();
```

Python: `pyperf` for numbers you will compare across commits, `timeit` for a quick check.

```sh
python -m pyperf timeit -s "from mod import parse, data" "parse(data)" -o /tmp/before.json
python -m pyperf compare_to /tmp/before.json /tmp/after.json
python -m timeit -s "from mod import parse, data" "parse(data)"
```

Whole CLIs in any language: `hyperfine --warmup 3 'cmd-before' 'cmd-after' --export-json /tmp/bench.json`.

C++/Go/Java (the page's list): Google Benchmark, Go's `testing.B` (`go test -bench=. -benchmem -count=10`, compared with `benchstat`), JMH.
**Source.** [Profiling tools and tips](https://abseil.io/fast/hints.html#profiling-tools-and-tips), [Fast TotW #75](https://abseil.io/fast/75)

## Microbenchmark pitfalls

**Rule.** Before trusting a microbenchmark result, check it against this list, paraphrased from the two tips the page links.

- **The work was optimised away.** A near-zero time usually means the compiler or JIT removed the code.
  Use the result (return it, accumulate it, or pass it to the library's "do not optimise" helper) and assert once that it is correct.
- **Data is too small or too warm.** A small working set stays in cache, so the benchmark is instruction-bound while production is memory-bound.
  A lookup table can beat arithmetic in the benchmark and lose in production, where each lookup misses.
  Sweep input sizes across cache tiers.
- **Inputs aren't representative.** Short strings where production has long ones, uniform keys where production is skewed, one request type where production has a mix.
  Benchmark each input category separately, with production-like distributions.
- **Randomness adds noise or hides cases.** Random inputs per run make runs incomparable; one fixed input lets the branch predictor memorise it.
  Generate a varied input set deterministically and reuse it.
- **You are timing the harness.** Input generation, RNG calls, or setup inside the timed loop can cost more than the code under test.
  Move setup out of the timed region.
- **Throughput measured when latency matters.** Independent iterations overlap in the CPU pipeline.
  To measure latency, make each iteration depend on the previous result.
- **Layout and alignment noise.** Unrelated edits can shift code or stack alignment and move results by up to ~20% in the linked tip's examples.
  Don't trust a small difference from a single build and run; repeat it.
- **Code size is invisible.** A larger, "faster" implementation fits the instruction cache in isolation and causes misses in a big binary.
- **Steady state only.** A constant-rate loop misses bursts and variable load.
- **No sanity bound.** Compare against a trivial baseline (a plain copy of the same data) to check the number is physically plausible.

When benchmark tiers disagree (microbenchmark, load test, production), believe the tier closer to production and treat the disagreement as a bug in the benchmark.
**Signal.** A result that is too good, a win under ~5%, or a microbenchmark win that doesn't show up in the end-to-end number.
**Caveat.** Don't chase perfect realism; know what the benchmark leaves out and say so when reporting.
**Other languages.** Node: V8 needs warm-up before code is optimised, can deoptimise mid-run, and inlines differently when a function only ever sees one input shape; `mitata` and `tinybench` handle warm-up, but feed the function the same mix of shapes it sees in production.
GC pauses land in whichever iteration triggers them, so compare medians or minimums, not means.
Python: the alignment and code-size items mostly don't apply to pure Python, but system noise does; `pyperf` runs multiple processes and reports spread, and `python -m pyperf system tune` reduces jitter on Linux.
**Source.** [Fast TotW #39](https://abseil.io/fast/39), [Fast TotW #75](https://abseil.io/fast/75), linked from [Profiling tools and tips](https://abseil.io/fast/hints.html#profiling-tools-and-tips)

## Read hardware counters

**Rule.** When wall time alone doesn't explain a result, collect performance counters (cycles, instructions, cache misses, branch mispredictions) alongside it.
They are more precise than timing and say why the code is slow.
**Signal.** Noisy timings, or a change that should have helped and didn't.
**Caveat.** Needs Linux and permission to read counters (`perf_event_paranoid`); often unavailable in containers and CI.
**Other languages.** `perf stat -e cycles,instructions,cache-misses,branch-misses -- <command>` works on any process, including `node` and `python`, but attributes counts to the runtime as a whole.
It is most useful in Node/Python for confirming a memory-bound workload (high cache-miss rate, low instructions per cycle).
Google Benchmark (C++) reports counters per benchmark with `--benchmark_perf_counters=<names>`;
Go's `testing` package has no equivalent, so wrap `go test -bench` in `perf stat`.
**Source.** [Profiling tools and tips](https://abseil.io/fast/hints.html#profiling-tools-and-tips)

## Low CPU can mean contention

**Rule.** If the program is slow but CPU usage is low, look for threads waiting on locks before concluding there is nothing to optimise.
Contention lowers CPU use, so a CPU profile under-reports it; use a contention profile where the runtime has one.
**Signal.** Throughput doesn't scale with cores or workers; CPU sits well below 100% per core under load; wall time is much larger than CPU time.
**Caveat.** Low CPU also has plain causes: waiting on I/O or a downstream service.
Compare wall time against CPU time first.
**Other languages.** Go: `go test -bench=X -mutexprofile mutex.out -blockprofile block.out`, or the `mutex` and `block` endpoints of `net/http/pprof`,
which stay empty until the program calls `runtime.SetMutexProfileFraction` and `runtime.SetBlockProfileRate`.
Python: the GIL is the lock; `py-spy record --gil` samples only threads holding it, and `py-spy dump --pid` shows where every thread is stuck.
Node: there are no mutexes on the main thread, and the equivalent is a blocked or idle event loop.
Measure with `perf_hooks.monitorEventLoopDelay()`; high delay means synchronous work is starving other requests, low delay with slow responses means sequential `await`s or a slow dependency.
**Source.** [Profiling tools and tips](https://abseil.io/fast/hints.html#profiling-tools-and-tips)

## Flat profile: add up small wins

**Rule.** When no function dominates, make many small improvements in one subsystem; the page's figure is that twenty separate 1% gains are often achievable and add up.
**Signal.** The top entry in the profile is a few percent and the obvious fixes are already done.
**Caveat.** Each gain is below system noise, so this only works with a stable, high-quality microbenchmark for the subsystem.
**Other languages.** Applies directly; in Node and Python use `mitata`/`pyperf` with enough runs to resolve ~1%.
**Source.** [What to do when profiles are flat](https://abseil.io/fast/hints.html#what-to-do-when-profiles-are-flat), examples under [CLs that demonstrate multiple techniques](https://abseil.io/fast/hints.html#cls-that-demonstrate-multiple-techniques)

## Flat profile: find loops near the top of the stack

**Rule.** In the flame graph, look for loops high in the call stack and restructure the loop or what it calls, for example by handing the callee the whole input at once.
The page's example replaced building a graph one node and edge at a time with a single bulk build, which removed checks that had run per edge.
**Signal.** A wide frame near the root whose children are many thin, repeated calls to the same API.
**Caveat.** None given; the bulk path must exist or be worth adding.
**Other languages.** Same shape everywhere: per-row `INSERT`s versus one batched statement, `array.push` in a loop versus building once, per-item `await` versus one batched call, a Python loop over rows versus one vectorised numpy/pandas operation.
**Source.** [What to do when profiles are flat](https://abseil.io/fast/hints.html#what-to-do-when-profiles-are-flat)

## Flat profile: change structure higher up

**Rule.** Stop micro-optimising leaves and ask whether a caller further up can do less work: a better algorithm, a cache, skipping the computation.
**Signal.** Leaf functions are already tight, and the cost is that they are called too often.
**Caveat.** None given; structural changes carry more risk, so estimate the win first (see `estimation.md`).
**Other languages.** Applies directly.
**Source.** [What to do when profiles are flat](https://abseil.io/fast/hints.html#what-to-do-when-profiles-are-flat), [Algorithmic improvements](https://abseil.io/fast/hints.html#algorithmic-improvements)

## Flat profile: replace overly general code

**Rule.** Where a general-purpose mechanism does a simple job, swap in a specialised or lower-level one.
The page's example: a regular expression used repeatedly where a prefix check would do.
**Signal.** Time spread across regex engines, generic serialisers, reflection, or formatting libraries on a hot path.
**Caveat.** None given; the specialised version must match the general one on every input the code sees, so test the edge cases.
**Other languages.** TS: `s.startsWith(p)` instead of `/^p/.test(s)`; a hand-written field copy instead of `JSON.parse(JSON.stringify(x))` or a deep-clone library.
Python: `str.startswith`, `in`, or `str.partition` instead of `re`; if a regex stays, compile it once at module level.
**Source.** [What to do when profiles are flat](https://abseil.io/fast/hints.html#what-to-do-when-profiles-are-flat)

## Flat profile: cut allocation count

**Rule.** Take an allocation profile and work down from the site that allocates most often.
This saves allocator (and garbage collector) time, and often cache misses too, because separately allocated objects land on different cache lines.
**Signal.** Allocator, GC, or constructor frames scattered across the CPU profile, each one small.
**Caveat.** Rank sites by number of allocations, not bytes; most heap tools default to bytes.
**Other languages.** Node: `node --heap-prof` or the DevTools Memory panel's allocation sampling, and `node --trace-gc` to see how much time GC takes.
Python: `memray run -o /tmp/m.bin app.py` then `memray flamegraph /tmp/m.bin` or `memray stats /tmp/m.bin` (Linux and macOS); or `tracemalloc`, whose snapshot statistics give a per-source-line count of blocks still live at the snapshot (not of every allocation made).
Go: `go test -benchmem` (allocs/op) and `go tool pprof -sample_index=alloc_objects`.
C++: the page links the gperftools heap profiler.
**Source.** [What to do when profiles are flat](https://abseil.io/fast/hints.html#what-to-do-when-profiles-are-flat); techniques under [Reduce allocations](https://abseil.io/fast/hints.html#reduce-allocations)

## Flat profile: gather a different kind of profile

**Rule.** If the CPU-time profile is flat, profile on another event, especially hardware counters, to find functions with a high cache-miss rate.
**Signal.** High cache-miss or low instructions-per-cycle figures from `perf stat`, with no matching hotspot in the time profile.
**Caveat.** Same access limits as "Read hardware counters".
**Other languages.** `perf record -e cache-misses -g -- <command>` works on any process; for Node add `--perf-basic-prof` so JIT frames have names, and for Python 3.12+ set `PYTHONPERFSUPPORT=1`.
The other profile kinds worth trying in Node and Python are the allocation and wait-time views described above.
**Source.** [What to do when profiles are flat](https://abseil.io/fast/hints.html#what-to-do-when-profiles-are-flat)

## Record a baseline

**Rule.** Before the first change, save everything needed to rerun the same measurement, and rerun exactly that after each change.

- Command: the full benchmark or profile invocation, with flags and environment variables.
- Input: the dataset or request mix, its size, and where it lives (path or generator seed).
- Numbers: median and spread over several runs, not one run; units; the tool's raw output file (`hyperfine --export-json`, `pyperf -o`, `benchstat` input, the `.cpuprofile`).
- Machine: CPU model, core count, OS, runtime version (`node -v`, `python -V`, `go version`), build flags, and whether anything else was running.
- Commit: the SHA the numbers were taken at.

Keep these files in the scratchpad, not the repo, and quote the before/after numbers with the command in the MR description.
**Signal.** You have an "after" number and no "before" from the same machine, input and command.
**Caveat.** Numbers from different machines, or from a laptop on battery versus mains, are not comparable; rerun the baseline rather than reuse an old one.
**Source.** [Measurement](https://abseil.io/fast/hints.html#measurement), [Profiling tools and tips](https://abseil.io/fast/hints.html#profiling-tools-and-tips)
