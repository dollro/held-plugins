# Blockout in Blender

## Contents
- Why the blockout matters
- Describing a scene for the blockout
- Rules
- Checking the sheets
- Blockout API
- Export

## Why the blockout matters

A video model copies camera, timing and position from the reference video. Whatever is wrong there is paid for and comes back wrong. The look of the blockout is thrown away; its motion is not.

## Describing a scene for the blockout

Run `/thomas-blender-blockout` with the scene description. The skill first asks one round of questions with defaults (style, structure, length, aspect, camera feel, lenses, depth of field, place, dialogue, references). Never skip it. Then it writes a beat table, the TOML file, builds, inspects and loads.

Weak: "Woman sits at a laptop in an office, cinematic."

Strong:
> Professional commercial, 16:9, 24 fps, 12 seconds, three hard cuts, one room. Mara sits at the desk facing north, window on her right, laptop in front of her. All cameras east of her eye axis. S01, 4 s: 50 mm, medium wide, front right, seated eye level, 15 cm push in, no shake, f/2.8. S02, 4 s: over her right shoulder onto the laptop display, 50 mm, tripod, f/8, all four display corners clear. S06, 4 s: 85 mm, close, f/2.8, 10 cm push. The display is its own object in 16:9.

Facing, camera side, focal length, height, distance in centimetres, aperture and duration are all fixed. Examples: `../examples/shots/office.toml` (S01, S02, S06; one person, one room, 12 s), `../examples/shots/meeting.toml` (S04; three people, wall display, 4 s). To use one, copy it into the project's `shots/`.

## Rules

- **Display:** its own object in its own colour, same aspect as the UI render, at least 40 % of frame width for a laptop so the UI is readable. Change lens, distance or object size; do not rely on upscaling.
- **Display shot:** `move = "locked_off"`, `feel = "tripod"`, `fstop = 8`, 2 to 4 s. The default f/2.8 softens the frame edge and weakens tracking.
- **180-degree rule** for professional styles: write the line and camera side as a comment at the top of the TOML; all cameras of a scene stay on one side. Cross the line only inside one visible move, never by a cut.
- **Cuts:** change size by two steps or angle by at least 30 degrees. No cut shorter than 8 frames.
- **Camera feel:** commercial and cinematic = `dolly` (in the air `drone`), no shake even in tense scenes. Documentary or UGC = `handheld`. Moving shots already move on frame 1.
- **Lenses:** 24 mm space and movement, 35 mm walk and talk, 50 to 85 mm faces. Aperture: f/2.8 faces and dialogue, f/5.6 to f/8 action, wides and displays.
- **Walls** mid to dark grey; large bright surfaces disturb generation.
- **Colours:** one colour per person, never two close colours in one frame (orange next to yellow, blue next to cyan). Wardrobe later in the same colour.
- **Figures:** rigid pills suffice when the prompt describes the acting. When a hand does something the story turns on, add arms and hands (`arms` with `gun = "hand"`) for every pill of the sequence. Sources disagree here; this is the resolved default.
- **People are inside things:** a pill sits where the person really is (chair, driver's seat, behind the counter). Never a floating close-up.
- **Props:** a hero product is built from several boxes sharing a `group`, never one plain box.
- **Place:** no place requested = empty ground only, so nothing from the blockout is copied.
- **Pacing:** something new every 2 to 3 s, about four events and an ending per 15 s.
- **Length:** each generation in whole seconds, 4 to 30 s.

## Checking the sheets

The automatic check does not find picture faults. In a test it reported "no warnings" while the left display edge was covered and S01 sat on the wrong side of the line. On every sheet check:

1. All four display corners clear and in frame?
2. Display large enough (>= 40 % of frame width)?
3. Nobody half cut off, nobody hidden behind a pill?
4. Same screen direction for each person across cuts?
5. Do directions in the text match the set? (A test brief said "window on her left"; it was on the right.)

## Blockout API

All calls go through `blender:execute_blender_code` with the preamble from the blockout skill's SKILL.md.

| Call | Purpose |
|---|---|
| `run.doctor()` | Check setup, once per session |
| `run.check(shot)` | Solve, motion check, `plan.png`, named spots with coordinates |
| `run.build(shot)` | Scene, check frames, contact sheets, prompt skeleton |
| `run.load(shot)` | Load into the open Blender, backing up unsaved work to `output/_safety/` |
| `run.video(shot, cinematic=True, pop=True, samples=32, steps=4)` | Finished-look reference |
| `run.video(shot)` | Plain `reference.mp4` for Seedance |
| `run.frames(shot)` | Stills from the rendered video, inspect before handover |
| `run.lens(shot, shot=1, t=2.0, lenses=(24, 35, 50, 85))` | Lens picker |
| `run.plate(shot, t=2.0)` | Grey location plate, widest clearest view |
| `run.status()` | Playhead, lens and f-stop per camera, `changed_in_blender` |
| `run.templates()` | Available moves, kits, sizes, lenses, colours |

Write any viewport change listed in `changed_in_blender` into the TOML before the next build. Render videos only on request: cinematic first, then plain.

## Export

```bash
# Display corners per frame, reference 1920x1080 (object name prefix, first frame, last frame, output)
blender -b output/office/office.blend -P scripts/corners.py -- display 97 192 corners_s02.json
```

Use the exported corners as start values only: Seedance does not follow the blockout pixel-exactly.

## Resolved defaults

Where sources contradict each other:

- **Figures:** the blockout skill uses rigid pills so no wrong gestures are copied; the same author's later post recommends heads, arms and legs because rigid figures cause stiff motion. Default: pills for calm shots, arms and head once a gesture drives the action.
- **Depth of field:** the blockout skill defaults to f/2.8; unsuitable for display shots (use f/8).
- **Bridge-shot camera:** an earlier plan pushed in toward the display and relied on planar tracking. Default now: locked camera, push added in the edit, because a lost track costs a generation.
- **Order:** UI is built before the blockout, because it fixes display aspect and start state.
- **Number of references:** a vendor guide says 8 to 12; creator examples use one sheet per person and place. Default: as few as possible, 3 to 6 for a SaaS spot, max 12 (shot-forge step 2).
