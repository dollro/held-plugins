#!/bin/sh
# omp-worker: runs, stops and inspects the tracker runner inside a worker sandbox.
# Installed by `worker.sh prepare` as ~/.local/bin/omp-worker; the host user unit
# calls `run` and `stop`. POSIX sh. Reads only data files under
# ~/.config/omp-worker, never sources them, and never prints the tracker key.
#
#   omp-worker run             start the runner (exit 75 lock held, 78 integrity, 64 not prepared)
#   omp-worker stop [seconds]  stop the runner, then verified managed processes (exit 0 clean, 1 not clean)
#   omp-worker status          exit 0 runner running, 1 nothing running, 2 inconsistent (lock/process mismatch)
#   omp-worker selftest        check the tools this script needs
#
# Process ownership: the runner starts with AGENT_WORKER_MANAGED=<name>.<instance-id>
# in its environment (children inherit it). `stop` signals a process only when it
# is the runner (tag + argv[1] is the pinned cli.js) or descends from a runner or
# from a tagged orphan whose parent is pid 1 or an ancestor of the stop process
# (a subreaper in this exec session). A tagged process anywhere else, for
# example an orphan adopted by an unrelated subreaper, is reported and left
# alone, and the stop then fails instead of claiming a clean result.
set -u

CFG="${HOME:?}/.config/omp-worker"
SELF_PID=$$

rd() { IFS= read -r "$1" 2>/dev/null < "$CFG/$2"; }

load() {
  if rd NAME name && rd CWD cwd && rd URL url && rd CLI cli && rd ID instance-id; then
    TAG="$NAME.$ID"
  else
    echo "omp-worker: not prepared ($CFG)" >&2
    exit 64
  fi
}

# --- process inspection (/proc) -------------------------------------------

ptable() {
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    IFS= read -r s 2>/dev/null < "$d/stat" || continue
    r=${s##*) }
    # shellcheck disable=SC2086
    set -- $r
    case ${1:-} in Z*|X*) continue ;; esac
    printf '%s %s\n' "$p" "${2:-0}"
  done
}

argv1() { tr '\0' '\n' < "/proc/$1/cmdline" 2>/dev/null | sed -n 2p; }

# tagged_pids: processes whose environment carries this worker's tag.
tagged_pids() {
  grep -lazxF -e "AGENT_WORKER_MANAGED=$TAG" /proc/[0-9]*/environ 2>/dev/null |
    sed -n 's#^/proc/\([0-9][0-9]*\)/environ$#\1#p'
}

# ancestors_of_self: this process and its ancestors; never signalled.
ancestors_of_self() {
  ptable | awk -v me="$SELF_PID" '{pp[$1]=$2} END{p=me; while(p>1 && p in pp){print p; p=pp[p]}}'
}

# scan: sets RUNNERS (tagged processes running the pinned cli.js), ROOTS
# (runners plus tagged orphans reparented to pid 1), KILLSET (ROOTS and all
# their descendants), UNVERIFIED (tagged, but outside that set). Own
# ancestry is excluded everywhere.
scan() {
  PT=$(ptable)
  ANC=$(ancestors_of_self)
  RUNNERS= ROOTS= UNVERIFIED=
  TAGGED=$(tagged_pids)
  for p in $TAGGED; do
    case " $ANC " in *" $p "*) continue ;; esac
    [ "$(argv1 "$p")" = "$CLI" ] && RUNNERS="$RUNNERS $p"
  done
  for p in $TAGGED; do
    case " $ANC " in *" $p "*) continue ;; esac
    case " $RUNNERS " in *" $p "*) ROOTS="$ROOTS $p"; continue ;; esac
    pp=$(printf '%s\n' "$PT" | awk -v p="$p" '$1==p{print $2}')
    # Orphans reparent to pid 1 or to a subreaper above this process.
    if [ "$pp" = 1 ]; then ROOTS="$ROOTS $p"; else case " $ANC " in *" $pp "*) ROOTS="$ROOTS $p" ;; esac; fi
  done
  KILLSET=$(printf '%s\n' "$PT" | awk -v seed="$ROOTS" -v anc="$ANC" '
    BEGIN { n=split(seed, a, " "); for (i=1;i<=n;i++) m[a[i]]=1
            n=split(anc, b, " "); for (i=1;i<=n;i++) skip[b[i]]=1 }
    { pp[$1]=$2; ord[NR]=$1 }
    END { do { c=0; for (i=1;i<=NR;i++) { p=ord[i]; if (!(p in m) && (pp[p] in m) && !(p in skip)) { m[p]=1; c=1 } } } while (c)
          for (p in m) if (!(p in skip)) print p }')
  for p in $TAGGED; do
    case " $ANC " in *" $p "*) continue ;; esac
    printf '%s\n' "$KILLSET" | grep -qx "$p" || UNVERIFIED="$UNVERIFIED $p"
  done
}

