#!/usr/bin/env python3
"""Composites a UI render onto a blank display in a scene with perspective.

  python3 screen_insert.py plate.mp4 ui.mp4 corners.json out.mov [--track] [--grid] ...

corners.json: {"1": [[x,y] top left, top right, bottom right, bottom left], "2": ...}
  One entry per frame, or only the first frame together with --track. Coordinates refer
  to --ref-size (default 1920x1080) and are scaled to the scene.
--track  tracks features on the display frame. Meant for short, calm shots.
--grid   inserts a test grid instead of the UI to reveal drift.
Needs: opencv-python, numpy, ffmpeg. Hands or objects IN FRONT of the display get covered:
that needs a mask in the editor.
"""
import argparse, json, subprocess, sys
import cv2, numpy as np

a = argparse.ArgumentParser()
for n in ("plate", "ui", "corners", "out"): a.add_argument(n)
a.add_argument("--plate-start", type=int, default=0, help="first frame of the scene (from 0)")
a.add_argument("--ui-start", type=int, default=0, help="first frame of the UI (from 0)")
a.add_argument("--frames", type=int, default=0)
a.add_argument("--ref-size", default="1920x1080")
a.add_argument("--track", action="store_true"); a.add_argument("--grid", action="store_true")
a.add_argument("--inset", type=float, default=0.0, help="inward margin, fraction of display width")
a.add_argument("--gain", type=float, default=0.85, help="UI brightness")
a.add_argument("--black", type=float, default=10, help="lifted black level, 0 to 255")
a.add_argument("--blur", type=float, default=0.7); a.add_argument("--grain", type=float, default=2.0)
a.add_argument("--reflect", type=float, default=0.12, help="share of the original surface kept as reflection")
a.add_argument("--save-corners")
o = a.parse_args()

def opened(path, start):
    c = cv2.VideoCapture(path)
    if not c.isOpened(): sys.exit(f"cannot read: {path}")
    for _ in range(start): c.grab()
    return c

pv, uv = opened(o.plate, o.plate_start), opened(o.ui, o.ui_start)
W, H = int(pv.get(3)), int(pv.get(4)); fps = pv.get(cv2.CAP_PROP_FPS)
rw, rh = map(int, o.ref_size.split("x"))
raw = json.load(open(o.corners)); keys = sorted(raw, key=int)
quads = [np.float32(raw[k]) * (W / rw, H / rh) for k in keys]
if not o.track and len(quads) < 2: sys.exit("only one corner set: pass --track")

enc = ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "bgr24", "-s", f"{W}x{H}", "-r", str(fps), "-i", "-"]
enc += (["-c:v", "libx264", "-crf", "14", "-pix_fmt", "yuv420p"] if o.out.endswith(".mp4")
        else ["-c:v", "dnxhd", "-profile:v", "dnxhr_hq", "-pix_fmt", "yuv422p"]) + [o.out]
ff = subprocess.Popen(enc, stdin=subprocess.PIPE)

