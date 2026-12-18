# Agent playbook

## Contents
- Status model
- Approval requests
- Acceptance per take
- Diagnosis record
- Session organisation

## Status model

Each generation in `shotlist.yaml` moves through `concept -> blockout -> refs -> prompt -> draft -> final -> comp -> done`. Advance only when the phase gate in SKILL.md is met. Log every approval as `{what, by, date}` under `approvals`.

## Approval requests

Before any paid run, ask in this form and wait for a yes:

```text
Run: <generation> draft <n>
Model: Seedance 2.5 via <provider>, <resolution>, <seconds> s, audio <on/off>
References: <tags in upload order>
Prompt: prompts/<gen>_v<n>.txt (change since last draft: <one change>)
Estimated cost: <USD>
```

## Acceptance per take

Run `python3 scripts/qa_sheet.py output/<gen>/reference.mp4 gen/<take>.mp4 qa/<take>.jpg`. Exit code 1 = technical mismatch; fix before anything else. Then inspect the sheet.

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

Write one line per failed draft into `shotlist.yaml` takes (`finding`, `changed`) and a sentence into `learnings.md`:

```text
<take>: <symptom> -> cause <cause> -> layer <blockout|image|prompt> -> change <one change>
```

Only acting variance justifies re-running an identical prompt.

## Session organisation

- One master session holds brief, shotlist and look; one side session per generation for blockout and prompt. Overlong chats make poor decisions.
- Write intake answers (style, camera feel, lenses, aperture, the 180-degree line) as a comment at the top of the TOML so a later session keeps them.
- The project's `CLAUDE.md` names this skill and records project decisions.
- Show a client the blockout and references before any credits are spent.
