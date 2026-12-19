---
name: spot-director
description: "Drives the agent-led production of photoreal AI commercials: brand and story spots, physical-product ads, and SaaS spots that mix real software UI with AI scenes, using a Blender blockout, Nano Banana or Seedream, Seedance 2.5 (fal, Higgsfield, Artlist), HyperFrames and DaVinci Resolve on Debian. Contains the full manual, a gated workflow, shot files and screen-replacement scripts; generation runs through shot-forge, the final check through motion-qa. Use for any AI commercial, advertising spot, brand film, product video, SaaS spot, demo video, Seedance prompt, video blockout, screen replacement, look frame, character sheet, or when a generated shot drifts, looks fake or the display does not hold. Not for motion-graphics launch films built from a narrative.md (motion-director), not for generated B-roll inside such a film (shot-forge), not for checking delivery files or exporting clips per beat (motion-qa), not for the story itself (story-craft:narrative)."
---

# spot-director

Render the software, generate the world. No generative model draws UI, text, numbers or logos: it changes labels and states, and every UI change would cost new generations. The film is directed as a grey Blender blockout first; the video model only executes it.

Two spot types share one workflow:

- **Live-action spot** (brand, story, physical product, no screen content): skip phases 2 and 8 and read `references/live-action-spots.md` first.
- **SaaS / UI spot** (real software on screen): all phases apply.

This skill is the manual. SKILL.md is the control layer; the chapters are in `references/`. Read the chapter named in a phase before doing that phase.

## Pipeline

| Part | Tool | Output |
|---|---|---|
| Camera, timing, positions | Blender blockout (skill `thomas-blender-blockout` via the `execute_blender_code` tool of the `blender` MCP server) | `reference.mp4`, plates, display corners |
| Person, place, light | Image model (Nano Banana 3 / Pro, Seedream 5.5) | Look frame, sheets, location master |
| Live-action scene | Seedance 2.5 | Take with blank display |
| UI, text, logo | HyperFrames | UI render, overlays, endcard |
| Assembly | `scripts/screen_insert.py`, DaVinci Resolve | Finished spot |

## Hard rules (MUST)

1. No paid generation without the human's explicit yes for that exact run. Before asking, state model, resolution, seconds and estimated cost (shot-forge with `"approval": "per_run"`).
2. The shot file (TOML) is the source of the blockout. Note -> edit file -> build -> look -> load. Never patch the built scene.
3. Look at every contact sheet, plan and QA sheet yourself before showing anything. The automatic check misses picture faults.
4. Never let a model render text, UI, numbers, prices or logos. They come from HyperFrames or Blender.
5. Diagnose before re-rolling: shot-forge's critique names the fault, its layer (plan, blockout, reference, prompt, generation, edit, pipeline) and exactly one change per new draft. Re-roll an identical prompt only for acting variance.
6. Draft at 480p first. 1080p only for approved drafts.
7. Never ask for, display or store passwords or API keys. Keys via environment variables.
8. Every take (prompt, references, model, seed, cost, verdict) is logged in `gen/takes.md` with its critique in `gen/critiques/`; every approval goes into `shotlist.yaml`. Report failed takes and costs honestly.
9. Use only own, licensed or self-generated references. Never upload film-still databases (ShotDeck) to a model.

## Workflow with gates

| # | Phase | Read first | Agent does | Output | Gate (human) |
|---|---|---|---|---|---|
| 0 | Brief | `references/principles-and-tools.md`, for live-action spots `references/live-action-spots.md` | If story-craft's `intake.md` or a reviewed `narrative.md` exists, take audience, claim, proof and the cut from there and ask only what is missing. Otherwise ask in one round: software and one core feature, audience, platform and formats, length, language and voice, brand assets, budget, music yes/no | `brief.md` | Brief approved |
| 1 | Shotlist | `references/project-structure.md` | Type each shot (real, bridge, ui, endcard, packshot); group shots into generations of whole seconds, 4 to 30 s | `shotlist.yaml` (see `examples/shotlist.yaml`) | Shotlist approved |
| 2 | UI first (UI spots only) | `references/ui-hyperframes.md` | Build the UI render before live action: it fixes display aspect and start state | `ui/renders/` | UI texts and states approved by product owner |
| 3 | Blockout | `references/blockout.md` | Intake round, beat table, TOML, check, build, inspect sheets, load; render `reference.mp4` on request; export display corners | `output/<gen>/` | Blockout approved in viewport or on sheets |
| 4 | Look and references | shot-forge `references/image-prompts.md` | look.yaml; then shot-forge makes the reference stills: plate -> location master, one sheet per person and state, product from real photos | `refs/` | Each image approved |
| 5 | Generation spec and draft | shot-forge `references/prompting-blockout.md` | Hand the generations to **shot-forge** in shotlist mode: `gen/shots.json` (one entry per generation, prompt from the blockout skeleton), `validate_shots.py --shotlist`, budget, run approval, 480p draft | `gen/` | Budget and each run approved |
| 6 | QA | shot-forge `references/failure-modes.md`, `references/agent-playbook.md` | shot-forge's critic: `qa_sheet.py` against the blockout, critique with layer, one change per draft; then the human checks in the acceptance table | `gen/critiques/`, `qa/` | Draft approved |
| 7 | Final | shot-forge `references/providers.md` (Seedance profile) | 1080p for accepted drafts only (fal: finalise via `draft_id` within 14 days), judged as its own take | `gen/` | Final take approved |
| 8 | Screen replacement (UI spots only) | `references/screen-replacement.md` | Test grid first, then real UI; fallback manual planar track in Resolve | `conform/` | Composite invisible at normal speed, text readable on a phone |
| 9 | Finishing and check | `references/finishing-costs-legal.md`, motion-qa | DNxHR conform, grade, grain, sound, loudness, AI label, export per format; then **motion-qa** checks every delivery file with a fresh reviewer (render checks per format, AI label, screen composite, claims) and, when a deck plays the spot, exports `delivery/clips.json` | `delivery/`, `qa/review-<date>.md` | No open P0 from motion-qa; final approval on target device |

