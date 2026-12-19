# Project structure, naming and handoffs

## Folder layout

```text
<project>/
  .mcp.json        # blender server (optional if registered at user scope)
  CLAUDE.md        # project decisions; points to this skill
  brief.md         # concept, audience, platform, claim
  shotlist.yaml    # single source of truth: durations, status, approvals
  look.yaml        # look in words, copied into every video prompt
  learnings.md     # what worked and what failed, per run
  refs/            # approved images: characters/, props/, locations/, look/
  shots/           # blockout TOML files
  output/<gen>/    # blockout output: reference.mp4, plates, sheets, prompt.txt, references.txt
  ui/              # HyperFrames project and renders
  gen/             # shot-forge, shotlist mode: shots.json, takes.md (log, budget, spend),
                   #   prompts/ (<gen>.txt, <gen>-t<n>.txt per take), clips/ (<gen>-t<n>.mp4), critiques/
  conform/         # DNxHR transcodes, composited displays
  audio/           # WAV stems: dialog/, music/, sfx/
  qa/              # comparison sheets, ffprobe output, review-<date>.md (motion-qa)
  delivery/        # exports per format; beats/ + clips.json for a deck (motion-qa)
```

Templates: `../examples/shotlist.yaml`, `../examples/look.yaml`, `../examples/gen/shots.json`.

## Conventions

- 24 fps, 1920 x 1080 everywhere so no step converts. 9:16 is its own version: own Blender camera, own UI composition, never a crop of 16:9.
- Generation = one Seedance run: whole seconds, 4 to 30 s. Put shots with the same person and place into one generation. Need a shorter shot? Generate longer and trim.
- IDs: shots `S01`, generations by place name (`office`, `meeting`), takes `gen/clips/<gen>-t3.mp4`.
- A shot's optional `beat: B04` names the narrative beat it shows (story-craft). motion-qa's export cuts one deck clip per beat from consecutive shots of that beat; shots without a beat stay out of the deck.
- A reference file name equals its prompt tag, spelled exactly as saved on the platform (typos included).
- Status per generation: `concept -> blockout -> refs -> prompt -> draft -> final -> comp -> done`.

## Handoff formats

| From -> to | Format |
|---|---|
| Blender -> Seedance | `reference.mp4`, H.264, exact generation length, plus first frame PNG |
| Blender -> image model | `plate_s<shot>_<t>s.png`, grey set without figures |
| Blender -> compositing | display corners per frame, JSON (`scripts/corners.py`) |
| HyperFrames -> insert / Resolve | MP4 for insert and full-frame shots; MOV ProRes 4444 with alpha (html/body background unfilled) or PNG sequence for overlays |
| Seedance -> Resolve | archive MP4 as delivered (`gen/clips/`), DNxHR HQ for Resolve; prompt, references, model, seed and cost in `gen/takes.md` |
| Audio -> Resolve | WAV 48 kHz 24 bit, split into dialogue, music, effects |

## Example SaaS spot (30 s, seven shots)

| Shot | s | Content | Type | Generation |
|---|---|---|---|---|
| S01 | 4 | Person at a desk, everyday problem | real | office |
| S02 | 4 | Over the shoulder onto the blank laptop display, locked camera | bridge | office |
| S03 | 7 | Core feature full frame, one click path | ui | HyperFrames |
| S04 | 4 | Team in front of a blank wall display | bridge | meeting |
| S05 | 5 | Result as kinetic type | ui | HyperFrames |
| S06 | 3 | Same person relieved (4 s generated, 3 s used) | real | office |
| S07 | 3 | Logo, claim, URL | endcard | HyperFrames |

S01, S02 and S06 share one 12 s generation; S04 is a 4 s generation. Shot files: `../examples/shots/office.toml`, `../examples/shots/meeting.toml`. The cut S02 -> S03 matters most: S03 starts in the same UI state the display shows in S02. First test of a new setup: only S02 + S03.
