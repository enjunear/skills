#!/usr/bin/env bash
# Usage: check-notes.sh <changes.tsv> <notes.md>
# Exits 1 unless each change is cited by exactly one bullet outside "Known issues".
set -euo pipefail
export LC_ALL=C

changes=$1
notes=$2

listed=$(cut -f1 "$changes" | sort)
bullets=$(sed '/^## Known issues/,/^<details>/d' "$notes" | grep '^- ' || true)
cited=$({ grep -oE '\([^()]*\)$' || true; } <<<"$bullets" \
  | tr -d '() ' | tr ',' '\n' | sort)

uncited_bullets=$(grep -vE '\([^()]*\)$' <<<"$bullets" || true)
repeated=$(uniq -d <<<"$cited")
missing=$(comm -23 <(echo "$listed") <(echo "$cited" | uniq))
unknown=$(comm -13 <(echo "$listed") <(echo "$cited" | uniq))

status=0
report() {
  [ -n "$2" ] || return 0
  printf '%s:\n%s\n' "$1" "$2" >&2
  status=1
}
report "bullets that do not end with (references)" "$uncited_bullets"
report "cited more than once, merge the bullets" "$repeated"
report "in the change list but not in the notes" "$missing"
report "in the notes but not in the change list" "$unknown"
exit $status