Setup on Debian: `references/setup-debian.md`.

Copy this checklist into the project's `shotlist.yaml` notes or your reply and tick it off per generation:

```
- [ ] 0 brief approved
- [ ] 1 shotlist approved (generations in whole seconds, 4-30 s)
- [ ] 2 UI render approved (texts and states match the product)
- [ ] 3 blockout approved (sheets inspected: four display corners free, display >= 40 % of frame width, 180-degree line held)
- [ ] 4 look frame + sheets approved (checked against blockout silhouette and real product)
- [ ] 5 gen/shots.json valid, budget and run approved (model, resolution, seconds, cost stated) -> 480p draft
- [ ] 6 QA: qa_sheet.py OK, critique with layer written, one change per draft
- [ ] 7 1080p final approved
- [ ] 8 screen insert: grid test without drift, UI readable on a phone
- [ ] 9 finishing: exported per format; motion-qa review without open P0 (loudness per platform, AI label, composite, claims)
```

**Terms.** *Generation* = one Seedance run (one `reference.mp4`, whole seconds). *Shot* = one cut inside it. *Take* = one result file of a generation. *Bridge shot* = live-action shot with a blank screen that later receives the real UI.

## Rules that save the most money

- **Display shots: locked camera, short (2 to 4 s), f/8, display blank and neutral grey.** Movement toward the screen is added in the edit as a digital zoom. A lost track costs a new generation.
- **Shots with the same person in the same place go into one generation** (up to 30 s, hard cuts inside the blockout). This keeps face, clothes and room consistent.
- **One location image per place**, made from the grey blockout plate. Several images of one place contradict each other.
- **Every reference has exactly one job** plus one sentence on what to ignore. As few as possible: 3 to 6 for a SaaS spot, never more than 12.
- **The prompt describes what the blockout cannot show:** faces, hands, clothes, light, sound. Camera moves are only named.
- **Anchor light to the person** ("from the window on Mara's right"), not to the frame: after a cut, frame right is a different side.
- **Replace the film-drama style prefix** of `shotlist-director-thomas` (backlight, haze) with a commercial look block: haze lowers contrast on the display frame, backlight causes display reflections.

## Dependencies

- Skill `thomas-blender-blockout` by Thomas Lundström (MIT) for blockouts; optional `image-prompt-helper` and `shotlist-director-thomas` from the same package. Not part of this skill. If missing, build scenes with Blender Python following `references/blockout.md`.
- **shot-forge** (this plugin) runs phases 4-7: reference stills, shot specs, budget and run approval, drafts and finals, critiques, take log. Its files live in `gen/` (`references/project-structure.md`).
- **motion-qa** (this plugin) runs the check in phase 9: `render_checks.py --shotlist` per delivery file, the spot checks, and `export_beats.py --shotlist` for a deck.
- The **hyperframes plugin** for UI renders and the endcard (install it as its own plugin, as for motion-director; never copy its files in), FFmpeg, Python venv with `opencv-python numpy` for the scripts.

## Files

| Path | Content |
|---|---|
| `references/principles-and-tools.md` | Principles, roles, tool chain, platform vs API |
| `references/live-action-spots.md` | Story, spots over 30 s, characters and voices, story variants of places, product hero, film looks, sound design, action and AI-native shots |
| `references/setup-debian.md` | Installation, verification, troubleshooting |
| `references/project-structure.md` | Folder layout, shotlist schema, naming, handoff formats, example spot |
| `references/blockout.md` | Scene briefing, blockout rules, checks, blockout API |
| `references/ui-hyperframes.md` | UI shots, one render for two shots, endcard |
| `references/screen-replacement.md` | Corner points, test grid, insert, fallback |
| `references/finishing-costs-legal.md` | Conform, sound, loudness, costs, legal |
| `references/agent-playbook.md` | Status model, acceptance table, session organisation |
| `scripts/corners.py` | Run it with `blender -b`: display corners per frame as JSON |
| `scripts/screen_insert.py` | Run it: perspective UI insert with tracking, test grid, grading parameters |
| `examples/` | shotlist.yaml, look.yaml, two shot files, `gen/shots.json` with two finished prompts, a HyperFrames UI (German demo data) |
| shot-forge `references/` | `image-prompts.md` (look frame, location master, sheets), `prompting-blockout.md` (Seedance block order, display sentence, references, templates), `failure-modes.md` (symptom -> cause -> fix -> layer), `providers.md` (Seedance profile, prices) |
| `<plugin>/scripts/` | `validate_shots.py` (shots.json against shotlist.yaml), `qa_sheet.py` (take vs blockout sheet + ffprobe check, exit 1 on mismatch) |
| `evals/scenarios.md` | Test scenarios to check the skill after changes |

## What is tested

Blockouts, UI render, corner export, screen insert and QA script ran on Linux; the insert was measured on a synthetic scene. Image and video prompts follow documented creator practice (Lundström: 47 s ad in three Seedance generations, about 32 USD) but the SaaS prompts here were not yet run in a paid generation. Say so on first use and record results in `learnings.md` in the project.
