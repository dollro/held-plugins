#!/usr/bin/env python3
"""Checks a take against the blockout: technical specs via ffprobe, picture via a comparison sheet.

  python3 qa_sheet.py reference.mp4 take.mp4 sheet.jpg [--fps 24] [--per-second 1]

Each row pair: blockout on top, take below, same timestamps. Exit code 1 on a technical mismatch.
"""
import argparse, json, subprocess, sys
import cv2, numpy as np
a = argparse.ArgumentParser(); [a.add_argument(n) for n in ("ref", "take", "out")]
a.add_argument("--fps", type=float, default=24); a.add_argument("--per-second", type=float, default=1)
o = a.parse_args()
def info(p):
    s = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
        "stream=width,height,r_frame_rate:format=duration", "-of", "json", p]))
    n, d = s["streams"][0]["r_frame_rate"].split("/")
    return s["streams"][0]["width"], s["streams"][0]["height"], int(n) / int(d), float(s["format"]["duration"])
r, t = info(o.ref), info(o.take); bad = []
if abs(t[3] - r[3]) > 0.1: bad.append(f"duration {t[3]:.2f} s instead of {r[3]:.2f} s")
if abs(t[2] - o.fps) > 0.01: bad.append(f"{t[2]:.3f} fps instead of {o.fps}")
if abs(t[0] / t[1] - r[0] / r[1]) > 0.02: bad.append(f"aspect ratio {t[0]}x{t[1]}")
def grab(p, s):
    c = cv2.VideoCapture(p); c.set(cv2.CAP_PROP_POS_MSEC, s * 1000); ok, f = c.read()
    return cv2.resize(f, (480, 270), interpolation=cv2.INTER_AREA) if ok else np.zeros((270, 480, 3), np.uint8)
ts = np.arange(0.5 / o.per_second, min(r[3], t[3]), 1 / o.per_second); rows = []
for k in range(0, len(ts), 4):
    part = ts[k:k + 4]
    for p, name in ((o.ref, "Blockout"), (o.take, "Take")):
        cells = []
        for s in part:
            f = grab(p, s); cv2.rectangle(f, (0, 0), (190, 26), (0, 0, 0), -1)
            cv2.putText(f, f"{name} {s:.1f} s", (6, 19), cv2.FONT_HERSHEY_SIMPLEX, 0.55, (255, 255, 255), 1, cv2.LINE_AA); cells.append(f)
        cells += [np.zeros((270, 480, 3), np.uint8)] * (4 - len(part)); rows.append(np.hstack(cells))
cv2.imwrite(o.out, np.vstack(rows), [cv2.IMWRITE_JPEG_QUALITY, 88])
print("technical check OK" if not bad else "MISMATCH: " + "; ".join(bad), "->", o.out); sys.exit(bool(bad))
