# Prompts that follow a blockout (Seedance 2.5)

Shotlist mode: one prompt per generation, sent with the blockout `reference.mp4` as `@Video1`. Storyboard-mode shots without a blockout follow `prompting.md`.

The no-UI rule differs from `prompting.md` on purpose: a bridge shot needs its display in the picture, so the display sentence below describes the blank display positively and then excludes text, icons and logos, and the rules block excludes the blockout geometry. These exclusion lines worked in the reference spots; everywhere else, describe only what is there. `validate_shots.py` does not word-check these prompts; the critic's clean_frame score does.

## Contents
- Limits
- Block order
- Describing acting
- Look block
- Display shot sentence
- Camera language
- Dialogue and sound
- References and tags
- Phrasings that fail
- Draft procedure
- Template: multishot with blockout (non-SaaS)

Finished SaaS prompts: spot-director's `examples/gen/prompts/office.txt` and `examples/gen/prompts/meeting.txt`, with their entries in `examples/gen/shots.json`. Prompts are always English.

## Limits

Length, reference counts, tags, draft tier and prices: `providers.md`, Seedance profile. Output length exactly equals blockout length.

## Block order

Take the skeleton from the blockout's `prompt.txt` and keep blocks 1 to 3 verbatim.

1. **Reference line:** "@Video1 is a coarse blockout. Follow it exactly for camera position, camera movement, lens perspective, cut timing, and for where each subject is, how large it is in frame and which way it faces. Never copy how it looks." Multishot: add "There are exactly N shots, in the order written below, and each one cuts where @Video1 cuts. Never add a shot, never drop one."
2. **Colour key:** which pill or box is whom, with its reference image and what that image is for.
3. **Rules:** "No capsule, stripe, coloured block or grey blockout geometry appears in the result. The capsules carry no body motion. Everyone moves like a real person, each at their own pace, and keeps the position and facing of their capsule."
4. **Look:** one block, word for word identical in every prompt of the spot (from `look.yaml`).
5. **Characters:** state in this clip, temperament. On identity drift add "IDENTITY, CRITICAL: she is @Image1 in every shot".
6. **Scene:** place, light, who stands where and faces where on frame 1.
7. **Shots:** header line = time range (multishot without blockout), size, height or angle, focal length, move, depth of field. Below it the acting, in order. A one-take is written as BEATS without timecodes.
8. **Sound.**

Upper length: about 1,500 words worked for a complex 30 s clip; thousands of words get ignored. Every prompt must stand alone.

## Describing acting

Observable actions, not feelings. One action and one small reaction per 4 s.

| Weak | Better |
|---|---|
| She is stressed. | She stops scrolling, exhales through her nose and presses two fingers against her temple. |
| He likes the result. | He nods once, slowly, and leans back until the chair gives. |
| She works on the laptop. | Her right hand rests on the desk beside the laptop. Only her eyes move. |
| Professional office atmosphere. | A colleague passes out of focus behind the glass door, once, from left to right. |

Also describe what a pill cannot show: hands, wardrobe, weather, light, sound; for vehicles wheels, suspension, motion blur. Name camera moves in a few words only; @Video1 carries the path.

## Look block

```text
LOOK
Photoreal commercial, live action, not a 3D render. Full-frame digital cinema camera,
spherical prime lenses, 24 fps, 180-degree shutter. Overcast daylight through one window
on Mara's right side, soft shadow edge, visible falloff across the room. One warm desk lamp
in the background, dimmer than the window. Neutral walls and oak, dark red as the only strong
colour. Skin with pores, fine hair and slight unevenness. Subtle film grain.
```

Describe light physically (source, side relative to the person, hardness, falloff); "cinematic", "premium", "stunning" carry no visible information. The default style prefix of `shotlist-director-thomas` is built for film drama (backlight, haze, everyone always moving): replace it for SaaS spots.

## Display shot sentence

State positively what is visible, then exclude:

```text
The laptop display is on but blank: one uniform matte neutral grey surface, faintly lit,
thin black bezel, all four corners visible for the whole shot. Nothing is displayed.
No text, icons, interface, cursor, logo or reflection of a person on it.
Her hands rest on the desk beside the laptop and never cross the display.
```

