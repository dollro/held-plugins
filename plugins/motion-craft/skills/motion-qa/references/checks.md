# Checks: thresholds and how to measure

Read with `SKILL.md` §2. Each check says what to pull, what passes, and the usual fix. Numbers are starting points; a brief or brand-lock that sets its own wins.

## Contents

- Cut frames
- Motion smoothness
- Text size and reading time
- Sound levels
- Continuity across generated shots
- End card
- Delivery specs per cut
- Spots: delivery per format, AI label, screen composite, claims and people
- Fresh-read prompt
- render_checks.py findings

## Cut frames

Pull a strip around every cut: `render_checks.py` lists detected cuts; the storyboard's frame starts are the planned ones.

```bash
ffmpeg -v error -ss <t-0.2> -t 0.4 -i film.mp4 -vf fps=15,scale=640:-2,tile=6x1 qa/cut-<t>.png
```

| Look for | Usual fix |
|---|---|
| Subject jumps position or size across the cut | match the frame: end and start on the same position, or cut on the action |
| Element pops on or off in one frame | fade or move it, or hide it behind a cover first |
| Two layers half-faded over each other (white flash, text over text) | let one finish before the other starts, or move instead of fade |
| Brightness jump (dark footage to white UI) | shared ground, or dip through the brand background |
| Cut lands frames off the storyboard boundary | retime the frame `start` / `duration`, not the single move |
| Frame 0 blank or half-built | first frame is a finished composition |

## Motion smoothness

Pull 8-10 fps strips over the hero move and the payoff of each beat.

- Moves ease in and out; no linear moves on text or UI; no bounce on text.
- No stepping: a slow drift that moves a pixel every few frames reads as judder. Move faster or hold still.
- No flicker: a region that changes and changes back on the next frame.
- Holds are still. Nothing floats during a hold.
- No stretch over ~0.6 s where nothing moves, except a deliberate hold (≥ 1 s, on purpose) or the end card. `render_checks.py` flags frozen stretches over 2 s.
- Not everything moves at once on the same curve: one lead move, the rest follow.

## Text size and reading time

| Rule | Number |
|---|---|
| Minimum text height at 1080p | 26 px (scale: 720p → 18 px, 2160p → 52 px; vertical 1080×1920 → same 26 px) |
| Time on screen, fully visible | ≥ 0.3 s per word + 0.5 s |
| Last line of a beat | ≥ 2 s |
| Typing or word-by-word reveal | finishes in ≤ 2 s; reading time counts from the last word |
| Position | inside title-safe (90 % of the frame); for social cuts also clear of platform UI |

Worked example: "47 photos. 3 voice memos. Zero report." = 7 words → 0.3 × 7 + 0.5 = 2.6 s fully visible. A number like "6.5 hours a week" counts its digits as one word.

Check at phone width: scale the contact sheet to 360 px wide; every line meant to be read must still be readable. One capitalization rule for every on-screen line.

## Sound levels

```bash
ffmpeg -i film.mp4 -vn -af ebur128=peak=true -f null -      # integrated LUFS, true peak
ffmpeg -i film.mp4 -af silencedetect=n=-40dB:d=0.4 -f null -  # where the silences fall
```

| Mix | Integrated | True peak |
|---|---|---|
| Web, music-led | −14 LUFS ±1 | ≤ −1 dBTP |
| VO-led (explainer, keynote clip with voice) | −16 LUFS ±1 | ≤ −1 dBTP |
| Deck clips | as exported from the film; the deck sets playback volume | ≤ −1 dBTP |

- Voice sits clearly above the music: duck the music 6-10 dB under the voice.
- Effects land on the frame of the thing they belong to; no effect on text appearing.
- Measure stems (music, voice, effects) when a sound must be heard (a click, a ding): compare its momentary loudness with the music around it. Short clicks measure lower than they sound; report the number and ask.
- Nobody here hears the mix. Write "measured, not heard" in the findings; the owner's ears decide.
- Fix loudness on the final mix: `loudnorm=I=-14:TP=-1.5:LRA=11` (two-pass for accuracy).

