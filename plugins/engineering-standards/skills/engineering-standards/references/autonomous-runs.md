# Autonomous and long-running agent work

How to let a coding agent work without someone watching every step, and still trust the result. Based on Anthropic's Claude Code best practices and the linked docs (sources and version notes in `sources.md`, read 2026-10-11). Flags and limits move between releases: check `claude --help` and the docs before writing them into a repo.

## When to let it run

An agent can run unattended when all of these hold:

| Precondition | Why |
|-|-|
| **A check it can run itself** (tests, lint, type check, build exit code, a script that diffs output against a fixture, a screenshot compared with a design) | Without a pass/fail signal, "looks done" is the only stop signal, and the human becomes the verification loop |
| **A self-contained spec, written first** | The run cannot ask; the spec answers the questions before they come up |
| **Isolation** (sandbox or worktree, network allowlist, no production secrets) | Mistakes stay inside a boundary you can throw away |
| **A rollback point** (a branch, commits per step) | Undo is `git reset`, not archaeology |

Keep it interactive instead when the work is exploratory, the end state cannot be checked by a command, or it needs production access or decisions only a person can make.

## 0. The human decides where it runs

Before any unattended run (setting a `/goal`, switching to auto mode or skipped permissions, a headless `claude -p` loop, a fan-out), ask the human with AskUserQuestion (Claude Code) or `ask` (omp) where it runs. Never decide alone, also when a skill or plan suggests autonomous execution (agent-team, prd2issues hand-offs). Options, recommended first:

1. **`sbx` sandbox on a worktree branch** (recommended for unattended runs): full permissions, but contained; network allowlist; no production secrets.
2. **This host session, supervised:** auto mode or Manual, the human watching. No unattended `/goal` outside a sandbox unless explicitly chosen.
3. **Host, unattended, auto mode:** only if the human explicitly accepts the risks: real host files, the user's credentials, the host network.
4. **Not autonomously:** a plan, or supervised steps only.

Record the choice in the handover and in the goal text, as one line: `Autonomous run approved by <human> on <date>: sandbox <name>, branch <branch>`.

**Asked once, at launch,** in the interactive session that starts the run; never again inside it. Inside a run, skip the gate when any of these holds: the session is in an `sbx` sandbox (`$SANDBOX_NAME` set) launched for an autonomous task; it is non-interactive (`claude -p`, `omp -p`); a goal is active (`/goal`); or the handover or goal text carries the approval line.

**During the run, never ask or wait.** No AskUserQuestion (Claude Code) or `ask` (omp), no "shall I…?": a question stalls the loop until the stall or check-in logic stops it. Make the reasonable choice within the spec's constraints, note it, and list open questions and decisions in the final report. If blocked on something only a human can decide, stop cleanly and report. Skills that normally interview or confirm (design-first, braindump2prd, prd2issues confirmation tables, `/sbx harness` selection) use their defaults and record assumptions instead of asking.

## 1. Write the spec, then start fresh

Interview or plan in one session (plan mode, `design-first`, `braindump2prd`), write the result to the issue or a spec file, then start the run in a **fresh session** with clean context. A useful spec:

- names the files and interfaces involved and the existing pattern to follow (`file:line`);
- says what is out of scope;
- ends with an **end-to-end check command** that proves the feature works;
- states constraints that must not change on the way (no edits to tests to make them pass, no new dependencies without a note).

## 2. Make "done" enforceable

Pick how hard the check gates the stop. Each step trades setup for attention:

| Gate | What it is | Use when |
|-|-|-|
| In the prompt | "Run `task check` and iterate until it passes; show the output" | Any task, today |
| `/goal <condition>` | A session-scoped completion condition, judged after every turn | One substantial task with a verifiable end state |
| Stop hook | A script in settings that blocks the turn from ending until it passes | Every session in the repo (or user scope) must pass the same check |
| Reviewer subagent | A fresh context checks the diff against the spec | Before counting the work as done |

