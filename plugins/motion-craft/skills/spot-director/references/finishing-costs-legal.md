# Finishing, costs and legal

## Contents
- Conform and edit
- Sound and loudness
- Costs (volatile, check before each project)
- Legal (not legal advice)

## Conform and edit

1. Convert takes for Resolve (free version on Linux):
   `ffmpeg -i take.mp4 -c:v dnxhd -profile:v dnxhr_hq -pix_fmt yuv422p -c:a pcm_s16le take.mov`
2. Match the live-action shots first, then adjust UI shots in brightness only. Brand colours stay.
3. One shared fine grain over live action, not over full-frame UI (there it looks like a fault).
4. Grade to Rec.709. Generate 1080p and upscale selectively; cheaper than generating 4K.
5. 9:16 is its own version: own Blender camera, own UI composition.
6. Final MP4 from the master via FFmpeg:
   `ffmpeg -i master.mov -c:v libx264 -crf 16 -preset slow -pix_fmt yuv420p -c:a aac -b:a 320k spot_16x9.mp4`
7. Approve on a phone, at full resolution and normal speed.

## Sound and loudness

- Voice-over, music and effects as separate stems (WAV 48 kHz 24 bit). Mute generated sound or split it with Ultimate Vocal Remover.
- Loudness: -14 LUFS for social (a convention, not a documented limit), -23 LUFS for TV per EBU R 128 s1 (max -18 LUFS short-term, -1 dBTP).
- Measure each delivery file with motion-qa: `render_checks.py <file> --shotlist shotlist.yaml --loudness social`, or `--loudness tv` for broadcast (motion-qa `references/checks.md`, Spots).

## Costs (volatile, check before each project)

Generation prices, draft and final tiers and worked examples are in shot-forge's `references/providers.md` (Seedance profile); the actual cost of every take is in `gen/takes.md`. HyperFrames, Blender and Resolve cost nothing per render.

## Legal (not legal advice)

- **Labelling:** Art. 50 EU AI Act applies since 2 August 2026. Cautious reading for realistic invented people and places: visible "AI" label from the first frame, repeated in video. The creative-work exemption is read narrowly for advertising. motion-qa checks the label on every delivery file.
- **Misleading claims (German UWG section 5):** show only existing features; mark shortened flows and loading times as shortened.
- **Testimonials:** never present generated people as customers or give them quotes.
- **References:** only own, licensed or self-generated images. ShotDeck: look, never upload.
- **Voices and faces** of real people only with written consent.
- **Data:** no real customer data in recordings, demo accounts or references. Higgsfield uses content for training by default per its reviewed terms.
- **Model rights:** ByteDance has published no model licence according to fal. Clarify usage rights in writing with the provider before a paid campaign.
- **Availability:** Seedance faces copyright pressure. Wrap the model call, pin the version, keep a plan B model noted.
