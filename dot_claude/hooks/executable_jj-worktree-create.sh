#!/usr/bin/env bash
# WorktreeCreate hook: give isolated agents a jj workspace (colocated with a git
# worktree) instead of a plain git worktree. Outside jj repos, fall back to
# `git worktree add`. Prints only the created path on stdout.
#
# Input carries `name` (a slug), not a path: we choose the location. It must be
# outside the repo, or git resolves it to the main checkout and Claude refuses it.
set -euo pipefail

input=$(cat)
cwd=$(jq -er '.cwd' <<<"$input")
name=$(jq -er '.name' <<<"$input")
cd "$cwd"

# Place worktrees beside the main checkout, even when called from inside a
# worktree, so they don't nest as <repo>-worktrees/<a>-worktrees/<b>.
if jj root >/dev/null 2>&1; then
  root=$(jj workspace root --name default)
  path="$(dirname "$root")/$(basename "$root")-worktrees/$name"
  mkdir -p "$(dirname "$path")"
  # Branch from the current workspace's parent; jj 0.48 would otherwise use
  # revsets.workspace-add (the newest immutable ancestor, root in a repo
  # without a trunk, leaving the agent an empty checkout).
  jj workspace add --colocate --name "$name" -r '@-' "$path" >&2
else
  root=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
  path="$(dirname "$root")/$(basename "$root")-worktrees/$name"
  mkdir -p "$(dirname "$path")"
  git worktree add --detach "$path" HEAD >&2
fi
echo "$path"
