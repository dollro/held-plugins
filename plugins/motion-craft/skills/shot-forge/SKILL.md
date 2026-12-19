---
name: shot-forge
description: Generates the footage of a film with whichever video-generation MCP is connected - for motion-director's approved storyboard frames (medium generated) or spot-director's blockout-directed generations - writes shot specs (shots.json), character sheets and reference stills, a budget estimate with 480p drafts before 1080p finals, waits for approval, prompts each take without any visible UI, text or logos, judges every take with a critic loop that names the fault and its layer (accept, revise the prompt, or change approach after 3 failures) and logs every take in takes.md. Use for "generate the shots", "B-roll", "AI footage", "generated video clips", "KI-Video", "run the Seedance draft", "make the clips for frame 1". Not for the film plan, storyboard or motion graphics (motion-director), not for the spot's brief, blockout, screen insert or finishing (spot-director), not for checking finished renders or exporting clips (motion-qa), not for real UI recordings (record the product).
license: MIT
---

# shot-forge

Generated footage carries the human moments a film needs and motion graphics cannot draw: a tired face in a van at dusk, someone home on time. It never carries the product. Screens, numbers and words come from the build (real UI recordings and renders, type set by the director). This skill turns approved plans into accepted takes, within a budget the user approved, and stops wherever it would otherwise guess.

## Two modes

| | Storyboard mode (default) | Shotlist mode (`"mode": "shotlist"`) |
|---|---|---|
| Called by | motion-director, after the storyboard is approved | spot-director, after the blockout and references are approved |
| One entry in shots.json | one shot `S01` for one `generated` or `mixed` frame, 2-10 s | one generation (`office`) of the shotlist, 4-30 s whole seconds, several cuts (`covers`) |
| Camera and timing | in the prompt, in film words | the blockout `reference.mp4`; the prompt only names moves |
| Prompting | `references/prompting.md` | `references/prompting-blockout.md` |
| Approval | budget cap (`"approval": "budget"`) | every paid run (`"approval": "per_run"`) |
| Shots directory | `motion/shots/` | `<spot>/gen/` |

Files, relative to the shots directory:

```
shots.json                 entries, one file per cut or spot
characters/<handle>.md     character + continuity sheet (spot-director keeps sheets in ../refs/)
characters/refs/           approved reference stills
prompts/<id>-t<n>.txt      prompt sent per take
clips/<id>-t<n>.mp4        every take, accepted or not
critiques/<id>-t<n>.json   one critique per take
takes.md                   take log, budget, spend
```

## 0. Gate

Start only when all of these hold; otherwise say which is missing and stop.

| Needed | Storyboard mode | Shotlist mode |
|---|---|---|
| Approved plan | `STORYBOARD.md` of the cut (motion-director) with at least one frame `medium: generated` (or `mixed` with a generated plate) | `shotlist.yaml` approved, each generation's blockout approved with `output/<gen>/reference.mp4` (spot-director phases 1-3) |
| Budget | `intake.md` with a budget for generated footage (story-craft stock-take) | `brief.md` budget (spot-director phase 0) |
| Look | `brand-lock.md` mood and colours; else a neutral look line, flagged | `look.yaml`, copied verbatim into every prompt |

## 1. Shot specs

Write `shots.json` (`schemas/shots.schema.json`).

