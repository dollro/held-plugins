# Live-action advertising spots (no UI)

Brand, product and story spots made entirely of photoreal AI scenes: the headphone ad (47 s, three generations) and the "Ding Dong" delivery-app ad (78 s, five generations, dialogue) by Thomas Lundström are the reference cases. Skip phases 2 (UI) and 8 (screen replacement) of SKILL.md unless a phone or screen shows content; everything else applies.

## Contents
- Concept and story
- Sequencing spots longer than 30 s
- Characters, states and voices
- Locations and story variants
- Physical product as hero
- Look: choosing a film look
- Directing in the prompt: section prompts
- Sound design
- Action, vehicles, aerials and AI-native shots
- Edit and joins
- Checklist per spot

## Concept and story

- Human spends 15 to 30 minutes alone on the idea, then builds it out with the agent like with a creative director until it is a shotlist (45 to 60 minutes in the reference case).
- Give the story a turn the product causes: noise -> headphones on -> silence and a dream meadow -> back to a wrecked room. The product appears at the turn, the brand at the end.
- Pacing: something new every 2 to 3 s, about four events plus an ending per 15 s. Comedy lands on a held reaction, not on an extra cut.
- Show a client the blockout and references before credits are spent.

## Sequencing spots longer than 30 s

- Split the blockout into generations of whole seconds, each at most 30 s, cut where the story changes place or state (section 1 noise 19 s, section 2 meadow 18 s, section 3 back to reality 13 s).
- Each generation gets the full prompt: same style, look and character blocks word for word, so the clips match.
- Carry state across generations explicitly (wet hair, headphones on, the wrecked sofa) in the character and scene blocks.
- A shot that bridges two generations is split on a movement ("cut on the move"): the next generation's first shot continues it.
- All reference videos per generation, including voice clips, stay within 30 s.

## Characters, states and voices

- One sheet per character and per visible state (gagged and ungagged are two sheets). Character sheets: neutral grey studio, face close-up, headless full body, back view with head; height ruler when several characters must keep relative size.
- A character's wardrobe takes the colour of their pill; close colours never share a frame.
- Ask for a lived-in, specific face: small asymmetries, marks, real skin. Waxy generic faces come from retouch words.
- Voices: write short lines with bracketed accent and emotion tags, generate one reference per speaker (voice clone with consent or a template voice), covering the full energy range. Pass each to Seedance as a short black video with the audio. Optionally ask for a phonetic pangram line so all sounds are covered.
- Dialogue lines verbatim, 2.5 to 3 words per second, timed in the blockout so they fit without rushing; one speaker per shot.

## Locations and story variants

- Location master from the blockout plate, "lived in" by a named kind of person (who lives there, what they leave lying around). The first, stale attempt in the reference case had layout only.
- **Story variant of a place:** feed the approved master as the base and ask for "the same photograph a few minutes later", listing everything that stays identical (camera, light, grade, grain, every object) and then the one change (the sofa torn open, stuffing everywhere).
- **Linked place:** the outside of the same house = the grey outside plate as layout plus the approved interior image as continuity reference (same window, same light, same grade, same moment).
- Large outdoor places (cliff meadow): name every landform from the plate and where it sits; tell the model what placeholder shapes mean (flat slabs = weathered rock).

## Physical product as hero

- Product sheet from a real product photo or CAD: six panels (hero three-quarter, front, profile, top-down, two macros), materials described precisely (finish, texture scale, colour as a comparison: "the colour of a fresh tennis ball").
- In the blockout, build the product from several boxes in one `group` that reads as the thing; never one plain box.
- Hero packshots that must be exact come from Blender with the CAD/GLB model, not from Seedance; the logo goes in as an overlay.
- The action the story turns on (putting headphones on) is played with hands on the prop, and pills get arms for it.

## Look: choosing a film look

Write the look as camera, stock, light and palette, then keep it identical in all generations. Two reference looks:

| Look | Block |
|---|---|
| Warm retro commercial | Shot on ARRI Alexa, physical cine lenses, f/1.2 wide open on mediums and close-ups, 180-degree shutter, fine grain; 1970s palette: dense matte, lifted blacks, creamy highlights, slate blue and teal shadows, rust, ochre and tan mid-tones; low autumn sun through haze with dust in the light |
| Prestige crime drama | 35 mm film on Arricam LT, spherical Cooke primes, Kodak Vision2 50D (or 500T pushed one stop for heavier grain), 1.78:1, midday desert sun only, faces lit by sand bounce; gold and tan lead, pale blue second, deep red accent |

For commercials the default of `shotlist-director-thomas` (contre-jour, haze) is fine; for UI spots it is not (see shot-forge's `references/prompting-blockout.md`).

## Directing in the prompt: section prompts

Structure as in shot-forge's `references/prompting-blockout.md` (reference line, colour key, rules, style, characters, scene, shots, sound). Points that mattered in the reference ads:

- **CRITICAL blocks** for what keeps failing: "There are exactly 8 shots", "IDENTITY", "NO MUSIC", "Body in flight" (loose, asymmetric limbs like a swimmer, never a plank).
- **Every shot header** names size, angle, lens, move and aperture; the body gives action in order plus "Sound:".
- **Name what must not exist:** one mouse only, no cushion on the right half, nothing floating between laptop and face, the room never shown empty.
- **Tell what placeholders mean:** "the two red rods at her shoulders are her arms: put her arms exactly where the rods are", "pale diamonds are flowers".
- **Acting stays physical and alive:** breathing, looking around, reacting; never limp or lifeless in dream sequences.
- Prompts of about 1,500 words still work for a complex 30 s generation; beyond that they get ignored.

## Sound design

- Write sound per shot as part of the scene: what is heard, how loud, how it builds ("every new noise lands on top of the ones already running"), and hard contrasts ("the instant they seal, every sound cuts to absolute silence").
- Ban music explicitly with the full list when the score comes later.
- Keep generated audio only where it works; split with Ultimate Vocal Remover; add licensed music and effects in Resolve.

## Action, vehicles, aerials and AI-native shots

- Vehicles: draw the route, time only story beats, let the blockout's driver model drive; every moving vehicle has a driver pill; moving shots are at speed on frame 1.
- Chase drones fly low and close (1.1 to 1.6 m high, about 5 m behind); distance makes speed look slow.
- AI-native moves (camera through the ceiling into the room above, out through a window across the lawn, speed-ramped crane, dolly zoom with roll) land once or twice per spot, on the moments that carry the story.
- Background people move from frame 1, out of step, each at their own pace.

## Edit and joins

- Two takes of one generation can be joined: the reference case kept the new opening of a second take and the ending of the first.
- Cut on movement between generations; match the action across the cut.
- Grade all generations together, one grain, then sound, then loudness and the AI label (`finishing-costs-legal.md`).

## Checklist per spot

```
- [ ] story with a product-driven turn, shotlist approved
- [ ] generations cut at place/state changes, whole seconds, <= 30 s each
- [ ] sheet per character and state, product sheet from real photos/CAD
- [ ] location master per place, story variants derived from the master
- [ ] identical style/look/character blocks across all generation prompts
- [ ] voices: one reference per speaker as black video with audio
- [ ] drafts approved per generation, finals at 1080p
- [ ] joins on movement, shared grade and grain, sound mixed, AI label
```
