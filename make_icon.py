#!/usr/bin/env python3
"""Generate a clean, dynamic 1024x1024 app icon: slight tilt, one ECG sweep."""
import math
from PIL import Image, ImageDraw

S = 4
W = 1024 * S

# Simple diagonal gradient: deep blue -> teal
c1, c2 = (10, 60, 120), (0, 170, 180)
bg = Image.new("RGB", (W, W))
px = bg.load()
for y in range(W):
    for x in range(0, W, 4):
        t = (x * 0.4 + y) / (W * 1.4)
        c = tuple(int(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))
        for dx in range(4):
            if x + dx < W:
                px[x + dx, y] = c
img = bg.convert("RGBA")
d = ImageDraw.Draw(img)

# White heart, tilted slightly for motion
def heart_points(cx, cy, scale, rot_deg):
    pts = []
    rot = math.radians(rot_deg)
    for i in range(361):
        t = math.radians(i)
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        x, y = x * scale, -y * scale
        pts.append((cx + x * math.cos(rot) - y * math.sin(rot),
                    cy + x * math.sin(rot) + y * math.cos(rot)))
    return pts

d.polygon(heart_points(512 * S, 505 * S, 18.5 * S, 0), fill=(255, 255, 255, 255))

# One clean coral ECG line across the heart
ecg = [(150, 545), (360, 545), (425, 455), (490, 640), (555, 420),
       (615, 600), (660, 545), (875, 545)]
ecg = [(x * S, y * S) for x, y in ecg]
d.line(ecg, fill=(255, 77, 94, 255), width=30 * S, joint="curve")
for x, y in (ecg[0], ecg[-1]):
    r = 15 * S
    d.ellipse([x - r, y - r, x + r, y + r], fill=(255, 77, 94, 255))

out = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
out.save("HealthTestApp/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")
out.save("/home/hatch/workspace/proactivity/testflight-prep/AppIcon-original-redline-v4.png")
print("icon written")