### `/goal`

`/goal <condition>` sets one completion condition per session and immediately starts a turn with it as the directive. After each turn a small fast model judges the condition **met**, **not yet met** (Claude keeps going, the reason is its guidance) or **impossible** (goal cleared, failure recorded). The evaluator **reads only the transcript and runs no tools**, so the condition must be provable by Claude's own printed output: "`npm test` exits 0", "`git status` is clean".

```text
/goal all tests in test/auth pass (`task test -- test/auth` exits 0, output shown), lint is clean, no other test file is modified. Stop after 20 turns.
```

- **Condition** up to 4,000 characters: one measurable end state, the stated check, the constraints. Bound it with "or stop after N turns".
- **Permissions:** a goal doesn't change the permission mode. Unattended needs auto mode (or a sandbox with permissions skipped): auto mode removes per-tool prompts, `/goal` removes per-turn prompts.
- **Status and stop:** `/goal` alone shows condition, turns, spend and last reason; `/goal clear` stops it; `/clear` also removes it. It survives `claude --continue` / `--resume` (turn count and spend reset).
- **Stalls:** no tool use for several turns ends the loop with the goal still set. Auth failure, exhausted credit, unrecoverable context overflow or an unavailable model **clear** it; rate or usage limits **pause** it; transient errors retry.
- **Background work** (subagents, background shells) defers evaluation; check-ins come every 30 minutes by default, backing off (`CLAUDE_CODE_GOAL_CHECKIN_MINUTES`, `0` turns check-ins and retries off).
- **Headless:** `claude -p "/goal …" --output-format stream-json --verbose > goal.log` runs the loop to completion; plain text output looks stuck until the end.
- **Needs hooks:** `/goal` is a prompt-based Stop hook, so it needs workspace trust and is unavailable with `disableAllHooks` or `allowManagedHooksOnly`.

### Stop hook: a deterministic gate

`.claude/settings.json` in the repo (committed) or `~/.claude/settings.json`:

```json
{
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/check-before-stop.sh", "timeout": 600 } ] }
    ]
  }
}
```

`.claude/hooks/check-before-stop.sh`:

```bash
#!/usr/bin/env bash
# Blocks the end of a turn until the repo's check passes.
input=$(cat)
# Already continuing because of this hook: let Claude stop once it has tried, avoid loops.
[ "$(jq -r '.stop_hook_active' <<<"$input")" = "true" ] && exit 0
# Nothing changed: nothing to check.
git diff --quiet HEAD && git diff --cached --quiet && exit 0
if ! out=$(task check 2>&1); then
  printf 'task check failed. Fix the cause, do not weaken the check:\n%s\n' "$(tail -n 40 <<<"$out")" >&2
  exit 2
fi
exit 0
```

Exit codes for Stop: **0** lets Claude stop (stdout JSON is applied if present); **2** blocks the stop and feeds stderr to Claude as the reason; **any other** code is a non-blocking error and Claude stops. Instead of exit 2 you can print `{"decision": "block", "reason": "…"}` and exit 0. `stop_hook_active` is `true` when Claude is already continuing because of a Stop hook; after 8 consecutive blocks Claude Code ends the turn anyway (`CLAUDE_CODE_STOP_HOOK_BLOCK_CAP`). Keep the check fast (lint and unit tests, not the full end-to-end suite), or the hook dominates every turn.

Choose: `/goal` for one task's end state, typed per session; a Stop hook for a rule every session must meet; `/loop` for re-running on a time interval; scheduled tasks or cloud routines for work independent of an open session.

## 3. Isolate the run

