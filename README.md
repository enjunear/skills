# skills

Personal Claude Code skills, developed here and symlinked into `~/.claude/` so
they work in every project. Single source of truth, version controlled. The
agents some skills lean on live in the sibling
[`enjunear/agents`](../agents) repo.

## Install

Skills install straight from GitHub with the [`skills`][skills-cli] CLI:

```bash
pnpm dlx skills@latest add enjunear/skills -g -a claude-code
```

That drops `grill-team`, `merge-train`, and `review-mrs` into `~/.claude/skills/`.
`merge-train` and `review-mrs` work as-is; **`grill-team` also needs its four
debate personas**, which live in the [`enjunear/agents`](../agents) repo (the
`skills` CLI installs skills only, not agents). Clone that repo and run its
`./install.sh`.

Then reload (`/reload-plugins` picks up agent + skill changes; a fresh session
also works).

**Working on the repo itself?** `./install.sh` symlinks the `skills/` into
`~/.claude/skills/` — the single-source-of-truth workflow for editing here, so
changes take effect without reinstalling. (Clone `enjunear/agents` alongside and
run its `install.sh` for the agents.)

**Loading it as a plugin?**
`.claude-plugin/plugin.json` lets `claude --plugin-dir <checkout>` load the repo as the `enjunear-skills` plugin,
with no install step.
Skills then show as `enjunear-skills:<skill>`.
Shelly uses this for its vendored copy.

[skills-cli]: https://github.com/vercel-labs/skills

## What's in here

### `/grill-team` — a debate panel for stress-testing an idea

The multi-agent sibling of `/grill-me`. You hand it an idea; four voices debate
it in rounds over a shared transcript and hone it into a better version, then you
get a refined idea (not a verdict — unless the debate clearly earned one).

| Agent | Label | Role | Effort | Tools |
|-------|-------|------|--------|-------|
| `blue-sky` | BS | Amplifies and extends the idea | `xhigh` | `Read` only (pure reasoning) |
| `devils-advocate` | DA | Attacks the current version of the idea | `xhigh` | `Read` only (pure reasoning) |
| `fact-checker` | FC | Grounds any checkable claim in fact | `high` | `WebSearch WebFetch Read Grep Glob` (read-only) |
| `venture-partner` | VC | Shapes it into a marketable, shippable product | `xhigh` | `Read` only (pure reasoning) |

Per-agent `effort` (reasoning depth) is set in each agent's frontmatter — biasing
the deepest thinking toward the voices whose reasoning is subtlest. It's
orthogonal to output length, so agents think hard and still answer in brief
bullets.

Each agent starts **blind to the others** — its brief names only its own role,
never the cast, so it can't pre-empt a seatmate ("the critic will surely
object…") and do their job for them. It reacts only to what's actually on the
transcript. (Blindness is a *starting* condition: over the rounds agents infer
roles from the relayed turns, which is fine — the value is only in not handing
them the cast list up front.)

**How a round works.** The panel are four **persistent background agents** that
hold their own context for the whole debate, wired through the skill
(`skills/grill-team/SKILL.md`) over [SendMessage]. The skill spawns the four on
standby, then each round — in fixed order BS → DA → FC → VC — hands each agent
its turn by relaying only the *new* turns since it last spoke, and appends the
reply to the master transcript. Venture-Partner goes last so it can fold the
round's divergence (BS), critique (DA), and grounded facts (FC) into the sharpest
buildable product.

**Why a relay, not a free-for-all.** The agents never talk to each other directly
— every turn flows through the skill as the hub. That keeps turns serialized
(one at a time, fixed order), the transcript clean and ordered, and convergence
detectable; a peer-to-peer mesh would be racier and risk an N² message storm. The
moderator is a **dumb pipe with a clock**: it relays each turn *verbatim* — never
summarizing, softening, or editorializing — and the only text it authors into the
channel is the fixed standing brief and the content-neutral timekeeper nudges.
Convergence is a mechanical check (a full round of bare `NO_OUTPUT`), not a
judgment call. Relay fidelity rests on the moderator copying turns verbatim; that
is enforced by instruction, not by code, so a model under context pressure can
drift toward compressing what it relays.

