#!/bin/sh
# omp wrapper of an agent worker: serialises every omp process the runner
# starts (issue runs and chat answers) on one worktree lock. A second process
# waits here, and the wait counts against the runner's task timeout.
# It does not cover an interactive `sbx exec ... omp` on the same worktree:
# do not edit that worktree by hand while the worker runs.
CFG="${HOME:?}/.config/omp-worker"
IFS= read -r REAL < "$CFG/real-omp" || { echo "omp wrapper: not prepared" >&2; exit 64; }
exec flock --exclusive --close "$CFG/worktree.lock" "$REAL" "$@"
