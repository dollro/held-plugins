---
name: agent-worker
description: "Set up, check and operate tracker-driven omp workers in Docker Sandboxes with a host-local CLIProxyAPI gateway, isolated worktrees and Itsaplan delegation. Use for a repeatable single host or VPS worker fleet."
disable-model-invocation: true
---

# Agent worker fleet

Build a host-local CLIProxyAPI gateway and one Itsaplan-driven omp worker per Docker Sandbox. Invoke `/agent-worker` in Claude Code or `/skill:agent-worker` in omp; text after the invocation is the request. This skill uses `scripts/` relative to its own directory; the sibling `sbx` skill owns sandbox creation. Read `../engineering-standards/references/agent-workers.md`, `agent-sandbox.md` and `autonomous-runs.md` before operating. The worker fleet is a pilot until the recovery checks below pass on the target host.

## Safety and approval

- The owner chooses where unattended work runs and approves starting each worker. A polling runner can claim existing queued work immediately. Do not enable or start it just because setup succeeded. Use AskUserQuestion in Claude Code or `ask` in omp for the one launch decision.
- Separate worktree, sandbox, tracker identity and key per worker; one task at a time per worktree. Keep the owner as assignee. A person reviews and merges. Do not change production or use production secrets in a sandbox.
- CLIProxyAPI on loopback retains upstream credentials on the host. The sandbox gets a gateway client key only. Do not put secrets in the values file, repo, command arguments, logs or skill output. Never dump config files holding credentials. Never mount the host Docker socket, host agent configuration or SSH directory, and do not relax SSH host-key checks.
- The owner chose subscription login for the test setup. Anthropic restricts third-party use/intermediation of subscription credentials: review [current terms](https://code.claude.com/docs/en/legal-and-compliance) and explicitly flag account risk. Do not call this production-supported. Login and credential renewal are interactive: the owner completes them, never the agent.
- Do not recreate, remove, restart or reconfigure an existing sandbox, worker or gateway without the owner's approval. Preserve user files, credentials and uncommitted work. For a new host, use a private untracked values file and separate secret files with restricted permissions.

## Prerequisites

1. Verify host OS, architecture, `/dev/kvm`, user-service manager, available memory and disk; ask the VPS provider about nested virtualisation when unavailable. The sandbox's own engine needs its own disk; `--stack` needs substantially more than the default. The previous pilot's 12 GiB default was refused on a 16 GB host; determine the target's actual limit rather than assuming it fits.
2. Install and log in to Docker Sandboxes and install omp on the host as in `../sbx/SKILL.md`. The owner handles interactive login, SSH host-key verification, key unlock and any `sudo` or user-linger changes. Use a stable user SSH-agent socket; a per-login forwarded socket cannot support a long-lived service. If not in the standard runtime location, set `WORKER_SSH_AUTH_SOCK` to the absolute socket path for prepare, check and start. Pin versions deliberately. Use the current `/sbx` skill's pinned compatible contributed SSH kit; v2 and v3 cannot be safely mixed.
3. Prepare the repo kit, network allowlist, agent guidance, base branch and tests. Use a dedicated worktree per worker, never the main checkout. Authorize only required development secrets before copying ignored env files into a worktree. Register the Git host and other needed MCP servers with the sbx gateway; for tracker-driven runs the Plan MCP identity must be the worker's own, not the owner's gateway identity.
4. In the tracker enable project MCP, create a least-privilege external agent for each worker and securely save its one-time key outside the repo. The owner remains assignee. Confirm issue Worker identity and delegate match, and each issue has explicit acceptance and runnable checks.

## Values and gateway

Copy `templates/values.example.json` to a private location outside the repo and edit it for the host and worker. Use absolute paths, an actual tracker **API base** including any reverse-proxy prefix, model IDs supported by the provider, explicit time and cost limits, and separate owner-only files for the gateway key and tracker key. The runner timeout must exceed the omp time limit. omp's estimated cost cap is not a subscription spending limit. Do not paste either key into chat. Keep `gateway` identical for workers sharing one host; use distinct worker sections/files. Read scripts' error messages and stop on failures; do not silently substitute defaults or bypass checks.

Set `VALUES` to the absolute path of the private values file, and `SKILL_DIR` to this skill's directory. The gateway helper uses `jq` and requires absolute paths without spaces or shell-special characters. Its `install` action checksums the pinned release, creates/reuses the private client key and writes its own service/config without starting it. It refuses to overwrite unmanaged gateway files.

```bash
bash "$SKILL_DIR/scripts/gateway.sh" install "$VALUES"
```

The owner runs `bash "$SKILL_DIR/scripts/gateway.sh" login "$VALUES"` in a terminal and completes the interactive subscription login. For a remote host, forward the documented loopback callback port over SSH; never expose it publicly or copy the login URL into logs. After approval, run `bash "$SKILL_DIR/scripts/gateway.sh" start "$VALUES"`; leave it disabled at boot until recovery is tested.

The gateway binds `127.0.0.1`, requires a client key, disables management endpoints and request-body logging, and retains upstream credentials on the host. Run `bash "$SKILL_DIR/scripts/gateway.sh" check "$VALUES"`, then `bash "$SKILL_DIR/scripts/gateway.sh" smoke "$VALUES"` for a bounded live inference. Before sending a client key, the helper uses `systemctl`, `ss` and `/proc` to verify that the managed service's verified executable owns the loopback listener; it fails closed if it cannot. A model list or an existing login file alone does not prove inference.

## Create and prepare each worker

1. Create a named worktree from the repository's current base branch and an omp sandbox with the sibling `/sbx` skill. Use `--agent omp --stack --path <worktree>` with the project kit and the approved harness selection. The sandbox name follows the first workspace. A sandbox cannot share another sandbox's worktree. If the host credential binding required by `/sbx` is absent, follow its preflight; never change binding or credentials silently.
2. Apply sandbox-scoped network rules for the tracker host and `localhost:<gateway-port>`; the sandbox reaches the latter via `host.docker.internal`. Keep the proxy path intact: do not add that name to `NO_PROXY`. Rules can be lost on recreate. Use `sbx policy ls <sandbox> --wide` to verify the actual hosts and ports.
3. Prepare the runner and omp routing with `bash "$SKILL_DIR/scripts/worker.sh" prepare "$VALUES"`. The helper operates on an existing sandbox; it does not create or recreate it, but `sbx exec` may start a stopped sandbox. It applies the tracker and gateway network rules, installs the pinned runner, configures omp and a disabled host user service, and transfers the worker's keys without printing them. If it refuses an existing `.mcp.json`, ask the owner before setting `WORKER_MCP_MERGE=1`; never paste credentials into the project config. The runner's two feeds can each run work despite `concurrency: 1`; serialize omp invocations per worktree and avoid parallel interactive sessions.
4. Run `bash "$SKILL_DIR/scripts/worker.sh" check "$VALUES"`; use `WORKER_CHECK_LIVE=1` for its bounded live inference. Also verify a tool-use cycle, the worker's tracker identity and project access, and `git fetch` / `git push --dry-run` through verified host keys and the forwarded SSH agent. Use a throwaway directory for tool probes. Do not infer login freshness from `/v1/models`.
5. Obtain explicit owner approval, then set `WORKER_START_APPROVED` to the exact worker name and run `bash "$SKILL_DIR/scripts/worker.sh" start "$VALUES"`. This can claim queued work immediately. Delegate one unblocked, self-contained test issue to the matching worker. Observe tracker attribution, branch, MR and checks. Do not mark a missing or skipped pipeline as green.

## Operation and recovery

- The helper's `check` is a preflight, not a replacement for live inference, a successful delegated issue, or recovery testing. A 401 in an independently opened omp session can mean the runner-only tracker variables were not supplied; it does not by itself prove the delegated session lacks access.
- Stop with `bash "$SKILL_DIR/scripts/worker.sh" stop "$VALUES"`; the helper attempts to stop the sandbox-side runner and its children, not only host `sbx exec`. Confirm the actual sandbox processes stop before restarting. Verify cancellation separately; do not claim a clean stop if in-flight work remains. `restart` also requires explicit `WORKER_START_APPROVED`.
- Test service restart, host reboot recovery and credential renewal on an owner-approved disposable system. Preserve sandbox-local worker configuration and reapply network rules after an approved recreation. Never edit generated harness kits; rebuild from the reviewed selection.
- `sbx exec` reads standard input; use `</dev/null` when invoked from a script that is itself supplied over SSH, unless deliberately sending input. A stopped sandbox may start when accessed. Blocked model catalog probes may be unrelated; diagnose the actual required service before adding hosts.
- After a run, independently inspect the MR, checks and tracker state. Failed or absent checks remain unresolved. Human review and merge are required; no automatic merge or direct push to shared branches.

## Output

Report what was configured, versions, the worker identity and sandbox, the commands and results actually checked, and what remains unproven. Never report OAuth URLs, keys, tokens, env contents or secret-bearing config. Do not promise a fresh-VPS deployment works until it has actually been exercised.
