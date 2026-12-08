---
name: performance
description: Make code measurably faster or leaner — classify, estimate, profile, pick a technique from the profile's shape, re-measure. Use when the user wants code sped up or its memory cut, reports a slow endpoint, job, query, test suite or CLI, high latency, low throughput, memory growth, GC pressure or heavy allocation, or asks to profile, benchmark or optimise something. Also use when designing an API or data structure that will sit on a hot path.
---

# performance — estimate, measure, then optimise

Based on Jeff Dean and Sanjay Ghemawat's
[Performance Hints](https://abseil.io/fast/hints.html).
This file is the process.
The techniques live in `references/`; open only the one the profile points to.

## Rules

- **No optimisation without a baseline.**
  Measure before you change anything, and re-run the same measurement after.
  A change that doesn't move the number gets reverted, however clever.
- **Change one thing per measurement.**
  Several wins in one MR is fine; each needs its own before/after.
- **Readability is the budget.**
  When two options read about the same, take the faster one without asking for proof.
  When the faster one is harder to read, it has to earn it with a measured win on a path that matters.
- **Structural before micro.**
  An algorithm, data representation or API change beats tuning the inner loop of the wrong design.

## Process

### 1. Classify the code

Open [references/estimation.md](references/estimation.md) if you haven't this session.

| Kind | What matters |
|---|---|
| Test code | Asymptotic complexity only; keep the suite fast. |
| Application code | Is it setup, or on a hot path (every request, every row, every frame)? Setup code rarely deserves work. |
| Library code | You can't know the callers, so use cheap techniques that add no complexity elsewhere from the start. |

If it's setup code that runs once, say so and stop unless the user still wants it faster.

### 2. Estimate

Count the expensive operations (round trips, disk reads, allocations, bytes moved),
multiply by rough costs from the latency table, and add them up.
Write the estimate down.
It tells you which candidate designs to discard unbuilt,
and whether the measured number in step 3 is surprising.

### 3. Measure and record a baseline

Follow [references/measurement.md](references/measurement.md) for the project's language.
Record the exact command, input, machine and numbers,
so step 6 runs the same thing.
Prefer an end-to-end measurement the user cares about (request latency, job time),
backed by a microbenchmark of the hot code for fast iteration.

If you can't measure (no runnable workload, no access to production data),
say so, stop at a written estimate, and list the changes you'd test.

### 4. Read the profile's shape and pick a reference

| What the measurement shows | Open |
|---|---|
| Time grows faster than input size; nested loops over growing data | [algorithms.md](references/algorithms.md) |
| One clear hot spot doing repeated, unneeded or over-general work | [avoid-work.md](references/avoid-work.md) |
| Time in the allocator or GC; high allocation counts; heap churn | [allocations.md](references/allocations.md) |
| Large memory footprint; cache misses; big maps of small things | [memory.md](references/memory.md) |
| Per-call overhead dominates: many small calls across a boundary, N+1 queries, a lock or RPC per item | [api-design.md](references/api-design.md) |
| Low CPU but poor throughput; one core saturated while others idle; time spent waiting; lock or queue contention | [concurrency.md](references/concurrency.md) |
| C++ code: binary size, inlining, templates, container choice, `Status` on hot paths | [cpp.md](references/cpp.md) |
| Protocol Buffers on the hot path or in memory | [protobuf.md](references/protobuf.md) |

**Flat profile, no obvious hot spot?**
Use the flat-profile tactics in [measurement.md](references/measurement.md):
look for loops higher in the call stack, structural changes,
over-general code to specialise, and the top allocation sites.
Twenty 1 % wins add up;
the page's combined examples run from 14 % to about 2× by stacking several small changes,
each with its own benchmark.

### 5. Make the change

Apply one technique.
Keep the change inside the module's boundary where you can,
so callers don't need to change.
If the right fix changes a public API or a data model, stop and ask first,
with the measured cost of the current design and your estimate of the gain.

### 6. Re-measure and report

Re-run the exact baseline command.
Run the project's tests, types and lint.
Report in this shape:

| Change | Metric | Before | After | Δ |
|---|---|---|---|---|
| Hoist regex compile out of loop | p50 request, ms | 41.2 | 28.9 | −30 % |

Then add the number of runs and the noise between them,
anything you tried that didn't help (and reverted),
and the next candidate the new profile shows.

If the instructions in this skill fail or need a workaround, call the Skill tool with "skill-issue" to report the problem (https://github.com/enjunear/skills/issues).
