#!/usr/bin/env bash
# Usage: list-changes.sh <previous-tag | ""> <ref> [milestone]
# Prints one "<reference><TAB><title>[<TAB><MR or PR>]" row for each change in the range.
# The reference is the closed issue, else the merged MR or PR, else the commit.
# The third column names the MR or PR that closed an issue.
# Confidential issues and issues in other projects are never printed. The MR or PR stands in for them.
# An empty previous tag lists the full history of <ref>.
set -euo pipefail
shopt -s inherit_errexit
export LC_ALL=C

previous=$1
ref=$2
milestone=${3:-}

git rev-parse -q --verify "$ref^{commit}" >/dev/null || { echo "error: no ref $ref" >&2; exit 1; }
range=$ref
if [ -n "$previous" ]; then
  git merge-base --is-ancestor "$previous" "$ref" || { echo "error: $previous is not an ancestor of $ref" >&2; exit 1; }
  range=$previous..$ref
fi

commit_row() { git log -1 --no-merges --format='%h%x09%s' "$1"; }

gitlab_rows_for_commit() {
  local rows
  rows=$(glab api "projects/:fullpath/repository/commits/$1/merge_requests" </dev/null \
    | jq -r '.[] | select(.state == "merged") | "!\(.iid)\t\(.title)"')
  if [ -n "$rows" ]; then echo "$rows"; else commit_row "$1"; fi
}

# Keeps the issues that readers of this project can see, and warns about each confidential one.
gitlab_public_issues() {
  jq -c '.[] | if .confidential then "warning: left out confidential issue #\(.iid)\n" | stderr | empty else . end'
}

# Replaces an MR row with the rows of the issues that the MR closes.
gitlab_resolve_row() {
  local iid rows
  case $1 in "!"*) ;; *) echo "$1"; return ;; esac
  iid=${1%%$'\t'*}
  iid=${iid#!}
  rows=$(glab api "projects/:fullpath/merge_requests/$iid/closes_issues?per_page=100" </dev/null \
    | gitlab_public_issues \
    | jq -r --argjson project "$gitlab_project_id" --arg mr "!$iid" \
      'select(.project_id == $project) | "#\(.iid)\t\(.title)\t\($mr)"')
  echo "${rows:-$1}"
}

github_rows_for_commit() {
  local rows
  # shellcheck disable=SC2016 # GraphQL variables, not shell variables
  rows=$(gh api graphql -F owner='{owner}' -F name='{repo}' -f sha="$1" -f query='
    query($owner: String!, $name: String!, $sha: GitObjectID!) {
      repository(owner: $owner, name: $name) {
        nameWithOwner
        object(oid: $sha) { ... on Commit { associatedPullRequests(first: 10) { nodes {
          number title merged baseRepository { nameWithOwner }
          closingIssuesReferences(first: 100) { nodes { number title repository { nameWithOwner } } }
        } } } }
      }
    }' </dev/null | jq -r '.data.repository | .nameWithOwner as $repo
      | .object.associatedPullRequests.nodes[]
      | select(.merged and .baseRepository.nameWithOwner == $repo)
      | .number as $pr
      | [.closingIssuesReferences.nodes[] | select(.repository.nameWithOwner == $repo)] as $issues
      | if $issues == [] then "#\($pr)\t\(.title)"
        else $issues[] | "#\(.number)\t\(.title)\t#\($pr)"
        end')
  if [ -n "$rows" ]; then echo "$rows"; else commit_row "$1"; fi
}

gitlab_milestone_rows() {
  glab api --paginate -X GET "projects/:fullpath/issues" -F milestone="$milestone" -F state=closed -F per_page=100 </dev/null \
    | gitlab_public_issues | jq -r '"#\(.iid)\t\(.title)"'
}

github_milestone_rows() {
  gh issue list --milestone "$milestone" --state closed --limit 1000 --json number,title,stateReason \
    --jq '.[] | select(.stateReason == "COMPLETED") | "#\(.number)\t\(.title)"' </dev/null
}

case $(git remote get-url origin 2>/dev/null || true) in
  *github.com[:/]*) forge=github ;;
  "") forge=none ;;
  *) forge=gitlab ;;
esac

rows_for_commit() {
  case $forge in
    none) commit_row "$1" ;;
    *) "${forge}_rows_for_commit" "$1" ;;
  esac
}

resolve_row() {
  if [ "$forge" = gitlab ]; then gitlab_resolve_row "$1"; else echo "$1"; fi
}

# Runs the function $1 on each input line, eight at a time.
# Each worker prints its rows in one write, so parallel rows cannot interleave.
parallel() {
  # shellcheck disable=SC2016 # the inner bash expands these
  xargs -r -d '\n' -P 8 -n 1 bash -c 'set -euo pipefail; shopt -s inherit_errexit
    rows=$("$1" "$2"); [ -z "$rows" ] || printf "%s\n" "$rows"' _ "$1"
}

if [ "$forge" = gitlab ]; then
  gitlab_project_id=$(glab api "projects/:fullpath" </dev/null | jq .id)
  export gitlab_project_id
fi
export forge
export -f rows_for_commit resolve_row commit_row gitlab_rows_for_commit gitlab_public_issues gitlab_resolve_row github_rows_for_commit

rows=$(git log --format=%H "$range" | parallel rows_for_commit | sort -u | parallel resolve_row)
if [ -n "$milestone" ] && [ "$forge" != none ]; then
  rows+=$'\n'$("${forge}_milestone_rows")
fi
sed '/^$/d' <<<"$rows" | sort -t $'\t' -k1,1 -u
