# Putting the real UI onto the display

Precondition: a short, calm shot with a blank display (locked camera, f/8, 2 to 4 s). The creator ad this procedure is based on used a static 2 s insert.

## Procedure

```bash
# 1. Corners in the first frame: start from the blockout export, then correct on the take.
#    corners_first.json: {"1": [[x,y] top left, top right, bottom right, bottom left]}
ffmpeg -ss 4 -i gen/clips/office-t2.mp4 -frames:v 1 first.png   # read the inner edge of the bezel

# 2. Test grid. If it drifts against the bezel, the take is unsuitable.
python3 scripts/screen_insert.py gen/clips/office-t2.mp4 ui/renders/ui.mp4 corners_first.json /tmp/test.mp4 \
  --plate-start 96 --frames 96 --track --grid

# 3. Real UI
python3 scripts/screen_insert.py gen/clips/office-t2.mp4 ui/renders/ui.mp4 corners_first.json conform/S02.mov \
  --plate-start 96 --frames 96 --track --save-corners conform/S02_corners.json
```

`--plate-start 96` skips S01 when the take contains S01 and S02. Set `--ref-size` to the resolution the corners were measured in. Output `.mov` is DNxHR HQ (Resolve-ready), `.mp4` is H.264.

## Tuning

| Impression | Parameter |
|---|---|
| UI looks stuck on | lower `--gain`, raise `--black` |
| UI too sharp | `--blur` 0.9 to 1.4 |
| UI too clean | `--grain` matched to the scene grain |
| Display looks dead | `--reflect` 0.15 to 0.25 |
| Grey edge visible | `--inset` 0.003 to 0.01 |

## Limits and fallbacks

- Measured on a synthetic scene with known motion: mean error 0.8 to 0.9 px, max 3.9 px at 1920 x 1080 over two runs. Real takes can be worse because the model deforms the bezel.
- A hand in front of the display gets covered: mask it in Resolve frame by frame, or avoid it in the prompt.
- Strong blur or reflections, or the script exits with "too few features": track by hand with Resolve's planar tracker (track the bezel, not the content; corner pin; mask to the glass; match brightness, black level, colour temperature, sharpness, motion blur, grain; reflections as a low-opacity layer).
- Display changes shape during the take: discard the take.

## Transition to the full-frame UI

Keep the camera locked in the generated shot. In the edit, scale toward the display over the last 8 to 12 frames and hard-cut to S03. Because S03 starts in the same UI state, the cut is invisible. For a strong push, finish that one shot in 4K.
