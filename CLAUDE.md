# Claude Marketplace

Curated registry of Claude Code plugins (skills + agents) maintained by Held.

## Project Structure

```
.claude-plugin/marketplace.json   ← central registry of all plugins
plugins/<name>/
  .claude-plugin/plugin.json      ← plugin manifest (name, description, version)
  skills/<skill-name>/SKILL.md    ← skill definition (frontmatter + instructions)
  skills/<skill-name>/references/ ← supporting reference docs (optional)
  skills/<skill-name>/resources/  ← resource files (optional)
  agents/<agent-name>.md          ← agent definitions (optional)
```

## Plugin Categories

- **ai-agent-dev-tools** — agentic-engineering, prompt-engineering
- **workflows** — agent-team, brainstorming, engineering-standards
- **product-management** — braindump2prd, prd2issues, prfaq-vision-builder, product-roadmap-3-layers
- **development** — electron-dev, fullstack-engineering, uiux (skills: uiux-journey-spec, uiux-design-system, uiux-visual-uplift, uiux-visual-review, uiux-design-penpot, uiux-design-figma, uiux-image2design, pencil-pen-generator, design-parity), uiux-design-tailwindv4, uiux-design-vue3
- **analysis** — equity-research, investment-memo
- **presentations** — story-craft (skills: stock-take, narrative, story-review), deck-craft (skills: deck-craft, deck-storyline, deck-keynote, deck-exhibits, deck-design-guide, deck-review), motion-craft (skills: motion-director, shot-forge, motion-qa, spot-director)

## Conventions

### Tenant-agnostic

This marketplace serves no specific organisation. Plugins carry no company, team, product or person names, no internal URLs or workspace IDs. Examples use dummy names (e.g. `Acme`, `atlas`, `ACME-123`); organisation-specific settings live in swappable profile files (e.g. `engineering-standards/.../references/profile.md`) with neutral defaults.

### Adding a Plugin

1. Create `plugins/<name>/.claude-plugin/plugin.json` with `name`, `description`, `version`
2. Create `plugins/<name>/skills/<skill-name>/SKILL.md` with frontmatter (`name`, `description`) and instructions
3. Register in `.claude-plugin/marketplace.json` under `plugins[]` with: `name`, `source`, `description`, `version`, `category`, `tags`, `keywords`

### SKILL.md Format

```markdown
---
name: <skill-name>
description: <one-line trigger description>
---

<skill instructions>
```

### Harness compatibility

Plugins must work in Claude Code and in omp (which reads the same catalog and plugin layout):

- Keep one catalog at `.claude-plugin/marketplace.json`; no `.omp-plugin/` copy.
- omp runs skills as `/skill:<name>` and does not substitute `$ARGUMENTS`: a skill that takes an argument says so ("in omp, the text after the command").
- Name both question tools where a skill asks the user: AskUserQuestion (Claude Code), `ask` (omp).
- Subagent dispatch: name both (Claude Code: Agent tool with `subagent_type`; omp: `task` tool). omp rejects a per-call `model` by default and ignores an agent's frontmatter `model`, so never make a skill depend on either.
- Avoid `${CLAUDE_PLUGIN_ROOT}` and hooks; refer to files relative to the skill's base directory.

### Versioning

- Version each plugin independently in both `plugin.json` and `marketplace.json`
- Bump version when changing skill content, not just references

### Commit Messages

Follow conventional commits scoped to the plugin name:
- `feat(<plugin>): <description>` — new features or major content additions
- `fix(<plugin>): <description>` — corrections, alignment fixes
- `chore(<plugin>): <description>` — version bumps, housekeeping
- `fix(marketplace): <description>` — registry-level changes
