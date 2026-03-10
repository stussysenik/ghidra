#!/usr/bin/env sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
worktree_dir=${1:-"$repo_root/.zig-cache/upstream-ghidra-master"}

git -C "$repo_root" fetch origin master

if git -C "$worktree_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    printf '%s\n' "$worktree_dir"
    exit 0
fi

mkdir -p "$(dirname "$worktree_dir")"
git -C "$repo_root" worktree add "$worktree_dir" origin/master
printf '%s\n' "$worktree_dir"