lock_free() { ( exec 9>>"$CFG/runner.lock" && flock -n 9 ) 2>/dev/null; }

count() { n=0; for _ in $1; do n=$((n+1)); done; echo "$n"; }

# --- run -------------------------------------------------------------------

cmd_run() {
  load
  umask 077
  # Held by the runner process itself for as long as it lives (node does not
  # pass fd 9 on to its children: observed). exec keeps the fd open.
  exec 9>>"$CFG/runner.lock"
  # Bounded wait: a status probe takes this lock for a moment and must not make a start fail.
  flock -w "${OMP_WORKER_LOCK_WAIT:-5}" 9 || { echo "omp-worker: runner lock is held (another runner or a managed process); not starting" >&2; exit 75; }
  rd WANT cli.sha512 || { echo "omp-worker: no recorded runner checksum" >&2; exit 78; }
  GOT=$(sha512sum "$CLI" 2>/dev/null | cut -d' ' -f1)
  [ -n "$GOT" ] && [ "$WANT" = "$GOT" ] || { echo "omp-worker: runner bundle does not match its recorded checksum; not starting" >&2; exit 78; }
  rd ITSAPLAN_API_KEY tracker.key || { echo "omp-worker: no tracker key" >&2; exit 78; }
  export ITSAPLAN_API_KEY
  ITSAPLAN_URL=$URL
  AGENT_WORKER_MANAGED=$TAG
  PATH="$CFG/bin:$PATH"
  export ITSAPLAN_URL AGENT_WORKER_MANAGED PATH
  cd "$CWD" || { echo "omp-worker: workspace missing in the sandbox" >&2; exit 66; }
  printf '%s\n' "$$" > "$CFG/runner.pid.tmp" && mv -f "$CFG/runner.pid.tmp" "$CFG/runner.pid"
  exec node "$CLI" "$CFG/runner.json"
}

# --- stop ------------------------------------------------------------------

signal_set() { # signal; sends to KILLSET members of the latest scan
  for p in $KILLSET; do kill -"$1" "$p" 2>/dev/null || true; done
}