rng = np.random.default_rng(7)
def grid(w, h):
    g = np.full((h, w, 3), 40, np.uint8)
    for x in range(0, w, w // 16): cv2.line(g, (x, 0), (x, h), (255, 255, 255), 3)
    for y in range(0, h, h // 9): cv2.line(g, (0, y), (w, y), (255, 255, 255), 3)
    return g

ref = pts0 = last = None; q0 = quads[0]; track = []; lost = 0
def ring(q):                                   # band around the display frame, excluding the surface itself
    m = np.zeros((H, W), np.uint8); c = q.mean(0)
    cv2.fillConvexPoly(m, np.int32(c + (q - c) * 1.14), 255)
    cv2.fillConvexPoly(m, np.int32(c + (q - c) * 0.97), 0)
    return m

i = 0
while True:
    ok, f = pv.read()
    if not ok or (o.frames and i >= o.frames): break
    if o.track:
        g = cv2.cvtColor(f, cv2.COLOR_BGR2GRAY)
        if ref is None:
            ref = g; pts0 = cv2.goodFeaturesToTrack(g, 300, 0.005, 4, mask=ring(q0)); last = np.eye(3)
            if pts0 is None or len(pts0) < 12: sys.exit("too few features on the display frame: track manually")
            q = q0
        else:                                  # always against the first frame, so errors do not accumulate
            guess = cv2.perspectiveTransform(pts0, last).astype(np.float32)
            p, s1, _ = cv2.calcOpticalFlowPyrLK(ref, g, pts0, guess.copy(), winSize=(31, 31), maxLevel=3, flags=cv2.OPTFLOW_USE_INITIAL_FLOW)
            b, s2, _ = cv2.calcOpticalFlowPyrLK(g, ref, p, pts0.copy(), winSize=(31, 31), maxLevel=3, flags=cv2.OPTFLOW_USE_INITIAL_FLOW)
            good = (s1.ravel() & s2.ravel()).astype(bool) & (np.linalg.norm((b - pts0).reshape(-1, 2), axis=1) < 0.7)
            M = cv2.findHomography(pts0[good], p[good], cv2.RANSAC, 1.5)[0] if good.sum() >= 10 else None
            if M is None: lost += 1
            else: last = M
            q = cv2.perspectiveTransform(q0.reshape(-1, 1, 2), last).reshape(-1, 2)
    else:
        if i >= len(quads): break
        q = quads[i]
    track.append(q); i += 1
n = len(track)
if o.track and n > 9:                          # smooth jitter, keep real motion
    T = np.array(track); k = np.hanning(9)[1:-1]; k /= k.sum(); P = np.pad(T, ((3, 3), (0, 0), (0, 0)), "edge")
    track = [np.float32(sum(k[j] * P[t + j] for j in range(7))) for t in range(n)]

pv = opened(o.plate, o.plate_start); u = None
for i, q in enumerate(track):
    f = pv.read()[1]; ok, v = uv.read()
    if ok: u = v                                # UI too short: hold the last frame
    if u is None: sys.exit("UI video is empty")
    s = grid(u.shape[1], u.shape[0]) if o.grid else u
    h, w = s.shape[:2]; d = o.inset * w
    M = cv2.getPerspectiveTransform(np.float32([[-d, -d], [w + d, -d], [w + d, h + d], [-d, h + d]]), np.float32(q))
    side = max(np.linalg.norm(q[0] - q[1]), 1); r = side / w
    if r < 0.5: s = cv2.GaussianBlur(s, (0, 0), 0.35 / r)          # against flicker when downscaling
    ui = cv2.warpPerspective(s, M, (W, H), flags=cv2.INTER_CUBIC).astype(np.float32)
    m = cv2.warpPerspective(np.full((h, w), 255, np.uint8), M, (W, H), flags=cv2.INTER_LINEAR)
    m = cv2.GaussianBlur(m, (0, 0), 0.8).astype(np.float32)[..., None] / 255
    if o.blur: ui = cv2.GaussianBlur(ui, (0, 0), o.blur)
    base = f.astype(np.float32)
    ui = ui * o.gain + o.black + cv2.GaussianBlur(base, (0, 0), 6) * o.reflect
    if o.grain: ui += rng.normal(0, o.grain, (H, W, 1))
    ff.stdin.write(np.clip(base * (1 - m) + ui * m, 0, 255).astype(np.uint8).tobytes())
ff.stdin.close(); ff.wait()
if o.save_corners: json.dump({str(k + 1): np.round(t, 2).tolist() for k, t in enumerate(track)}, open(o.save_corners, "w"))
mv = max(float(np.linalg.norm(t - track[0], axis=1).max()) for t in track)
print(f"{n} frames, largest corner motion {mv:.1f} px, tracking lost in {lost} frames -> {o.out}")