- **Sandbox first.** A Docker Sandbox (`sbx`) on a worktree branch: its own Docker engine so the agent runs the stack and integration tests itself, a network allowlist from the repo's kit, no production secrets, never the host Docker socket. Setup and audit in `agent-sandbox.md`; start it with `/sbx <type>/<name>` (`/skill:sbx` in omp; `--agent omp` for an omp sandbox), and hand over the task with its "Hand over an autonomous task" section. `sbx run claude` starts Claude with `--dangerously-skip-permissions` by default, and the omp sandbox's launcher forces omp's `yolo` approval mode, which is why the boundary matters. The workspace is a bind mount of real host files: what the agent deletes is gone on the host too.
- **Worktree without a sandbox:** `claude -w <name>` gives an isolated checkout; edits don't collide with your own work, but the agent still has your machine's network and credentials.
- **No production credentials** in the sandbox, the env or MCP configs used by the run. Deploys stay with CI and people.

## 4. Permissions for unattended runs

| Setup | Command | Where |
|-|-|-|
| Auto mode | `claude --permission-mode auto` | Interactive or `-p`; a classifier reviews actions and blocks risky ones. A sandbox adds defence in depth |
| Exact allowlist | `claude -p "…" --permission-mode dontAsk --allowedTools "Read" "Edit" "Bash(task check)"` | CI and scripts: anything not pre-approved is denied, the run never waits |
| Permissions skipped | `--dangerously-skip-permissions` (= `bypassPermissions`) | Only inside a container, VM or sandbox, as a non-root user. Never on the host |

Deny rules apply in every mode. Add `--permission-prompts none` when nobody can answer prompts in a `-p` run, so blocked actions are denied rather than waited on.

## 5. Headless runs and fan-out

`claude -p` runs one prompt non-interactively and exits non-zero on failure:

```bash
claude --bare -p "Fix the failing test in tests/test_auth.py; run it and show the output" \
  --permission-mode dontAsk --allowedTools "Read" "Edit" "Bash(uv run pytest *)" \
  --max-turns 30 --max-budget-usd 5 --output-format json | jq -r '.result'
```

`--bare` skips local hooks, plugins, CLAUDE.md and MCP config, so CI gets the same result on every machine (it needs `ANTHROPIC_API_KEY`). `--max-turns` and `--max-budget-usd` bound the run (print mode only).

**Fan-out over many files:** `/batch <instruction>` splits a change across subagents in their own worktrees. To drive it from a script, generate the task list first, then loop with scoped tools:

```bash
while read -r f; do
  claude -p "Migrate $f to the new API per docs/migration.md. Run its tests. Reply OK or FAIL: <reason>." \
    --permission-mode dontAsk --allowedTools "Read" "Edit" "Bash(uv run pytest $f*)" --max-turns 15
done < files.txt
```

Run it on 2-3 items, fix the prompt from what goes wrong, then run the rest.

### Headless and goal runs with omp

omp is a second agent for the same sandbox (`/sbx --agent omp`); the rules above hold, the knobs differ. Check `omp --help` before writing flags into a repo.

| Need | Claude Code | omp |
|-|-|-|
| One headless turn | `claude -p "…"` | `omp -p "…"` (`--mode json` for events; `--no-title`) |
| Resume a conversation | `--resume <id>` | `--session-id <lowercase uuid>` (opens or creates it), `--continue`, `--resume [id]` |
| Bound the run | `--max-turns`, `--max-budget-usd` | `--max-time <duration>`, `--max-cost <usd>` (print mode exits 3 when the cost cap stops it), `--warn-cost`; no turn limit |
| Approvals | `--permission-mode …`, `--dangerously-skip-permissions` | `--approval-mode always-ask\|always-ask-cached\|write\|yolo`, `--auto-approve`; the sandbox launcher forces `yolo` |
| Read-only turn | `--permission-mode plan` | `--no-tools --tools read,grep,glob` (no bash, no MCP tools) |
| Goal | `/goal <condition>`; a prompt-based Stop hook re-checks it after every turn | `/goal <objective>` interactively, or `omp --goal "<objective>"` at launch (interactive only) |

