#!/usr/bin/env python3
"""Draw the rounded app icons from the square iOS one (needs Pillow): python3 scripts/app-icons.py (Mac, Windows) or python3 scripts/app-icons.py web

Only for places that show the picture as it is. iOS, Android's adaptive icon, Samsung and LG cut the corners themselves and need the
square, opaque picture, so those files are not touched here (APP_SPEC 1.2)."""
import io, struct, sys
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SRC = Image.open(ROOT / 'Sources/Orbo/Assets.xcassets/AppIcon.appiconset/icon.png').convert('RGB')
RADIUS = 185.4 / 824   # Apple's icon grid: a 824 px shape with a 185.4 px continuous corner on a 1024 px canvas (100 px margin)
# Apple's continuous corner, top right, as (distance from the right edge, distance from the top) in radii: start, then cubic curves
START = (1.52866483, 0)
CURVES = [((1.08849323, 0), (.86840689, 0), (.66993427, .065496)), ((.63149399, .074911),) * 3,
          ((.37282392, .16905899), (.16906013, .37282401), (.07491176, .63149399)), ((.065496, .66993427),) * 3,
          ((0, .86840689), (0, 1.08849323), (0, 1.52866483))]


def mask(n):
    """The rounded shape, n px wide, antialiased."""
    k = max(4, -(-2048 // n)); s = n * k; r = s * RADIUS; p = START; pts = [p]
    for a, b, c in CURVES:
        for i in range(1, 33):
            t = i / 32; u = 1 - t
            pts.append(tuple(u**3 * p[j] + 3 * u * u * t * a[j] + 3 * u * t * t * b[j] + t**3 * c[j] for j in (0, 1)))
        p = c
    tr = [(s - x * r, y * r) for x, y in pts]
    br = [(x, s - y) for x, y in reversed(tr)]; bl = [(s - x, s - y) for x, y in tr]; tl = [(s - x, y) for x, y in reversed(tr)]
    m = Image.new('L', (s, s)); ImageDraw.Draw(m).polygon(tr + br + bl + tl, fill=255)
    return m.resize((n, n), Image.BOX)


def icon(size, margin=0):
    n = size - 2 * margin; body = SRC.resize((n, n), Image.LANCZOS).convert('RGBA'); body.putalpha(mask(n))
    out = Image.new('RGBA', (size, size)); out.paste(body, (margin, margin)); return out


def png(im):
    b = io.BytesIO(); im.save(b, 'PNG', optimize=True); return b.getvalue()


def web():
    # web: browser tab, notifications, the phone page of the TV sign-in, installed app; the "maskable" ones stay square, the system cuts them
    for n in (192, 512):
        (ROOT / f'web/public/icon-{n}.png').write_bytes(png(icon(n)))
        (ROOT / f'web/public/icon-maskable-{n}.png').write_bytes(png(SRC.resize((n, n), Image.LANCZOS)))


def desktop():
    d = ROOT / 'desktop/src-tauri/icons'
    # macOS draws the file as it is: Apple's margin, so it is as big as its neighbours in the Dock
    mac = {n: png(icon(n, round(n * 100 / 1024))) for n in (32, 64, 128, 256, 512, 1024)}
    parts = b''.join(t + struct.pack('>I', len(mac[n]) + 8) + mac[n] for t, n in (
        (b'ic11', 32), (b'ic12', 64), (b'ic07', 128), (b'ic13', 256), (b'ic08', 256), (b'ic14', 512), (b'ic09', 512), (b'ic10', 1024)))
    (d / 'icon.icns').write_bytes(b'icns' + struct.pack('>I', len(parts) + 8) + parts)
    # Windows: neighbours fill nearly the whole square
    win = lambda n: icon(n, round(n / 32) if n >= 24 else 0)
    sizes = (32, 16, 20, 24, 40, 48, 64, 128, 256); files = [png(win(n)) for n in sizes]; at = 6 + 16 * len(sizes); head = struct.pack('<3H', 0, 1, len(sizes))
    for n, f in zip(sizes, files): head += struct.pack('<4B2H2I', n % 256, n % 256, 0, 0, 1, 32, len(f), at); at += len(f)
    (d / 'icon.ico').write_bytes(head + b''.join(files))
    for f in d.glob('*.png'): f.write_bytes(png(win(Image.open(f).width)))
    (ROOT / 'docs/icon-rounded.png').write_bytes(png(icon(512)))   # docs/icon.png stays square: AltStore and link previews


(web if sys.argv[1:] == ['web'] else desktop)()
