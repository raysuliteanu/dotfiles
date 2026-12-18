#!/usr/bin/env bash
# WorktreeRemove hook: undo jj-worktree-create.sh. Forgets the jj workspace
# (which also removes its colocated git worktree) and deletes its directory;
# only deletes directories that are jj workspaces. Claude never calls this for
# subagent/workflow worktrees; those stay on disk until removed by hand.
set -euo pipefail

input=$(cat)
path=$(jq -er '.worktree_path' <<< "$input")
cd "$path"

# The main repository's git directory, found before the worktree goes.
common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)

if [[ -d .jj ]]; then
    jj workspace forget "$(basename "$path")" >&2 || true
    cd /
    rm -rf -- "$path"
elif [[ -e .git ]]; then
    cd /
    git -C "$path" worktree remove --force "$path" >&2
fi

# jj's colocated workspaces are git worktrees with relative paths, which turn
# on extensions.relativeWorktrees; older git (before 2.48, as in some Linux
# containers) then refuses the repository with "unknown repository extension".
# Once the last worktree is gone, turn it off again.
if [[ -n $common ]]; then
    git --git-dir="$common" worktree prune >&2
    if [[ $(git --git-dir="$common" worktree list | wc -l) -le 1 ]]; then
        git --git-dir="$common" config --local --unset extensions.relativeWorktrees || true
    fi
fi
