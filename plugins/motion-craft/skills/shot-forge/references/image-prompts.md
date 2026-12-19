# Image prompts: look frame, location, sheets

## Contents
- Order and approval
- Look development
- Location master from the grey plate
- Person sheet
- Product, prop and device sheets
- Edits
- From film stills to words
- Model choice and style rules

## Order and approval

Look frame, location, people, props. Every image is approved before it enters a video run, and checked against the blockout: in a documented test Nano Banana 3 added a component and changed the silhouette.

## Look development

1. Study 5 to 10 film stills (e.g. ShotDeck); never upload them. Write `look.yaml` (template: spot-director's `examples/look.yaml`).
2. Give a Blender still, real product photos and the look description to the image model; make 4 to 8 variants; approve one look frame.
3. Derive location, people and material close-ups from the approved frame so all shots share one origin.
4. Check every frame against the original product photo. Synthetic images are never product references.

## Location master from the grey plate

Input: `plate_*.png` from `run.plate` as layout reference. One master per place; every story version of a place (clean, wrecked) is its own image.

```text
Turn this grey blockout into a photoreal film still. Keep the layout exactly: same camera
angle and lens, and every wall, the window, the desk and the shelf stay where the blockout
has them.

A small modern office that people actually work in. Plain oak desk with a worn front edge,
a half-empty water glass, two opened envelopes, a cable that is not quite tidy. Shelf with
uneven binders and one plant that leans toward the window. Painted wall with a faint scuff
near the floor.

Light: overcast daylight from the window, soft shadows falling away from it, visible falloff
toward the back wall. One warm desk lamp in the background, dimmer than the window.
50 mm lens, natural perspective, subtle film grain, neutral white balance.

No people, no laptop, no screens, no readable text, no logos.
```

Why: traces of use prevent the empty catalogue room (Lundström's first room came back "stale"; the fix was asking for a place lived in by a specific person). The laptop is left out because it is its own object in the video. Readable text would come back as gibberish. Reinterpret every grey object explicitly ("the small black box next to the laptop is the computer mouse ...").

## Person sheet

```text
Character reference sheet, three panels side by side on a plain light grey studio background,
even soft light, no cast shadows.
Panel 1: face close-up, neutral expression, looking into the lens.
Panel 2: full body from the front, arms relaxed.
Panel 3: full body from behind.

The same woman in every panel: early thirties, shoulder-length dark brown hair tucked behind
the left ear, a few loose strands, light olive skin, faint freckles, thin silver ring on the
right index finger. Dark red crew-neck sweater with slight pilling at the cuffs, charcoal
trousers, white sneakers.

Real skin: visible pores, fine facial hair, slight asymmetry, no retouching, no waxy surface.
Hands empty. No text, no logos.
```

- Wardrobe in the colour of the person's blockout pill, so the model maps the person.
- Nothing in the hands, or it appears in every shot.
- One sheet per visible state (with and without jacket, gagged and ungagged).
- No real person without written consent.
- Further people: give the first sheet as layout template: "Use the attached sheet for panel layout only, not for the person."
- Many characters: add a height ruler in the back view.

## Product, prop and device sheets

```text
Product reference, two panels on a plain light grey background, even light: three-quarter
front view and rear view of an open 14-inch laptop. Invented design, matte dark grey
aluminium, thin black display bezel, rounded corners, no logo, no brand, no keyboard text
that can be read. The display is on but blank: uniform matte neutral grey, no reflection.
```

Physical product: six views (hero three-quarter, front, profile, top-down, two macros), materials described exactly. Vehicles: four panels, length ruler in the side view, invented design without badges. A vehicle or animal sheet shows exactly one, never a group (a group panel gets copied as a keyframe).

## Edits

Three blocks, one point per pass:

```text
TARGET: the desk surface in the lower left.
CHANGE: remove the laptop and continue the oak grain underneath it.
PROTECTED: camera angle, window, shelf, wall, light direction, all shadows, colour and grain.
```

Look changes get their own pass: "Change only colour, contrast and grain. Nothing moves."

## From film stills to words

| Question | Weak | Usable |
|---|---|---|
| Where does the light come from? | cinematic light | overcast window, subject's right side |
| How hard is it? | moody | soft shadow edge, about 2:1 between bright and dark side of the face |
| Which colours lead? | warm look | neutral walls, oak, dark red as the only strong colour |
| How close is the camera? | close shot | chest up, 85 mm, background soft |
| What breaks the order? | realistic | cable, envelopes, scuffed wall |

## Model choice and style rules

- Nano Banana 3: up to 14 references, good starting point. Nano Banana Pro documents 6 object, 5 person and 3 style slots. Seedream 5.5 is what the creator examples used. No independent comparison exists: test the same prompt in two models.
- One flowing paragraph of natural language, no keyword lists, no aspect ratio in the text (set in the UI), product text in double quotes.
- `image-prompt-helper` forbids any mention of a reference image. Exception: the plate-to-location prompt must say that the layout stays.
