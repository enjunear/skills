# skills

Personal Claude Code skills.
This repo is the single source of truth for them.
The agents that some skills use are in the sibling [`enjunear/agents`](../agents) repo.

## Install

Install the skills from GitHub with the [`skills`][skills-cli] CLI:

```bash
pnpm dlx skills@latest add enjunear/skills -g -a claude-code
```

This installs each skill in `skills/` into `~/.claude/skills/`.
`grill-team` also needs its four debate personas from the [`enjunear/agents`](../agents) repo.
The `skills` CLI does not install agents, so clone that repo and run its `./install.sh`.
Then run `/reload-plugins`, or start a new session.

To edit the skills, run `./install.sh` in this repo.
It makes a symlink for each skill in `~/.claude/skills/`, so your changes apply without a new install.

To load the repo as the `enjunear-skills` plugin, use `claude --plugin-dir <checkout>`.
The skills then have the names `enjunear-skills:<skill>`.

[skills-cli]: https://github.com/vercel-labs/skills

## Skills

### `/grill-team` — a debate panel for an idea

Four agents debate your idea in rounds and make it better:
Blue-Sky extends it, Devil's-Advocate attacks it, Fact-Checker checks its claims, and Venture-Partner makes it into a product.
The result is a refined idea, not a verdict.
The transcript and the synthesis go into `./.grill-team/` in the current project.

The agents do not send messages to each other.
The skill relays each turn without changes, in a fixed sequence.
This keeps the transcript in order and prevents a large number of messages between the agents.
Each agent does not know the roles of the other agents at the start, so it reacts only to the turns that it gets.

The debate stops when all four agents have nothing more to add in one full round, or after 8 rounds.
Agents "park" questions that only you can answer with real data.
Parked questions go into the "Open questions" part of the synthesis, so the agents do not argue about them again.

### `/merge-train` — merge a list of MRs one at a time

For each MR, the skill does a server-side rebase, resolves conflicts in a worktree, sets auto-merge, and waits until the MR merges.
Then it starts the next MR.
The MRs merge one at a time, so each MR rebases onto the result of the MR before it.

`glab mr rebase` reports success when GitLab accepts the request, before the rebase occurs.
Thus the skill reads the result of the rebase from the MR JSON, not from the exit code of the CLI.
The wait time comes from the durations of recent pipelines on the target branch.

### `/review-mrs` — review MRs and recommend a verdict

The skill reviews each MR in a separate worktree and posts a recommendation: approve, request changes, or reject.
It does not approve an MR. A human makes the decision.
If all findings are nits, the skill fixes them in one commit, then recommends approval.

If a fix needs a decision from the author, the finding is a blocker, not a nit.
If the skill is not sure, it blocks.
An incorrect nit puts an unwanted change into the branch of a different person. An incorrect blocker only adds a comment.

### `/issue` — write a bug, feature or chore as an issue

The skill makes a GitLab or GitHub issue from a short description.
It reads the docs and the code of the project first, then asks two or three questions.
If the change needs more questions, it sends you to a grill session.

Each issue is "capture" or "ready".
A ready issue has a problem, a change and acceptance criteria, so an agent can do the work without help.
Only a ready issue gets the `ready-for-agent` label.

### `/implement-work-item` — do a GitLab issue through to a ready MR

The skill claims the issue, opens a draft MR, and does the work in a worktree.
It uses TDD and a code review, writes the MR description, and requests a review.
It can also do a small batch of related issues in one MR.

It logs the time that the agent used on each issue in GitLab time tracking.

### `/quick-wins` — fix a small group of easy issues

The skill finds a small group of open GitLab issues that are easy to fix and that are related.
It does them in one MR with `implement-work-item`.

### `/milestone` — put issues without a milestone into milestones

The skill gives each issue without a milestone to a milestone, with the fact that decided it.
Read-only agents sort small batches of issues.
The parent agent does all the changes, so changes do not occur at the same time, and one record shows each change.

### `/release-notes` — write the release notes for a version

The skill lists each change between two tags, on GitLab or GitHub, and writes notes for the people who use the project.
Each change is an issue, an MR or PR, or a commit.
The notes tell the reader what is different, what to do to upgrade, and which bugs are still open.

A script checks that the notes cite each change one time.
The skill does not make tags, and asks before it publishes.

### `/performance` — estimate, measure, then make code faster

The skill is based on the [Performance Hints](https://abseil.io/fast/hints.html) of Jeff Dean and Sanjay Ghemawat.
It estimates the cost of the code and records a baseline before it makes a change.
The profile shows which technique to use. Each change is measured against the same baseline.

### `/skill-issue` — report a defect in one of these skills

Each skill ends with a footer that tells the agent to use `skill-issue` if the instructions fail or need a workaround.
The agent reports only defects in the skill, not outages, permission problems or slow commands.

The agent asks the user before it writes a report, and removes all data from the project of the user.
It files the issue on GitHub only after the user approves the text.

## License

MIT — see [LICENSE](LICENSE).
