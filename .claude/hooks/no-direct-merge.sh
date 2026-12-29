#!/usr/bin/env bash
# A PreToolUse hook on Bash (.claude/settings.json): Claude merges pull requests
# here only through scripts/renovate-merge.sh, which checks whose it is, CI, the
# hour and the cluster. The owner's admin role would let a red one through.
# Exit 2 refuses the command and tells Claude why.
set -euo pipefail
command=$(jq -r '.tool_input.command // ""')
if grep -qE 'gh\b.*\bpr\b.*\bmerge\b|pulls/[^ ]*/merge\b|mergePullRequest|enablePullRequestAutoMerge' <<<"$command"; then
  echo "Merge through scripts/renovate-merge.sh <pr> <app>. Anything it refuses is the owner's." >&2
  exit 2
fi