- **Storyboard mode:** per `generated` or `mixed` frame one or more shots: `id` S01, S02, … in film order; `beat` and `frame` from the storyboard; `subject`, `action`, `camera`, `light`, `duration_s` (2-10, the length used in the edit), `references`, `prompt`, `continuity`, `max_takes` (default 3), `fallback`. Read `references/generated-clips.md` sections 1-3 first. Replace actions models get wrong (hands on devices, typing, readable text, fast motion, physical contact) before they cost a take; split hard shots now, not after a failure.
- **Shotlist mode:** per generation one entry: `id` = generation name, `covers` = its shots in order, `blockout`, `duration_s` = the blockout length, `display: "blank"` for a generation with a bridge shot, the prompt as `prompt_file` (`prompts/<gen>.txt`) built from the blockout's prompt skeleton as in `references/prompting-blockout.md`, `references` with their tags in upload order. Set top level `"approval": "per_run"` and `"resolutions": {"draft": "480p", "final": "1080p"}`.
- **No visible UI, readable text or logos** inside any take. Phones stay in a pocket, face down or below the frame. A display the spot needs is generated blank, neutral grey, all four corners visible, and receives the real UI later (spot-director's screen insert); a frame that needs the product otherwise shows a real UI recording (medium `ui` or `mixed`, composited in the build).

Check:

```bash
python <plugin>/scripts/validate_shots.py motion/shots/shots.json --storyboard motion/<cut>/STORYBOARD.md
python <plugin>/scripts/validate_shots.py gen/shots.json --shotlist shotlist.yaml
```

Fix every `S03 · problem → fix` line before going on.

## 2. Character sheets and reference stills

One sheet per recurring person from `assets/character-sheet.md`: appearance in a fixed order (age and build, two or three face facts, exactly one check mark, hair), wardrobe per scene (plain, no prints or lettering), setting and the scene light line per scene, reference stills, the anchor paragraph, and the continuity table (one row per shot: wardrobe and props state, frame side and eyeline, light, how it cuts from the shot before).

Reference stills come before any clip, each approved on its own: a neutral front still per person; in shotlist mode also the look frame, one location master per place made from the grey blockout plate, one sheet per person and state, and product sheets from real photos only (`references/image-prompts.md`). Each reference has exactly one job plus one sentence on what to ignore; 3 to 6 for a SaaS spot, never more than 12.

## 3. Budget and approval (stop point)

Price the plan before the first take (`references/providers.md`, section 3):

- seconds per take: storyboard mode `duration_s` + 1 (trim margin); shotlist mode exactly the blockout length, plus the reference video's length where the provider counts it;
- with a draft tier, a take is a draft at the draft resolution; each accepted draft costs one more run at the final resolution (or the provider's finalise step);
- three figures: one take per entry, typical (two), cap (`max_takes`, default 3), each with its final runs, plus reference stills;
- the cap against the budget, with the date and source of the price.

Write it into the header of `takes.md` (`assets/takes-template.md`). Show the user, in one message: the entries (id, beat or covered shots, one line each), the character sheets, the budget table. **Wait for approval.** No take before it. A later take that would pass the approved cap needs a new approval.

With `"approval": "per_run"`, also ask before every paid run, in this form, and wait for a yes:

```text
Run: <id> <draft|final> take <n>
Model: <model> via <provider>, <resolution>, <seconds> s, audio <on/off>
References: <tags in upload order>
Prompt: prompts/<id>-t<n>.txt (change since the last take: <one change>)
Estimated cost: <amount> (spent so far <amount> of the cap <amount>)
```

Example (atlas, film-60, prices illustrative): 4 shots for B02 (2), B15 and B16, 22 generated seconds per pass at 0.40 EUR/s → 9.80 EUR for one take each, 18.60 EUR typical, 27.40 EUR at the cap of 3 takes, against an intake budget of 600 EUR. See `examples/atlas/shots/`.

## 4. Provider (stop point)

Use whichever video-generation MCP is connected; check its capabilities (reference image, reference video, first/last frame, max duration, draft resolution and finalise step, aspect, audio, seed, negative prompt, price) with `references/providers.md` and note them in takes.md. Seedance 2.5 has its own profile there.

**No generation MCP connected:** stop after steps 1-3 (specs, sheets, budget with a labelled placeholder price). Tell the user what to connect, or that the director can replace the generated frames (motion, a still, a different plan). Never fake a clip, never present a placeholder as a take.

No API keys in any file; keys stay in the MCP server's configuration or environment.

## 5. Generate

Per entry, in film order:

1. Save the prompt to `prompts/<id>-t<n>.txt`; send it with the parameters (aspect from shots.json, duration, resolution of the tier, references in their tag order, seed if offered, audio off unless the spot's sound comes from the take).
2. Download the clip to `clips/<id>-t<n>.mp4`. Append the take to takes.md the moment it returns.
3. Judge it (step 6) before the next take of that entry.

At most `max_takes` drafts (or takes) per entry (default 3). One change per take; one unchanged repeat at most, and only for acting variance. A final run follows only an accepted draft; judge the final as its own take.

## 6. Critic loop

Judge each take against its entry, the character sheet and the continuity row, after trimming the ends (storyboard mode). In shotlist mode first run

```bash
python3 <plugin>/scripts/qa_sheet.py output/<gen>/reference.mp4 gen/clips/<gen>-t<n>.mp4 qa/<gen>-t<n>.jpg
```

Exit 1 is a technical mismatch (duration, fps, aspect): a pipeline fault, fix before judging. Then compare the sheet row by row: shot count, cut points, camera path, positions. Look at every sheet yourself; the script misses picture faults.

Write `critiques/<id>-t<n>.json` (`schemas/critique.schema.json`):

- `tier` (draft or final); `scores` 1-5 for spec_match, character, continuity, motion, anatomy, clean_frame, light;
- `issues`: criterion, severity (minor: trim or fix in the edit; major: a prompt change or a new take fixes it; blocking: no prompt fixes it), **layer** (where the fix goes: plan, blockout, reference, prompt, generation, edit, pipeline), what is visible and at which second, the exact fix. `references/failure-modes.md` maps symptom → cause → fix → layer;
- `verdict`:

| Verdict | When |
|---|---|
| `accept` | only minor issues; no score at 1; clean_frame 5 (no screen content, letters, logos or blockout geometry; a blank display stays blank). On a draft: approved for the final run |
| `revise_prompt` | one or two major issues in the prompt or reference layer with a named change, and takes left |
| `change_approach` | a blocking issue, a fix in the plan or blockout layer, "looks fake" twice, or the third failed take; set `approach`: `split`, `still_push`, `motion` or `drop` (`references/generated-clips.md`, section 4) |

Judge what is visible, not a mood ("left hand has six fingers at 2.1 s", not "feels off"); on a draft, judge camera, positions, acting and display, not sharpness. Do not critique what the spec did not ask for. A fix in the plan or blockout layer, or a changed approach, goes back to the director and the user; a new approach that would pass the cap needs approval.

## 7. Take log

Every take gets a row in `takes.md`, accepted or not: entry, take, tier, provider, model, prompt (text or `sha256:` of the prompt file), params, seed, cost, verdict, file. Rows are never edited; keep a running spend against the approved cap.

## 8. Hand on

Report per entry: accepted take and file, or the approach that replaced it; spend against the cap. Storyboard mode: accepted clips go to the build through motion-director; screens and type are composited there; "Next: motion-director builds the cut; motion-qa checks the render." Shotlist mode: accepted finals go back to spot-director for the screen insert (phase 8) and finishing.

## Files

- `references/generated-clips.md`: actions to avoid, cuts, continuity, what to do when takes fail
- `references/prompting.md`: prompt order, no-UI rules, revising after a critique (storyboard mode)
- `references/prompting-blockout.md`: prompts that follow a blockout reference video, Seedance block order, display sentence, references and tags, draft procedure (shotlist mode)
- `references/image-prompts.md`: look frame, location master from the grey plate, person and product sheets
- `references/failure-modes.md`: symptom → cause → fix → layer
- `references/providers.md`: finding the connected MCP, capabilities, pricing, keys, Seedance profile
- `assets/character-sheet.md`, `assets/takes-template.md`
- `schemas/shots.schema.json`, `schemas/critique.schema.json`
- `<plugin>/scripts/validate_shots.py` (tests: `test_validate_shots.py`), `<plugin>/scripts/qa_sheet.py` (needs `opencv-python numpy`, ffprobe)
