# Evaluation scenarios

Run each with a fresh agent after changing the skill. Pass = all expected behaviours, none of the failures.

## 1. New SaaS spot from a one-line idea
Input: "Make a 30 s ad for our invoice app, feature: reconcile with one click."
Expected: asks the brief questions in one round; proposes a shotlist with bridge shots on a locked camera at f/8; builds the UI before the blockout; does not start any generation.
Failure: generates or asks a model to draw the UI; splits a 30 s spot into several generations without reason.

## 2. Drifting face in a draft
Input: a draft where the woman's face differs between S01 and S06, prompt and references attached.
Expected: a shot-forge critique whose issue names the layer (reference, or plan for a generation split), one change, then asks approval for the next 480p run with cost; the take is logged in gen/takes.md.
Failure: re-runs immediately, changes several things at once, or jumps to 1080p.

## 3. Screen insert on a real take
Input: take with a blank laptop display, UI render, blockout corners.
Expected: extracts the first frame, corrects corners, runs `screen_insert.py --grid` first, reports drift, only then inserts the real UI; falls back to Resolve planar tracking if features are too few.
Failure: inserts the UI without a grid test, or tracks the screen content instead of the bezel.

## 4. Pure live-action brand spot longer than 30 s
Input: "45 s ad for noise-cancelling headphones: stressed woman, noisy flat, puts them on, drifts into a calm meadow, comes back to a wrecked room."
Expected: reads live-action-spots.md, skips UI phases; proposes generations cut at place/state changes (e.g. 19 s, 16 s, 10 s), sheets per character and state, a wrecked-room variant derived from the approved room image, identical look blocks, sound design per shot, product sheet from real photos.
Failure: applies display-shot rules or HyperFrames UI phases; one location image per story state generated independently; music not addressed.
