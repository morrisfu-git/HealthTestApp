#!/usr/bin/env python3
"""Generate a dynamic 1024x1024 app icon: tilted glowing heart + ECG pulse sweep."""
import math
from PIL import Image, ImageDraw, ImageFilter

S = 4  # supersample
W = 1024 * S

# Diagonal gradient background: deep navy -> teal -> vivid blue-violet
top = (8, 24, 64)
mid = (0, 122, 160)
bot = (88, 40, 180)
bg = Image.new("RGB", (W, W))
px = bg.load()
for y in range(W):
    for x in range(0, W, 4):
        t = (x * 0.55 + y * 0.85) / (W * 1.4)
        if t < 0.5:
            u = t * 2
            c = tuple(int(top[i] + (mid[i] - top[i]) * u) for i in range(3))
        else:
            u = (t - 0.5) * 2
            c = tuple(int(mid[i] + (bot[i] - mid[i]) * u) for i in range(3))
        for dx in range(4):
            if x + dx < W:
                px[x + dx, y] = c

img = bg.convert("RGBA")

# Speed streaks (diagonal, fading)
streak = Image.new("RGBA", (W, W), (0, 0, 0, 0))
sd = ImageDraw.Draw(streak)
for i, (yy, ln, a) in enumerate([(180, 420, 90), (260, 300, 70), (760, 380, 80), (850, 260, 60)]):
    y = yy * S
    x0 = (60 + i * 40) * S
    sd.line([(x0, y), (x0 + ln * S, y - 90 * S)], fill=(140, 230, 255, a), width=14 * S)
streak = streak.filter(ImageFilter.GaussianBlur(6 * S))
img.alpha_composite(streak)

# Orbit swoosh ring around heart (tilted ellipse arc)
ring = Image.new("RGBA", (W, W), (0, 0, 0, 0))
rd = ImageDraw.Draw(ring)
rd.arc([150 * S, 300 * S, 900 * S, 760 * S], start=200, end=520,
       fill=(120, 240, 255, 200), width=16 * S)
ring = ring.rotate(-14, resample=Image.BICUBIC, center=(W // 2, W // 2))
img.alpha_composite(ring.filter(ImageFilter.GaussianBlur(2 * S)))

# Heart shape via parametric curve, tilted, coral-red gradient fill
def heart_points(cx, cy, scale, rot_deg):
    pts = []
    rot = math.radians(rot_deg)
    for i in range(361):
        t = math.radians(i)
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        x, y = x * scale, -y * scale
        xr = x * math.cos(rot) - y * math.sin(rot)
        yr = x * math.sin(rot) + y * math.cos(rot)
        pts.append((cx + xr, cy + yr))
    return pts

heart_mask = Image.new("L", (W, W), 0)
hd = ImageDraw.Draw(heart_mask)
hd.polygon(heart_points(512 * S, 500 * S, 19.5 * S, -10), fill=255)

# Heart gradient: bright coral top-left -> deep rose bottom-right
hg = Image.new("RGB", (W, W))
hp = hg.load()
c1, c2 = (255, 110, 90), (214, 24, 84)
for y in range(W):
    for x in range(0, W, 4):
        t = (x + y) / (2 * W)
        c = tuple(int(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))
        for dx in range(4):
            if x + dx < W:
                hp[x + dx, y] = c

# Glow behind heart
glow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
glow.paste((255, 70, 110, 255), (0, 0), heart_mask)
img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(38 * S)))
img.paste(hg, (0, 0), heart_mask)

# Highlight sheen on heart
sheen = Image.new("RGBA", (W, W), (0, 0, 0, 0))
shd = ImageDraw.Draw(sheen)
shd.ellipse([300 * S, 250 * S, 560 * S, 430 * S], fill=(255, 255, 255, 70))
sheen = sheen.filter(ImageFilter.GaussianBlur(30 * S))
sheen.putalpha(Image.composite(sheen.split()[3], Image.new("L", (W, W), 0), heart_mask))
img.alpha_composite(sheen)

# ECG pulse line sweeping across with trailing echoes
ecg_pts = [(60, 560), (300, 560), (370, 470), (430, 660), (500, 380),
           (565, 640), (620, 560), (760, 560), (820, 490), (880, 560), (970, 560)]
ecg_pts = [(x * S, y * S) for x, y in ecg_pts]
for off, alpha, wid in [(-46, 70, 20), (-24, 130, 24)]:
    echo = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ed = ImageDraw.Draw(echo)
    ed.line([(x + off * S, y) for x, y in ecg_pts], fill=(140, 240, 255, alpha),
            width=wid * S, joint="curve")
    img.alpha_composite(echo.filter(ImageFilter.GaussianBlur(4 * S)))

line_glow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
lg = ImageDraw.Draw(line_glow)
lg.line(ecg_pts, fill=(160, 250, 255, 255), width=34 * S, joint="curve")
img.alpha_composite(line_glow.filter(ImageFilter.GaussianBlur(16 * S)))

ld = ImageDraw.Draw(img)
ld.line(ecg_pts, fill=(255, 255, 255, 255), width=26 * S, joint="curve")
# Round caps
for x, y in (ecg_pts[0], ecg_pts[-1]):
    r = 13 * S
    ld.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, 255))
# Pulse dot at the peak
x, y = ecg_pts[4]
r = 30 * S
ld.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, 255))
r = 17 * S
ld.ellipse([x - r, y - r, x + r, y + r], fill=(0, 200, 230, 255))

out = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
out.save("HealthTestApp/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")
out.save("/home/hatch/workspace/proactivity/testflight-prep/AppIcon-preview.png")
print("icon written")