**Persistent agents.** Holding its own context lets each agent *remember* the
conversation and develop its line across rounds, and receive only the *delta*
since it last spoke rather than the whole transcript re-pasted. They don't survive
a session boundary — the **transcript is the only durable state**, and `resume`
rebuilds the panel from it (see below).

**Brief turns.** Each agent makes one decisive point per turn (one rebuttal + one
new move), not an essay, and raises points *across* rounds rather than dumping
them. The brevity instruction lives in the standing brief (not the agent
personas), so the agents stay reusable standalone. The round cap defaults to **8**
(override with `rounds=N`).

**Timekeeper nudges.** The moderator injects a `<timekeeper>` note at the
one-third, two-third, and final rounds — gentle, content-neutral steers toward
consolidating on the strongest version (no round numbers, no verdict). They push
the panel to resolve rather than keep diverging as the clock runs down.

**Convergence.** Each agent emits exactly `NO_OUTPUT` when it's genuinely out of
contribution — the bar differs by role: **Blue-Sky** stands down when it has no
new *on-topic* extension (and stays tethered to the actual idea rather than
spinning up unrelated ventures); **Devil's-Advocate** critiques the idea *as it
currently stands* and stands down when that version has no serious flaw left to
name (its live objections answered or grounded, the rest parked); **Fact-Checker**
stands down only when every checkable claim on the record has been verified (it
checks *any* claim, not just the verdict-deciding ones, even confirming ones);
**Venture-Partner** stands down when the product shape (customer, wedge, path,
next step) is as sharp as the debate can make it. When a *full round* is
all-`NO_OUTPUT`, the debate has run dry → converged. Backstop: `max_rounds`
(default 8; override with `rounds=N`).

