# Setup on Debian

Lundström's `install.sh` is macOS only; do not run it. Reproduce its steps by hand. The blockout skill itself runs on Linux unchanged because it works through Blender's own Python.

## 1. System packages

```bash
sudo apt install git curl ffmpeg
# Node.js >= 22 for HyperFrames (Debian's package is often older): use nvm or NodeSource
node -v
```

## 2. Blender and the MCP add-on

1. Unpack the official Blender 5.1+ tarball (5.2 LTS recommended) to `~/opt/blender-5.2` and link it: `ln -s ~/opt/blender-5.2/blender ~/.local/bin/blender`. The Debian package is too old.
2. Preferences > System: switch on **Allow Online Access** (the add-on does not start without it).
3. Get Extensions > Repositories > + > Add Remote Repository: `https://lab.blender.org/`
4. Install and enable "MCP" (maintainer Blender Lab). In its preferences switch on **Auto Start**, keep port 9876.

The official add-on (source `projects.blender.org/lab/blender_mcp`) is not the unofficial PyPI package "blender-mcp".

## 3. MCP server, skills, Python for the scripts

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
uv tool install --force "git+https://projects.blender.org/lab/blender_mcp.git#subdirectory=mcp"
python3 -m venv .venv && .venv/bin/pip install opencv-python numpy   # for scripts/

# Claude Code
claude mcp add --scope user blender -- ~/.local/bin/blender-mcp
mkdir -p ~/.claude/skills && cp -R claude-blender-setup/skills/* ~/.claude/skills/

# omp: add the server with /mcp add (User level, command ~/.local/bin/blender-mcp),
# or use the per-project .mcp.json below, which both harnesses read
mkdir -p ~/.omp/agent/skills && cp -R claude-blender-setup/skills/* ~/.omp/agent/skills/
```

HyperFrames: install the hyperframes plugin (see the motion-craft README).

Per-project alternative to user scope, `.mcp.json`:

```json
{"mcpServers": {"blender": {"type": "stdio", "command": "${HOME}/.local/bin/blender-mcp", "args": []}}}
```

## 4. DaVinci Resolve

Blackmagic officially supports Rocky Linux; on Debian use the official `.run` installer or package it with the community script MakeResolveDeb. Verify the route at install time. Consequences of the free Linux version:

- Convert every Seedance take to DNxHR HQ before import (`finishing-costs-legal.md`).
- If ProRes 4444 does not import, render HyperFrames overlays as PNG sequence.

## 5. Security

Blender MCP runs Python written by Claude with your rights. Use a separate user account or VM, mount only the project folder, keep API keys out of the project (environment variables).

## 6. Verify

Open Blender, start a new agent session (Claude Code or omp) in the project folder, allow the `blender` server, then (in omp: `/skill:thomas-blender-blockout …`):

```
/thomas-blender-blockout check the setup, then build the example meeting shot and load it into Blender
```

Expected: Blender version reported via `run.doctor()`, a 10 s example shot loads; space plays, N shows the "Blockout" sidebar tab. Also: `npx hyperframes doctor`, `ffmpeg -version`, `node -v`.

## 7. Troubleshooting

| Symptom | Fix |
|---|---|
| No Blender tool | New session in the project folder, allow the server, check `claude mcp list` (omp: `/mcp list`); load `execute_blender_code` via tool search |
| Cannot reach Blender | Blender open, Allow Online Access on, add-on started (Preferences > Add-ons > MCP > Start) |
| Port 9876 in use | Other port in the add-on, then `claude mcp add --scope user -e BLENDER_MCP_PORT=9877 blender -- ~/.local/bin/blender-mcp` (omp: set `BLENDER_MCP_PORT` in the server's `env`) |
| `blender-mcp` not found | `~/.local/bin` on PATH? `uv tool dir --bin` |
| Skill missing | New session; check `~/.claude/skills/<name>/SKILL.md` (omp: `~/.omp/agent/skills/<name>/SKILL.md`) |
| HyperFrames errors | Node >= 22, FFmpeg present, `npx hyperframes doctor` |
| Resolve shows no picture | H.264 unreadable in the free Linux version: convert to DNxHR |
| Examples reference `anna.png` | Images are not shipped; use your own references |
