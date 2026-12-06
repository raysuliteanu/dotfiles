#!/usr/bin/env bash
# WorktreeRemove hook: undo jj-worktree-create.sh. Forgets the jj workspace
# (which also removes its colocated git worktree) and deletes its directory;
# only deletes directories that are jj workspaces. Claude never calls this for
# subagent/workflow worktrees; those stay on disk until removed by hand.
set -euo pipefail

input=$(cat)
path=$(jq -er '.worktree_path' <<< "$input")
cd "$path"

if [[ -d .jj ]]; then
    jj workspace forget "$(basename "$path")" >&2 || true
    cd /
    rm -rf -- "$path"
elif [[ -e .git ]]; then
    cd /
    git -C "$path" worktree remove --force "$path" >&2
fi
