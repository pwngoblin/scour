#!/bin/bash
# Branch naming policy. Usage: check_branch_name.sh <head-branch> [<base-branch>]
#   main                              the default branch
#   <major>.<minor>.<patch>-release   release branches, e.g. 1.2.0-release (the only place the word "release" may appear)
#   feature|fix|docs|chore|refactor|test|ci/<kebab-case-description>   topic branches
#   dependabot/...                    bot branches
# Pull requests into a *-release branch must come from `main` or `fix/*` (hotfixes).
set -euo pipefail
head="${1:?branch name required}"; base="${2:-}"
release_re='^[0-9]+\.[0-9]+\.[0-9]+-release$'
topic_re='^(feature|fix|docs|chore|refactor|test|ci)/[a-z0-9][a-z0-9._-]*$'

if [[ "$head" == "main" || "$head" =~ $release_re || "$head" =~ $topic_re || "$head" == dependabot/* ]]; then :; else
  echo "::error::Branch '$head' is not allowed. Use main, <x.y.z>-release, or (feature|fix|docs|chore|refactor|test|ci)/<kebab-case>."
  exit 1
fi
if [[ "$head" == *release* && ! "$head" =~ $release_re && "$head" != dependabot/* ]]; then
  echo "::error::Release branches must be named <major>.<minor>.<patch>-release (e.g. 1.2.0-release), got '$head'."
  exit 1
fi
if [[ -n "$base" && "$base" =~ $release_re && "$head" != "main" && ! "$head" =~ ^fix/ ]]; then
  echo "::error::Pull requests into '$base' must come from main or a fix/* branch, not '$head'."
  exit 1
fi
echo "branch name ok: $head${base:+ -> $base}"