alive_pid() { # running and not a zombie
  IFS= read -r s 2>/dev/null < "/proc/$1/stat" || return 1
  case ${s##*) } in Z*|X*) return 1 ;; esac
  return 0
}

wait_gone() { # seconds, pids...
  t=$1; shift
  while [ "$t" -gt 0 ]; do
    alive=0
    for p in "$@"; do alive_pid "$p" && alive=1; done
    [ "$alive" = 0 ] && return 0
    sleep 1; t=$((t-1))
  done
  return 1
}

cmd_stop() {
  GRACE=${1:-90}
  case $GRACE in ''|*[!0-9]*) echo "omp-worker: grace must be seconds" >&2; exit 64 ;; esac
  load
  scan
  if [ -z "$RUNNERS$ROOTS$UNVERIFIED" ]; then
    if lock_free; then echo "omp-worker: not running"; exit 0; fi
    echo "omp-worker: runner lock is held but no managed process is verifiable; refusing to signal anything" >&2
    exit 1
  fi
  if [ -n "$RUNNERS" ]; then
    echo "omp-worker: asking the runner to finish tasks in flight (up to ${GRACE}s)"
    # shellcheck disable=SC2086
    for p in $RUNNERS; do kill -TERM "$p" 2>/dev/null || true; done
    # shellcheck disable=SC2086
    if ! wait_gone "$GRACE" $RUNNERS; then
      echo "omp-worker: grace elapsed; telling the runner to quit now (second SIGTERM)"
      scan
      # shellcheck disable=SC2086
      for p in $RUNNERS; do kill -TERM "$p" 2>/dev/null || true; done
      # shellcheck disable=SC2086
      wait_gone 5 $RUNNERS || true
    fi
  fi
  scan
  if [ -n "$KILLSET" ]; then
    echo "omp-worker: terminating $(count "$KILLSET") verified managed process(es) left behind"
    signal_set TERM
    # shellcheck disable=SC2086
    wait_gone 10 $KILLSET || { scan; signal_set KILL; sleep 1; }
  fi
  scan
  if [ -n "$KILLSET$UNVERIFIED" ] || ! lock_free; then
    for p in $UNVERIFIED; do
      echo "omp-worker: unverified tagged process $p ($(cat "/proc/$p/comm" 2>/dev/null)), parent $(printf '%s\n' "$PT" | awk -v p="$p" '$1==p{print $2}'): not a runner, not under one, not an orphan of pid 1 or of this exec session; left running" >&2
    done
    echo "omp-worker: NOT clean: ${KILLSET:+still running:$KILLSET }${UNVERIFIED:+tagged but unverified (left alone):$UNVERIFIED }lock_free=$(lock_free && echo yes || echo no)" >&2
    exit 1
  fi
  rm -f "$CFG/runner.pid"
  echo "omp-worker: stopped; no managed process remains and the runner lock is free"
}

# --- status / selftest -------------------------------------------------------

cmd_status() {
  load
  scan
  if lock_free; then LOCK=free; else LOCK=held; fi
  R=$(echo $RUNNERS)
  echo "runner=${R:-none} managed=$(count "$KILLSET") unverified=$(count "$UNVERIFIED") lock=$LOCK"
  if [ -n "$UNVERIFIED" ]; then exit 2; fi
  if [ -n "$RUNNERS" ] && [ "$LOCK" = held ]; then exit 0; fi
  if [ -z "$RUNNERS$KILLSET" ] && [ "$LOCK" = free ]; then exit 1; fi
  exit 2
}

cmd_selftest() {
  bad=0
  for t in node flock sha512sum awk grep sed tr cut sleep git curl; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t"; bad=1; }
  done
  major=$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)
  [ "$major" -ge 20 ] 2>/dev/null || { echo "node >= 20 required (found ${major})"; bad=1; }
  [ -r /proc/self/environ ] && [ -r /proc/self/cmdline ] && [ -r /proc/self/stat ] || { echo "/proc not readable"; bad=1; }
  AGENT_WORKER_SELFTEST=$$ sleep 5 &
  probe=$!
  sleep 0.2
  grep -lazxF -e "AGENT_WORKER_SELFTEST=$$" /proc/[0-9]*/environ 2>/dev/null | grep -qx "/proc/$probe/environ" \
    || { echo "cannot match process environments through /proc"; bad=1; }
  kill "$probe" 2>/dev/null
  [ "$bad" = 0 ] && echo "selftest ok"
  exit "$bad"
}

case "${1:-}" in
  run) cmd_run ;;
  stop) shift; cmd_stop "${1:-}" ;;
  status) cmd_status ;;
  selftest) cmd_selftest ;;
  *) echo "usage: omp-worker run | stop [seconds] | status | selftest" >&2; exit 64 ;;
esac