**A goal is not held open in print mode.** omp continues a goal automatically only in the modes listed in its `goal.continuationModes` setting (default `["interactive"]`; `"rpc"` can be added). `omp -p` is not among them, so a headless `-p` run is one agent run that ends when the agent stops, whether or not the objective is met. Put the proof command and the stop rule in the prompt, bound it with `--max-time` and `--max-cost`, and check the result afterwards (section 8); for a loop that keeps going until the goal is met, run the interactive goal in the sandbox (`sbx run --name <sandbox> -- --goal "<objective>"`). The approval line and the proof requirements of the goal text apply unchanged. omp has no equivalent of Claude Code's Stop hook gate; the rule "done is enforced by a check" is carried by the prompt and the review.

## 6. Rollback points and context hygiene

- **Commit per finished step** on the run's branch. Checkpoints (`Esc Esc`, `/rewind`) restore file edits made by Claude's edit tools only; changes made through Bash or other processes are not captured. Git is the rollback.
- **One task per session.** `/clear` between unrelated tasks; after two failed corrections, clear and restart with a better prompt.
- **Subagents for research,** so reading many files doesn't fill the main context. Put "when compacting, keep the list of modified files and the check command" in CLAUDE.md for long runs.

## 7. Bounded loops

Every unattended loop has an explicit end: a turn or time clause in the `/goal` condition, `--max-turns` and `--max-budget-usd` for `-p`, the Stop hook's `stop_hook_active` early exit, a fixed item list for fan-out. Ask for a final report: what is done, the evidence (command and output), what is open.

## 8. Review before merge

- **Small pull requests** (profile size guide); a long run commits in slices that can become separate pull requests.
- **Writer/reviewer split.** A fresh context reviews the diff against the spec; the writer doesn't grade its own work. Bundled: `/code-review`. Against a spec:

```text
Use a subagent to review the diff on this branch against <spec or issue>. Report only gaps that
affect correctness or the stated requirements: bugs, missing requirements, broken contracts,
security issues. No style preferences, no speculative hardening.
```

  A reviewer asked for gaps will find some; chasing every one leads to over-engineering. Fix correctness gaps, treat the rest as optional.
- **A person reads the evidence and the diff** and runs the check once outside the run before merging. Evidence is faster to review than re-running everything; it does not replace reading the diff.

## 9. Several agents on a shared repo

Rules for every agent that works on a repo other people and agents also use. Put them in the hand-over prompt; the repo's CLAUDE.md can carry them once.

