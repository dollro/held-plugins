# Tracker-driven sandbox workers

A repeatable worker fleet for a self-hosted Linux machine: Docker Sandboxes (`sbx`), one omp process and one Itsaplan external agent per worker, with a host-local CLIProxyAPI gateway. The sibling `agent-worker` skill is the operational procedure; `agent-sandbox.md` covers sandbox fundamentals and `autonomous-runs.md` covers issue and review discipline. This is not a hosted multi-tenant control plane.

## Architecture and trust

```text
Itsaplan <--- runner + omp in worker sandbox ---> CLIProxyAPI on host loopback ---> model provider
                  |                                      ^
                  +--> own worktree + repo kit           | client key only in sandbox
                  +--> git host + project MCP            | provider credentials on host
```

Each worker has a unique external-agent identity, tracker key, sandbox, worktree and runner. The owner remains the issue assignee; the issue's Worker field and tracker delegate identify the same agent. Use one branch and one MR per issue. Agents never merge, push shared branches or use production credentials. Human review remains mandatory. The worker may access its worktree, the shared Git metadata and its sandbox-local credentials: a VM is a boundary, not proof that a repository, network service or agent output is trustworthy.

The host gateway binds only to loopback, requires a client key and disables the management API, panel and request-body logging. The sandbox reaches it through `host.docker.internal` with an sbx `localhost:<port>` allow rule; do not put that hostname in `NO_PROXY`. The gateway credential presented by the worker is not the upstream credential. Restrict its permissions, scope and exposure. Git SSH agent forwarding gives the sandbox access to the agent's signing capability even though private-key bytes remain on the host; scope that key and GitLab/API credentials accordingly. Never mount the host Docker socket, SSH directory, or live host omp configuration in a sandbox. The sandbox has its own Docker engine.

**Subscription test mode:** The owner may elect a test using CLIProxyAPI's Claude OAuth login. Anthropic says subscription OAuth is for ordinary use of Claude Code and native applications, and restricts third-party intermediation of Claude credentials. Sending another agent's requests through a proxy may breach those terms and can cause account restrictions; it is not a supported production recommendation. Check current provider terms and choose an authorized API-key route when required. Do not print, copy into git, or place provider credentials in any sandbox.

## Host, project and worker values

- **Host:** Linux account with a working user service manager and persistent user session, usable virtualisation and capacity for each VM and its images. Check `/dev/kvm`, available CPU, memory and disk before creating sandboxes; VPS plans differ. A 12 GiB stack may be refused on a 16 GB host due to the sandbox's memory cap; size from the actual limit rather than assuming it fits. Avoid swapping and overcommitting several stack VMs.
- **Project:** a tracked repository kit, test commands, Git host trust, development-only env files, and the MCP services the repository needs. Host key fingerprints must be verified independently; never weaken host-key checking. A new worktree does not inherit gitignored env files. Copy only approved, scoped development secrets and only after the owner agrees.
- **Local values:** an untracked owner-only file holds worker names, paths, service addresses, ports and model IDs. Secrets belong in separate owner-only files, not in the values file, templates, environment dumps, logs or terminal arguments. Marketplace templates use dummy values only. Do not store local values under a repo unless ignored.
- **Tracker:** enable project MCP, create one external agent and least-privilege role per worker; save the returned key securely when it is first issued. Use the worker's own project MCP key and run ID, not an owner-identity gateway server. The runner injects its key and run ID for the agent; a separately opened interactive omp session does not inherit them and may see 401.

## Operational invariants

1. Set up the host once, then create workers independently. `/sbx` owns sandbox composition; do not fork its generator or edit installed cache kits. Pin contributed kits to a compatible schema: older sbx can silently create a v2/v3 mixture which fails later on `kit add`.
2. Start with the runner stopped and no delegated issue. Set up and validate the gateway, sandbox, worker identity, model routing and git push. Check the actual provider with a bounded inference and tool call; a successful model listing or an existing login file does not prove valid upstream credentials.
3. Each worker uses its own sandbox and worktree. `concurrency: 1` in the runner applies independently to issue and chat feeds; serialize runner-launched omp processes with a shared worktree lock. This lock cannot protect unrelated interactive sessions: do not edit that worktree interactively while the worker runs.
4. Configure a user service and test its stop path. Killing the host-side `sbx exec` alone may leave the runner alive inside the sandbox holding its lock. Verify both runner and child processes terminate, and do not claim safe stop, cancellation or reboot recovery without exercising them. The owner explicitly approves starting or enabling a polling runner because it may immediately claim queued work.
5. Keep the base branch's agent guidance current before delegating. A worker starts from the tracked base, not the host's uncommitted guidance. Only move an issue to review when its required checks really passed; missing or skipped CI is not a green pipeline.
6. Recreation can discard sandbox-local configs and scoped network rules. Re-apply worker configuration and rules deliberately; do not recreate or remove a sandbox without owner approval and a recoverable backup. Do not overwrite user-generated harness kits; rebuild from their maintained selection.

## Failure diagnosis

| Symptom | What to check |
|-|-|
| Mixed kit formats | Inspect the exact SSH kit ref and schema; pin the compatible revision and recreate only with approval. |
| Sandbox policy shows blocked model catalogs | Allow only hosts actually required; unrelated catalog probes do not by themselves prove a failed model call. |
| Tracker run remains queued | Confirm runner is active and uses the instance's actual API base path, including any reverse-proxy prefix; an HTML redirect is not a successful claim. Do not print the key. |
| Interactive omp gets tracker 401 | Runner-provided key/run-ID variables are absent from a manually attached session; do not copy secrets into project files. |
| Runner already holds lock after restart | Inspect processes inside the sandbox. Host-side service state alone is insufficient; terminate only the known managed runner and account for in-flight work. |
| `/v1/models` works but inference fails | Run a bounded live model call; check upstream login, model availability and context/output limits. Expired OAuth refresh requires the owner's login flow. |
| New worker cannot build | Check sandbox memory and disk size, runtime network allowlist, dev env files, the harness selection and proxy/CA propagation into nested containers. |
| Git push fails | Verify the known host key, forwarded SSH-agent socket and the key's authorization; do not disable verification. |

## Verification boundary

A real pilot must create a branch, open a reviewable MR, independently verify the checks and tracker attribution, and leave merge to a person. Then test cancellation, service stop, restart, reboot recovery, credential renewal and multiple workers without shared-worktree races. Use an owner-approved disposable machine or sandbox; never disrupt an existing worker to perform these tests. Until the exact version/configuration has passed those checks on a clean VPS, call the setup a pilot, not a proven one-command deployment.

## Sources

- [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) and [contributed kit format change](https://github.com/docker/sbx-kits-contrib/issues/550).
- [Itsaplan runner](https://github.com/croffasia/itsaplan/blob/main/packages/runner/README.md) and [coding-agent setup](https://github.com/croffasia/itsaplan/blob/main/docs/runner.md).
- [CLIProxyAPI configuration](https://github.com/router-for-me/cliproxyapidocs/blob/main/docs/en/configuration/basic.md) and [Claude login](https://github.com/router-for-me/cliproxyapidocs/blob/main/docs/en/configuration/provider/claude-code.md).
- [Anthropic authentication and credential use](https://code.claude.com/docs/en/legal-and-compliance).
