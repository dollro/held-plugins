# UI shots with HyperFrames

Build the UI before live action: the render fixes the display aspect and the start state that the bridge shot must match.

Example: `../examples/ui/index.html`, 11 s, 24 fps (demo data in German).

## One render for two shots

Seconds 0 to 4 are the calm state composited onto the laptop display in S02. Seconds 4 to 11 are S03, full frame. Both come from one composition, so the cut matches without rework.

## Brief to the agent

```text
Use /hyperframes. Build a UI shot, 1920x1080, 24 fps, 11 seconds, one composition.
Source: the attached screenshots. Copy texts, colours, spacing and states exactly; invent no feature.

0-4 s: overview "Open invoices", five rows open. Only the cursor moves, slowly, 1.0-3.4 s.
4.6-5.8 s: zoom to 1.35x toward the button "Reconcile all". Cursor moves there.
6.0 s: click. From 6.4 s one row flips to "paid" every 0.35 s, the counter below follows.
8.1-9.0 s: zoom back, hold the end state 2 s.

Every text that names a state must change with it. Run check, look at snapshots at
0.5, 5.9, 7.3 and 10.5 s, render only after that.
```

## Rules

- Invent demo data. No real customers, not even blurred.
- Type at least 28 px at 1080p (`check` warns below).
- Check every state text: the first test render ended with "5 payments waiting" next to "0 open".
- One click path, one change, one result. Hold the end state at least 2 s.
- No fast scrolls at 24 fps (judder); zoom or jump instead.
- Zoom past the frame edge is an error in `check`; if intended, set `data-layout-allow-overflow` on that text.
- Deterministic logic only: timeline paused and registered under `window.__timelines`.
- Pin the HyperFrames version in the project; the tool is pre-1.0.

## Render

```bash
npx hyperframes check
npx hyperframes snapshot --at 0.5,5.9,7.3,10.5
npx hyperframes render --fps 24 --quality high -o renders/ui.mp4          # insert and full frame
npx hyperframes render --fps 24 --format mov -o renders/overlay.mov       # ProRes 4444 with alpha
npx hyperframes render --fps 24 --format png-sequence -o renders/overlay  # if Resolve rejects the MOV
```

For alpha, leave the `html` and `body` backgrounds unfilled. MP4 is always opaque.

## Endcard brief

```text
Endcard, 3 seconds, no transparency needed. Logo from assets/logo.svg unchanged, claim on one line,
URL below. Everything is still from 0.6 s. No effect on the logo.
```