Each agent emits exactly `NO_OUTPUT` — and *only* that bare token — when it
stands down; a paragraph that ends in `NO_OUTPUT` is a contribution, not a
stand-down (the moderator's bare-token equality check enforces this).

**The parking lot — the convergence lever.** Panels struggle to converge because
they keep re-raising points that can't be settled by *more argument* — only by
the owner gathering real-world data. So agents **park** such a pain point in a
`<PARK>` block at the end of a turn:

```
<PARK>
- whether enough demand exists on the owner's actual streets
- whether the $40 reliability line survives to month six
</PARK>
```

Because the agents are persistent and every turn is relayed to everyone, parked
points flow through the conversation naturally — the rule is: don't re-raise
anything parked, and *if all you have left is parked or parking-lot-class, stand
down*. That gives even the skeptic an honest way to fall silent — and at
synthesis the moderator harvests every `<PARK>` bullet into the **Open questions**
section (the things only the owner can answer).

**Two anti-rubber-stamp guarantees** (a panel that agrees because it was *told*
to agree is worse than no panel): (1) the moderator only ever authors the fixed
standing brief and content-neutral timekeeper nudges into the channel — it relays
every turn verbatim and has no place to summarize state or hint the conclusion has
formed; (2) the skill's first step is a **bounded-idea check** — bounded ideas
converge into a verdict, unbounded ideation rides the cap, so the wrapper
proposes a bounded reframing before spawning the panel.

**Output.** A transcript lands in the **current project** at
`./.grill-team/<date>-<slug>.md`, ending in a synthesis whose deliverable is a
**refined idea** — the strongest, most marketable/implementable version the
debate produced — followed by **how to make it real** (customer · wedge ·
distribution · next step), a **drift trace** (how it moved from the pinned seed;
flags *subject drift* — became a different thing — vs. a mere verdict shift, and
whether the place it drifted to is a stronger idea worth knowing), surviving
extensions · live risks · grounded facts · open questions, and a **verdict only
if the debate clearly earned one** (toast / ready — never forced). Commit it like
an ADR if it's worth keeping.

#### Usage

```
/grill-team <your idea>
/grill-team resume latest                      # more rounds (only helps after a cap exit)
/grill-team resume latest steer: <constraint>  # revive a converged debate with new input
/grill-team <idea> rounds=6                     # override the round cap
```

### `/merge-train` — land a stack of MRs one at a time

A sequential GitLab merge train. You hand it a list of MRs (or a filter —
`--label`, `--target-branch`, `--assignee`) and it lands them **one at a time**:
server-side rebase, resolve conflicts in a worktree if any, set auto-merge, poll
until merged or failed, then move to the next. Never parallel, so each MR rebases
onto the result of the one before it.

The care is in the details it's learned not to trust. `glab mr rebase` prints
`✓ Rebase successful!` the moment GitLab *accepts* the request — before the rebase
has actually run — so the skill ignores the CLI's exit code and reads the outcome
from the MR JSON (`rebase_in_progress`, `merge_error`, `has_conflicts`) instead.
It leans on GitLab's own computed `detailed_merge_status` rather than re-deriving
mergeability from individual fields, skips the rebase entirely when
`diverged_commits_count == 0`, and filters an auto-fetched list down to *approved*
MRs read from the approvals endpoint (the list JSON can't tell approved from
unapproved on a project with no mandatory-approval rule).

Polling is adaptive: once per run it samples recent successful pipeline durations
on the target branch (p50 / p90 / max_seen) and uses those as the wait budget,
instead of a fixed interval that wastes calls mid-run and lags after merge.
Conflict policy is `--on-conflict resolve|skip|stop` (default `resolve`, which
fixes conflicts in a worktree and force-pushes with lease). `--dry-run` prints the
plan without touching anything.

### `/review-mrs` — review a batch of MRs and recommend a verdict

Reviews open MRs one at a time and posts a **recommendation** on each — never a
binding approval. The skill does the review legwork; a human casts the actual
approve/merge vote. Same MR-selection idiom as `merge-train` (positional IDs, or
`--label` / `--target-branch` / `--assignee` filters).

Each MR gets exactly one verdict:

- **pass** — clean, no findings → recommend **approve**.
- **patch** — findings are *only* nits (trivial, mechanical, no judgement call) →
  fix them in one follow-up commit, then recommend **approve** and list what
  changed.
- **block** — one or more blockers → recommend **request changes** (intent sound,
  needs work) or **reject** (shouldn't land as-is). Post the findings; don't fix.

The whole skill turns on classifying findings right, and the tie-break is
deliberately conservative: **if fixing something needs a decision the author
should make, it's a blocker, not a nit** — which is what stops it silently
rewriting someone's MR. When in doubt, block: a mis-called nit gets silently
patched into a branch, a mis-called blocker just becomes a comment — the costs
aren't symmetric.

Each MR is reviewed in isolation in a throwaway worktree off the remote source
branch (never the primary checkout, which may hold your own work), with one
`code-reviewer` agent dispatched per MR. Worktrees are cleaned up afterward, even
on interrupt. Each review logs its agent wall-clock time on the MR through
GitLab time tracking. `--dry-run` reviews and reports the verdict without
posting, committing, pushing, or logging time.

### `/issue` — capture a bug, feature, enhancement, or chore as a scoped issue

Turns a one-line description into a tracked GitLab or GitHub issue. Classifies it
(bug / feature / enhancement / chore — an open list mapped to whatever type label
the project uses), grounds it in the project's docs and code first, then closes
the gap to a **readiness** bar: every issue lands at either **capture** (recorded,
still needs human design) or **ready** (problem, intended change, and checkable
acceptance criteria all pinned — an agent could implement it unattended). A
**spike/research** issue clears a different bar — its acceptance criteria are
decisions to reach, not a change to merge.

The clarifying questions exist to push an issue over that bar. If a few inline
questions won't do it — a feature or architectural change — it **defers** to a
grill session (`/grill-me`, or `/grill-with-docs` when the change is worth ADRs
and glossary entries) rather than asking a long interview itself. An issue that
clears the bar earns the `ready-for-agent` label; one left at capture keeps its
open questions in the body instead. On GitLab, a ready issue also gets a time
estimate in agent wall-clock time, which `implement-work-item` logs real time
against.

Picks the tracker from the git remote (`glab` for GitLab, `gh` for GitHub, ask
if ambiguous) and uses **only labels that already exist** — proposing a set only
when the project has none.

### `/milestone` — sort the unmilestoned backlog into milestones

Splits the open issues that have no milestone into batches of six and hands
each batch to a read-only `sonnet` agent, at most six agents at a time. The
parent reads the milestone descriptions once, so every agent sorts against the
same buckets. The agents only recommend; the parent applies every write, so
nothing races on the tracker and one record shows what moved.

Each agent returns two lines per issue: the milestone, then one sentence naming
the fact that decided it. On a release tracker the rule that does most of the
sorting is that an issue filed while reviewing an MR belongs to the milestone
that MR ships in.

### `/performance` — estimate, measure, then optimise

Turns Jeff Dean and Sanjay Ghemawat's
[Performance Hints](https://abseil.io/fast/hints.html) into a process.
`SKILL.md` classifies the code, estimates its cost, records a baseline,
then reads the profile's shape to pick one reference file of techniques.
Every change is re-measured against the same baseline and reported as before/after.

The references paraphrase the page's techniques and map each one to TypeScript/Node and Python,
with C++ and Protocol Buffer specifics kept in their own files.
The skill triggers on its own when a task is about speed, latency, memory or allocations.

### `/skill-issue` — report a defect in one of these skills

Each skill ends with a footer that tells the agent to call the Skill tool with `"skill-issue"` if the instructions fail or need a workaround.
`skill-issue` makes sure that the failure is a defect in the skill, not an outage, a permission problem or a slow command.
The agent writes a report with what it did, what happened, and the workaround or the recommended fix.
It removes all data from the project of the user, shows the report, and files it on GitHub only after the user says "yes".
It files with `gh issue create`, or gives the user a prefilled `issues/new` link if `gh` is not logged in.

## Layout

```
skills/   grill-team/
            SKILL.md             # spawn panel → relay rounds → converge → synthesize → persist
          merge-train/
            SKILL.md             # per-MR: rebase → resolve → auto-merge → poll → next
            PIPELINE-TIMING.md   # sampling p50/p90/max_seen for adaptive polling
            CONFLICTS.md         # in-worktree conflict resolution procedure + safety rules
          review-mrs/
            SKILL.md             # per-MR: isolate → review → classify verdict → post recommendation
          issue/
            SKILL.md             # classify → ground in docs/code → sharpen or defer → label → create
          milestone/
            SKILL.md             # read milestones → batch issues → fan out triage agents → apply → verify
          performance/
            SKILL.md             # classify → estimate → baseline → route by profile shape → re-measure
            references/          # techniques by problem: algorithms, avoid-work, allocations, memory, …
install.sh                       # symlinks skills/ → ~/.claude/skills
```

grill-team's four personas (`blue-sky`, `devils-advocate`, `fact-checker`,
`venture-partner`) live in the sibling
[`enjunear/agents`](../agents) repo — the skill
binds them to the debate task at spawn time; the agents themselves are
task-agnostic.

[SendMessage]: the skill spawns background agents and hands them turns via
`SendMessage`. If background agents or `SendMessage` are unavailable, grill-team
says so and stops rather than quietly running the debate in a single voice.

## License

MIT — see [LICENSE](LICENSE).