Never a green display: it spills onto hands and desk.

## Camera language

- Choose by intent: place -> wide, crane; power -> low angle; vulnerability -> high angle; intimacy -> close-up, slow push in, shallow focus; unease -> Dutch angle, dolly zoom; reveal -> pull out, tilt up, rack focus.
- Name the term, then describe it physically: "Low angle, camera below his chest looking up, his head against the ceiling beams." Always state what the camera body does, even "locked off".
- One move per shot. Orbit, crane, dolly zoom need 5 s or more.
- Between shots change at least two of size, angle, lens. Keep the 180-degree line.
- Motivate moves: start on a reaction and travel to its cause in the same shot rather than cutting between two static frames.
- AI-native shots (through a ceiling, FPV, bullet time) at most once per piece.

## Dialogue and sound

- Dialogue verbatim, max 2.5 to 3 English words per second; German needs more time, read it aloud against a stopwatch.
- One speaker at a time, a delivery note per line, fillers and cut-off lines written out; each line in its own shot.
- Demos: record the voice-over separately and lay it in the edit, so it stays editable.
- Stable voices: one reference clip per speaker, passed as a short black video with audio, covering the character's full energy range.
- No dialogue: "Sound: room tone and quiet office ambience only. No music, no speech, no subtitles."
- If music must be absent, list it fully: "NO MUSIC, CRITICAL: no song, melody, score, soundtrack, singing, humming, ambient pad, swell, drone or rising tone."

## References and tags

- One job per reference plus what to ignore, most important first, one style reference at most:

```text
@Image1: the woman's face, hair and clothing only, never pose or background.
@Image2: room layout, materials and light only.
@Video1: camera path and timing only. Ignore grey materials.
```

- Platforms number differently: per type (`@Image1`, `@Video1`) or across all uploads (Artlist shows `@img1` after "Render in 1080p"). Check every tag against the upload order before each run and after any reordering.

## Phrasings that fail

- "Edit @Video1 so that ..." was classed as video editing and rejected. Write "New live-action shot".
- Re-telling the camera path in detail contradicts the reference video.
- "Same as before": every prompt must work alone.
- Adjectives instead of observable detail.

## Draft procedure

1. 480p draft. Judge camera, position, acting and display only, not sharpness.
2. One change per draft; name it in the critique's `fix` with its `layer`.
3. If acting varies, run the same prompt a second time and take the better take.
4. Finish the approved draft at 1080p. On fal this works via `draft_id` within 14 days; on Artlist via "Render in 1080p" on the draft.

## Template: multishot with blockout (non-SaaS)

From Lundström's headphone ad structure; fill the brackets.

```text
Style: High-end television commercial, photorealistic live action shot on ARRI Alexa. No 3D render, no game engine, no animation look.
CRITICAL: @Video1 is a coarse grey blockout. Follow it exactly for camera position, camera movement, lens perspective and the timing of every cut, and for where each subject is, how large it is in frame, which way it faces and when it moves. There are exactly [N] shots, in the order written below, and each one cuts where @Video1 cuts. Never add a shot and never drop one. Never copy how it looks: no capsules, stripes, white dots, coloured blocks or grey geometry.
Blockout key: [colour] and black striped capsule = [character]. [colour] box = [prop]. The capsules carry no body motion: give every character natural human movement that keeps the capsule's position, path, speed and facing.
[Sound rule]. No dialogue, no voice-over, no subtitles, no on-screen titles or logos.
Lighting: [source, direction, hardness, falloff]. Color: [palette]. Camera: physical cine lenses, composed and smooth, no handheld, [aperture rule], 180-degree shutter, fine film grain.
Skin: pore-level realism. Acting: understated, micro-pauses before reactions, precise eye-lines, visible breathing.
Physics: gravity and inertia respected, correct contact shadows. Continuity: characters, wardrobe, props and locations identical to their references in every cut.
Characters: [NAME]: @[tag]. [features, wardrobe, state in this clip].
Scene: @[location tag], [time]. [Positions and facing on frame 1.]
SHOT 1 ([size], [angle], [lens] mm, [move], f/[x]): [action in order]. Sound: [effects].
SHOT 2 (...): ...
```
