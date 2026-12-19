# Agent playbook

## Contents
- Status model
- Approval requests
- Acceptance per take
- Diagnosis record
- Session organisation

## Status model

Each generation in `shotlist.yaml` moves through `concept -> blockout -> refs -> prompt -> draft -> final -> comp -> done`. Advance only when the phase gate in SKILL.md is met; `done` needs motion-qa's review of the delivery files without an open P0. Log every approval as `{what, by, date}` under `approvals`.

## Approval requests

shot-forge runs this spot with `"approval": "per_run"`: before every paid run it states model, resolution, seconds, references, the one change and the estimated cost, and waits for a yes (form in shot-forge, step 3). A budget approval alone never starts a run.

## Acceptance per take

shot-forge's critic runs `python3 <plugin>/scripts/qa_sheet.py output/<gen>/reference.mp4 gen/clips/<gen>-t<n>.mp4 qa/<gen>-t<n>.jpg` (exit code 1 = technical mismatch; fix before anything else), inspects the sheet and writes `gen/critiques/<gen>-t<n>.json`. The agent checks below are scored there (spec_match, clean_frame, character, continuity); the human and product-owner checks are this skill's gates.

| Check | Criterion | Who |
|---|---|---|
| Format | Duration, fps, aspect as the blockout | Script |
| Shots | Count and cut points as the blockout | Agent, then human |
| Camera | Path and end position as the blockout | Agent, then human |
| Artefacts | No capsules, stripes, grey geometry, floating text | Agent, then human |
| Person | Face, clothes, hands consistent | Human |
| Product | Shape, colour, material as the original | Human |
| Display | Stable shape, four corners visible, blank | Agent, then human |
| Screen insert | Grid without drift, reflections and sharpness match | Human |
| UI | Texts and states as the real product | Product owner |
| Readability | Main button readable on a phone | Device test |
| Continuity | UI state at end of bridge = start of UI shot | Human |
| Loudness | -14 LUFS social, -23 LUFS TV | Measured |

## Diagnosis record

Each failed draft has its critique (issue with `layer` and `fix`) and a row in `gen/takes.md`. Add one sentence per finding to `learnings.md`:

```text
<gen>-t<n>: <symptom> -> cause <cause> -> layer <plan|blockout|reference|prompt|generation|pipeline> -> change <one change>
```

Only acting variance justifies re-running an identical prompt.

## Session organisation

- One master session holds brief, shotlist and look; one side session per generation for blockout and prompt. Overlong chats make poor decisions.
- Write intake answers (style, camera feel, lenses, aperture, the 180-degree line) as a comment at the top of the TOML so a later session keeps them.
- The project's `CLAUDE.md` names this skill and records project decisions.
- Show a client the blockout and references before any credits are spent.
