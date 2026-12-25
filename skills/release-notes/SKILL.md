---
name: release-notes
description: >
  Write release notes for a version of any GitLab or GitHub project, from the changes between two tags.
  Use when the user types `/release-notes`, asks for release notes or a changelog entry for a version, or when a release workflow needs its release description written.
---

Goal: notes that tell the people who run or use the project what is different for them, with every shipped change cited exactly once.

This skill writes notes for a tag, or drafts them for a version that has no tag yet.
Version bumps, tags and deploys belong to the project's own release process.

If the project has written rules for its release notes, in a release skill, `CONTRIBUTING.md`, `CLAUDE.md` or `AGENTS.md`, follow them on each point they cover, and this skill on the rest.
A sample command or the look of past releases is not a rule.
When past releases use a different format, tell the user in step 6.

`$S` below is the session scratchpad.

## 1. Fix the range

```bash
git fetch --tags origin
REF=v1.4.0      # the tag to describe, or origin/main for a version with no tag yet
PREV=$(git describe --tags --abbrev=0 "$REF^")
```

For a version with no tag yet, use `git describe --tags --abbrev=0 "$REF"`.
`git describe` finds the nearest tag of any kind, so check that `PREV` is the release that users upgrade from:

- For a final release, skip its own release candidates.
- In a monorepo, add `--match '<package>*'`.
- For a first release, set `PREV=""`.

## 2. List the changes

```bash
"${CLAUDE_SKILL_DIR}/scripts/list-changes.sh" "$PREV" "$REF" > "$S/changes.tsv"
```

If the project has a milestone for the version, pass its title as the third argument.
That adds closed issues that no MR closed.

Each row is a reference and a title.
The reference is the issue that the change closes, else the MR or PR, else the commit.
A third column names the MR or PR that closed the issue.
The script warns about each confidential issue that it leaves out. Tell the user its number in step 6, and keep its title and details out of the notes.

Then delete the rows that are not shipped changes, and keep a list of what you deleted and why:

- The version bump or release MR.
- A change and its revert, when both are in the range.
- An issue closed as a duplicate, or with no change made.
- A commit that is part of a change on another row.

Done when each remaining row is a change that is in `$REF`.

## 3. Learn what each change means to the reader

Read the README to learn who the main reader is: an operator, an end user, or a developer who calls the library.
Read the two releases before `$REF` for the names the project uses for its own parts.

A title often names the cause or the internal part.
Read the issue or MR behind each row, and the diff when the text does not say what a user would see.

Collect the facts for the last two sections:

- **Upgrading**: run `git diff --stat "$PREV" "$REF"`, then read the diff of each file that a user must act on, such as example config, deploy files, database migrations, public API and minimum runtime versions.
- **Known issues**: list the open bugs, and for a tag that is not the latest, the bugs closed since it.
  Keep those that are present in `$REF` and that lose data, block a main task, weaken a protection, or touch something this release changed.
  Keep at most ten, the worst first.

Done when you can say, for each row, what the reader could see before and what they see now.

## 4. Write the notes

Write `$S/notes.md` as an opening paragraph, then `##` sections in this order.
Start with the paragraph, because the forge shows the release name above it.

1. **Opening paragraph.**
   Two to four sentences on what is different for the reader.
   Name the theme of the release when it has one.
2. **`## Added`** is something the reader can now do that they could not do before.
3. **`## Changed`** is existing behaviour that now works differently.
   Put breaking changes first, and start each one with `Breaking:`.
   Updates to dependencies that ship in the product share one bullet here.
4. **`## Fixed`** is behaviour that was wrong and is now right.
5. **`## Security`** is a change whose point is to close an exposure, such as a leaked secret, unescaped input or an advisory on a package that ships in the product.
6. **`## Upgrading`** is one to three sentences on what the reader must do, or will notice on first start.
   When there is nothing to do, say so and name what you checked, as in "The config file and the database schema are unchanged."
7. **`## Known issues`** has one bullet for each bug you kept: the symptom, then `Fix planned for vX.Y.Z.` when a milestone says so, then its issue.
8. **Project tooling** holds changes that leave the shipped product untouched, such as CI, tests, contributor docs, refactors and updates to development dependencies.
   N counts its references.
   Keep the blank line after `<summary>`, or the bullets do not render:

   ```markdown
   <details><summary>Project tooling (N)</summary>

   - CI runs the linter on every branch. (#41)
   </details>
   ```

The paragraph and Upgrading are in every release.
Every other section appears only when it has a bullet.

Each bullet is one change, on one line, and ends with its references in parentheses.
Rows that are one change to the reader share a bullet.
A row that holds several changes gets one bullet, in the section of the change that matters most to the reader.
Write each paragraph on one line too, because GitHub shows a line break in a release as a line break.
Say what changed for the reader, with the exact command, option or message they would recognise:

- Row: `#1134 Google series start move silently drops overrides`
- Bullet: `- Moving the start of a Google recurring series that has changed occurrences is refused instead of silently dropping those changes. (#1134)`

A vulnerability that is not public yet, fixed or still open, stays out of the notes until the user decides. Name it to the user in step 6.

## 5. Check the notes

```bash
"${CLAUDE_SKILL_DIR}/scripts/check-notes.sh" "$S/changes.tsv" "$S/notes.md"
```

Done when it exits 0: each row is cited by exactly one bullet outside Known issues.
Fix the notes to match the list.
Change the list only for a reason in step 2.

## 6. Publish

Show the user the notes, the rows you deleted with the reasons, and where the notes will go.
Publish when the user says yes, or when their request already told you to publish.

The notes go where the project already keeps them.
That is the forge release, unless the project maintains a changelog file by hand.
In that case, add the notes to the file in its own format, on a branch.

For a version with no tag, stop after the draft and tell the user where the file is.

First read the release that is there.
If it has text that someone wrote by hand, show it to the user before you replace it.

On GitLab, `create` also updates an existing release, and resets its name to the tag unless you pass `--name`.
It makes a new tag when the tag does not exist, so check the tag on the remote first:

```bash
git ls-remote --exit-code --tags origin "refs/tags/$REF" &&
  glab release create "$REF" --name "<current release name, or the tag>" --notes-file "$S/notes.md"
```

On GitHub:

```bash
gh release edit "$REF" --notes-file "$S/notes.md"                   # the release exists
gh release create "$REF" --verify-tag --notes-file "$S/notes.md"    # only the tag exists
```

Read the release back, and give the user its URL.

If the instructions in this skill fail or need a workaround, call the Skill tool with "skill-issue" to report the problem (https://github.com/enjunear/skills/issues).
