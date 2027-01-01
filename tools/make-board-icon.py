# Draws gui/boardIcon.dds (menu symbol "Unser Hof": clipboard), same method as the Hofwirtschaft icon:
# thin light lines on transparent, 512x512, DXT5 with mipmaps.
# Run: C:\GameServer\tools\venv-lua\Scripts\python.exe -I tools\make-board-icon.py
# With "suche" it draws gui/tabSuche.dds (magnifying glass, tab "Suche" of the build menu) instead.
import math, os, struct, sys

W = H = 512
HALF = 6.0
COLOR = (235, 239, 227)

def rect(x0, y0, x1, y1):
    return [((x0, y0), (x1, y0)), ((x1, y0), (x1, y1)), ((x1, y1), (x0, y1)), ((x0, y1), (x0, y0))]

# board: top edge is interrupted by the clip
SEGMENTS = [((176, 80), (84, 80)), ((84, 80), (84, 488)), ((84, 488), (428, 488)), ((428, 488), (428, 80)),
            ((428, 80), (336, 80))]
SEGMENTS += rect(176, 50, 336, 122)
SEGMENTS += [((222, 24), (290, 24)), ((222, 24), (222, 50)), ((290, 24), (290, 50))]
for y in (200, 296, 392):      # three tasks: tick and line
    SEGMENTS += [((136, y), (158, y + 22)), ((158, y + 22), (196, y - 20)), ((236, y), (376, y))]

if sys.argv[1:] == ['suche']:
    HALF = 15.0
    ring = [(216 + 132 * math.cos(math.radians(a)), 216 + 132 * math.sin(math.radians(a))) for a in range(0, 360, 12)]
    SEGMENTS = [(ring[i], ring[(i + 1) % len(ring)]) for i in range(len(ring))] + [((312, 312), (436, 436))]

def d_seg(px, py, a, b):
    ax, ay = a; bx, by = b
    dx, dy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - ax - t * dx, py - ay - t * dy)

alpha = [[int(round(255 * max(0.0, min(1.0, HALF + 0.5 - min(d_seg(x + 0.5, y + 0.5, a, b) for a, b in SEGMENTS)))))
          for x in range(W)] for y in range(H)]

def half(src):
    n = len(src) // 2
    return [[(src[2*y][2*x] + src[2*y][2*x+1] + src[2*y+1][2*x] + src[2*y+1][2*x+1] + 2) // 4 for x in range(n)] for y in range(n)]

F565 = ((COLOR[0]*31+127)//255) << 11 | ((COLOR[1]*63+127)//255) << 5 | ((COLOR[2]*31+127)//255)

def block(img, bx, by):
    a = [img[by+j][bx+i] for j in range(4) for i in range(4)]
    levels = [255, 0] + [((7-k)*255) // 7 for k in range(1, 7)]
    bits = 0
    for i, v in enumerate(a):
        bits |= min(range(8), key=lambda k: abs(levels[k]-v)) << (3*i)
    return bytes([255, 0]) + bits.to_bytes(6, "little") + struct.pack("<HHI", F565, F565, 0)

levels = [alpha]
while len(levels[-1]) > 4:
    levels.append(half(levels[-1]))
data = b"".join(block(img, bx, by) for img in levels for by in range(0, len(img), 4) for bx in range(0, len(img), 4))
header = b"DDS " + struct.pack("<I", 124) + struct.pack("<I", 0x1 | 0x2 | 0x4 | 0x1000 | 0x20000 | 0x80000)
header += struct.pack("<II", H, W) + struct.pack("<I", (W//4)*(H//4)*16) + struct.pack("<II", 0, len(levels)) + b"\0"*44
header += struct.pack("<II", 32, 0x4) + b"DXT5" + struct.pack("<5I", 0, 0, 0, 0, 0)
header += struct.pack("<I", 0x1000 | 0x8 | 0x400000) + struct.pack("<4I", 0, 0, 0, 0)
out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "gui",
                   "tabSuche.dds" if sys.argv[1:] == ["suche"] else "boardIcon.dds")
open(out, "wb").write(header + data)
print("written", out, len(header) + len(data))