## Continuity across generated shots

Required when the film has generated shots of a recurring person, place or prop (`shots/shots.json`, `shots/characters/`; for a spot `gen/shots.json` and the approved `refs/` sheets). Not needed for a film made only of motion graphics and UI; say so.

1. From the character and continuity sheets and each shot's `continuity` list, name every recurring item: face, hair, clothes, props, and the state of doors, screens, weather and light.
2. Pull one frame per shot where the item is visible; put them side by side (`ffmpeg -ss <t> -i film.mp4 -frames:v 1 qa/cont-<item>-<shot>.png`, then tile).
3. One line per item: `same:` (what was compared), `changed:` (which shot; remake or cut it before the owner sees it) or `accepted:` (owner's words and date).
4. Inside each shot: faces keep identity, hands do not warp, framing does not drift, nothing moves by itself (a door opening with no hand on it).

Generated shots carry no UI, screens, text or logos; if one shows, that is a P0 (screens are composited later).

## End card

- The mark lands once: one move in, then still. No second bounce, no re-reveal, no loop.
- CTA (the narrative's `ask`) held still and fully readable for 1.5-3 s, then the film ends; no black tail over 1 s.
- Logo and colours from `brand-lock.md`; logo inside the safe margin; nothing else competes on the card.
- Sound resolves under the card (music ending or a held tone), not cut mid-phrase.

## Delivery specs per cut

| Cut | Size, aspect | fps | Codec | Audio | Notes |
|---|---|---|---|---|---|
| film-60 (web, events) | 1920×1080, 16:9 | 25 or 30 | H.264 High, yuv420p, +faststart, ~10-16 Mbit/s | AAC 48 kHz stereo, −14 LUFS (−16 VO-led) | title-safe 90 %; captions as `.srt` beside the file when VO-led |
| teaser-20 (social feed) | 1080×1920 (9:16) or 1080×1350 (4:5) | 25 or 30 | H.264 High, yuv420p, +faststart | AAC, −14 LUFS | must work muted: autoplay without sound still tells the story; burned-in captions; keep top 14 % and bottom 20 % clear of platform UI |
| deck clips (renders/beats) | the film's size | the film's | H.264, yuv420p, +faststart, re-encoded veryfast | AAC or none | ≤ 60 s each, poster frame, never autoplays with sound in the deck |
| phone review copy | 1280×720 or 720×1280 | same | H.264, CRF 26 | AAC 128k | under 30 MB for sending round |

A different aspect ratio is a rebuild of each frame in the new format, not a crop or letterbox. A shorter cut drops beats (from `narrative.md` cuts), never the hook or the close.

## Spots

spot-director hands over after phase 9: one file per format in `delivery/`, built from `shotlist.yaml`. The checks above apply with shots for frames; these come on top. Every failure here is a P0.

### Delivery per format

| Version | Size | fps | Codec | Audio | Notes |
|-|-|-|-|-|-|
| 16:9 web and social | 1920×1080 | as `shotlist.yaml` (24) | H.264 High, yuv420p, +faststart (CRF 16 from the master) | AAC 48 kHz, −14 LUFS ±1, true peak ≤ −1 dBTP (`--loudness social`) | title-safe 90 % |
| 9:16 social | 1080×1920 | as its shotlist | as 16:9 | as 16:9 | own version (own blockout camera, own UI composition), never a crop; top 14 % and bottom 20 % clear of platform UI; burned-in captions; tells the story muted |
| 1:1 or 4:5 feed (when the brief names it) | 1080×1080 / 1080×1350 | as its shotlist | as 16:9 | as 16:9 | own version, as 9:16 |
| TV (when the brief names it) | the broadcaster's sheet (often 1920×1080, 25 fps) | the broadcaster's | the broadcaster's (often XDCAM or ProRes, 4:2:2) | −23 LUFS ±0.5, short-term ≤ −18 LUFS, true peak ≤ −1 dBTP (EBU R 128 s1, `--loudness tv`) | the sheet wins over this row; a 25 fps conform is checked without `--shotlist` |
| Master | DNxHR HQ or ProRes from Resolve | 24 | — | stems beside it | archive; not a delivery file |

`-14 LUFS` for social is a convention, not a documented platform limit; a brief that names another target wins.

### AI label

Realistic invented people and places in advertising: a visible "AI" label (the brief's wording) from the first frame, repeated in the film. Cautious reading of Art. 50 EU AI Act, not legal advice; the owner decides with counsel.

```bash
ffmpeg -v error -i spot_16x9.mp4 -vf "select='eq(n\,0)+not(mod(n\,120))',scale=480:-2,tile=4x2" -frames:v 1 qa/label.png
```

- Present on frame 0 and on the sampled frames after it (every 5 s at 24 fps).
- Readable at 360 px width (text size rule above), inside title-safe; in 9:16 clear of the platform UI zones.
- Not covered by a grade, a crop or the end card.

### Screen composite (UI spots)

The real UI is inserted onto a blank display (spot-director `references/screen-replacement.md`). At normal speed it must read as filmed.

```bash
ffmpeg -v error -ss <shot start> -t <shot length> -i spot_16x9.mp4 -vf fps=6,scale=640:-2,tile=6x2 qa/comp-<shot>.png
```

| Look for | Usual fix (spot-director) |
|-|-|
| UI swims or slides against the bezel across the strip | re-track: grid test first, or planar track in Resolve |
| Bright edge or halo around the display | tighten the corners to the inner bezel edge |
| UI too clean for the shot (no glare, other black level, no grain) | grade the insert to the plate; grain over live action only |
| Display state in the bridge shot differs from the first frame of the following UI shot | re-render the UI from the shared start state |
| UI text unreadable at 360 px | push in digitally in the edit, or hold longer |

### Claims and people

- Every feature on screen exists and matches what the product owner approved in `ui/renders/` (phase 2). Compare the delivered UI frames with those renders.
- Shortened flows and loading times are marked as shortened (a caption or the end card's small print).
- No generated person is presented as a customer, given a quote or a testimonial.
- No real customer data on any screen; demo data only.
- Music, voices and faces: licence or written consent on file for each.

## Fresh-read prompt

For the fresh subagent, after it has watched the render once:

> You have not seen how this film was built. Here are the render (or its contact sheet and cut strips), `STORYBOARD.md` and `narrative.md`. For each beat ID in the cut, write in one line what the film says at that moment, as a stranger would put it, then mark it lands / soft / missing against the beat's statement. Then list the three worst moments with timestamps, one line each: `beat · t=… · problem → exact change`. Do not suggest new ideas; report what is on screen.

## render_checks.py findings

| Finding | Meaning | Usual fix |
|---|---|---|
| pixel format not yuv420p | will not play in browsers, slides or phones | re-encode `-pix_fmt yuv420p` |
| size differs from storyboard `format` | wrong render preset | render at the storyboard format |
| fps differs from shotlist (`--shotlist`) | conform at another rate; shots are timed in frames | export at the shotlist's fps; a broadcast conform is checked without `--shotlist` |
| short-term loudness over −18 LUFS (`--loudness tv`) | loud passage in a broadcast spot | compress or lower that passage, then loudnorm the whole mix |
| no faststart | file must load fully before playing | re-mux `-movflags +faststart` |
| duration off by more than 10 % | film drifted from the plan | retime or update the storyboard |
| frame 0 black / black stretch | blank opening, or a dip that is too long | open on a finished frame; shorten the dip |
| nothing moves for over 2 s | dead stretch | slow move, or cut sooner; the end-card hold is allowed |
| cut frames off a frame boundary | edit and storyboard disagree | retime one of them; beat clips cut on the storyboard |
| loudness off target / true peak over | mix level | loudnorm on the final mix; true-peak limiter |

Scene detection misses cuts between frames of similar brightness and finds cuts inside generated shots; treat cut findings as places to look, not verdicts.
