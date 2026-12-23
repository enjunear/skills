#!/bin/sh
# Claude Code replaces $0-$9 in a SKILL.md body with the words of the skill's
# arguments, so a shell snippet that uses them runs with the wrong values.
set -eu
cd "$(dirname "$0")/.."

if grep -nE '\$[0-9]' skills/*/SKILL.md; then
  echo "error: SKILL.md bodies replace \$0-\$9 with the words of the skill's arguments." >&2
  echo "Use named shell variables instead, or \$ARGUMENTS[N] to read an argument." >&2
  exit 1
fi