- **One branch and one pull request per issue.** The branch name carries the issue key (`feat/ACME-123-short-name`).
- **Agents never merge** and never push to shared branches (default, integration, release). A person merges after review; fixes and the Draft flag follow Review on the tracker (section 10) and `review-merge-release.md`.
- **Report through the tracker:** when the pipeline is green, the agent moves the issue to the team's review column (e.g. "In Review") and links the pull request. This needs read access to pipelines from where the agent runs; for a sandbox, set up a route at creation (`agent-sandbox.md`, Merge request and pipeline status from the sandbox), and say in the repo's CLAUDE.md which tool the agent uses for it. Findings outside the issue become new issues with the evidence, not code comments and not changes in the same pull request.
- **Shared docs are a merge hotspot.** Parallel branches that edit the same large doc file conflict, worst when one of them splits or moves it. Agents keep doc changes in a separate last commit (easy to redo on top of the other branch), and the pull request that moves or splits docs merges first.
- **Parallel CI changes conflict as a rule.** Pull requests that all touch the pipeline file, the task runner file and the CI docs collide even when their goals differ. Order them in the tracker with `blocks` links before they start, keep each small, and land the big rewrite last, rebased on the others.
- **Time box and heartbeat.** Every agent gets an explicit time box in the prompt. It commits and pushes before it starts a long check, so finished work is never lost to a stalled session.
- **Check state, don't wait on the agent.** The person or orchestrator looks at the agent's worktree, branch and pipeline (`git -C <worktree> status`, `git log`, the pull request's checks) rather than waiting for a reply.
- **The tracker is the shared state; `ask` is the direct line.** Issue state, pull requests and pipelines are what host and sandboxed agents both read, and what survives a session. To give a sandboxed agent a task or a follow-up and read its answer, the host session or orchestrator runs `sandbox.sh ask <sandbox> "<prompt>"` (`/sbx ask`): a headless turn inside the sandbox that resumes the same session, so the agent keeps context across prompts. It refuses while an interactive session works in the same sandbox, unless read-only. The other routes (SSH, cross-session messaging, channels) and their limits are in `agent-sandbox.md`, Reach the agent from the host.

## 10. Who works which issue: the Worker field

With more than one agent on a repo (typically one sandboxed agent and one session on the host), each issue says which agent works it. Names, the field and the issue type are in the profile (E5).

- **The owner stays assignee** of every issue. A text custom field `Worker` names the AI agent that works it: one name for the sandbox agent (e.g. `atlas`), one for the host session (e.g. `host`). The assignee answers for the result; the Worker field only routes the work.
- **Worker names appear nowhere else in issue text** (not a common word, product or tool name), because "grab your issue" starts with a plain text search for the name.
- **Production access goes to the host worker:** deploys, production env files and the production database are never the sandbox agent's work.
- **No Worker → the owner's to hand out.** An agent never picks up an issue whose Worker is empty or another agent's name.
- **Work that needs both agents is split into two issues,** one per Worker, linked with a `blocks` link when one must finish first (e.g. the host session sets up a credential, the sandbox agent builds on it).
- **New issues get the issue type that carries the field** (profile: issue type id); on another type the field does not exist and the issue cannot be routed. An agent that creates an issue sets the type and a Worker.
- **Columns by state type, not by name.** Agents move issues by the column's state type (backlog, unstarted, started, completed, canceled), never by the column's display name; names differ per project. The one named column agents need is the review column (profile).

### Tracker delegation

A tracker can enqueue work directly for a named external agent instead of requiring an agent to search for its own next issue. For an Itsaplan + omp + Docker Sandboxes fleet, use the sibling `agent-worker` skill and `agent-workers.md`. The owner assigns the issue's Worker field and delegate to the same worker; the issue must be unblocked and have a self-contained spec and executable checks. Each worker has its own identity, sandbox and worktree. Keep the owner as assignee.

Starting a polling runner can immediately claim queued work, so get the owner's approval first. Runner concurrency may be per feed: serialize worktree access across issue and chat runs, and don't share a worktree with interactive sessions. Do not equate a reported run success with a green pipeline or an approved MR. A person reviews the result and merges.

### "Grab your issue"

When told to "grab your issue", the agent picks its next issue itself:

1. **Candidates:** search the tracker for its own Worker name. Text search only gives a candidate list.
2. **Confirm:** read each candidate and keep it only if the `Worker` field is exactly its name.
3. **Drop** issues in a completed or canceled column, and issues blocked by one that is not done yet: an inward `blocks` link, or a description saying it starts after another issue.
4. **Skip** issues in the review column, unless their review asks for fixes (then the fixes are the work).
5. **Take the highest priority;** an issue the agent already started comes first.
6. **Say which issue it took and why** (one line: key, priority, what was dropped), then move it to a started column and branch from the integration branch.

### Review on the tracker

The review of an agent's pull request lands on the issue, not only on the pull request, because the sandboxed agent reads the tracker:

- **The reviewer comments on the issue** `Review of !NN: <verdict>` (or `#NN` on GitHub), followed by the fixes needed before merge. Leftovers become new issues. If fixes are needed, the reviewer marks the pull request Draft.
- **The agent pushes the fixes** on the pull request's branch, waits for a green pipeline and replies under that comment `Fixes applied in <commit>`. It never removes Draft.
- **The reviewer re-checks** and removes Draft; a person merges. The issue moves to completed with the merge, not before.
