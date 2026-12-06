#!/usr/bin/env bash
# WorktreeCreate hook: give isolated agents a jj workspace (colocated with a git
# worktree) instead of a plain git worktree. Outside jj repos, fall back to
# `git worktree add`. Prints only the created path on stdout.
#
# Input carries `name` (a slug), not a path: we choose the location. It must be
# outside the repo, or git resolves it to the main checkout and Claude refuses it.
set -euo pipefail

input=$(cat)
cwd=$(jq -er '.cwd' <<< "$input")
name=$(jq -er '.name' <<< "$input")
cd "$cwd"

if root=$(jj root 2> /dev/null); then
    path="$HOME/.claude/worktrees/$(basename "$root")/$name"
    mkdir -p "$(dirname "$path")"
    # Branch from the current workspace's parent, as before; jj 0.48 would
    # otherwise use revsets.workspace-add (the newest immutable ancestor).
    jj workspace add --colocate --name "$name" -r '@-' "$path" >&2
else
    root=$(git rev-parse --show-toplevel)
    path="$HOME/.claude/worktrees/$(basename "$root")/$name"
    mkdir -p "$(dirname "$path")"
    git worktree add --detach "$path" HEAD >&2
fi
echo "$path"
