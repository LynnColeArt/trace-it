"""Independent T4 measurement. Run after zig build fit, from the repository root."""

from collections import defaultdict
from math import ceil, floor
from pathlib import Path
import os
import subprocess
from xml.etree import ElementTree

from PIL import Image

ROOT = Path("zig-out/fit")
FLAT = 1 / 4096
EPS = 1 / 256


def cubic(p, a, b, q):
    # Degree-elevate the chord. The two interior residuals bound the
    # deviation of the whole cubic from its linear parametrization.
    if max(abs(a - (2*p+q)/3), abs(b - (p+2*q)/3)) <= FLAT:
        yield p, q
        return
    u, v, w = (p+a)/2, (a+b)/2, (b+q)/2
    l, r = (u+v)/2, (v+w)/2
    mid = (l+r)/2
    yield from cubic(p, u, l, mid)
    yield from cubic(mid, r, w, q)


def segments(path):
    tokens = iter(path.split())

    def point():
        return complex(float(next(tokens)), float(next(tokens)))

    start = None
    for cmd in tokens:
        if cmd == "M":
            assert start is None
            start = p = point()
        elif cmd == "L":
            q = point()
            yield p, q
            p = q
        elif cmd == "C":
            a, b, q = point(), point(), point()
            yield from cubic(p, a, b, q)
            p = q
        elif cmd == "Z":
            assert p == start
            start = None
        else:
            raise ValueError(cmd)
    assert start is None


def read(svg):
    root = ElementTree.parse(svg).getroot()
    width, height = int(root.attrib["width"]), int(root.attrib["height"])
    rgb = bytearray(width*height*3)
    labels = [None] * (width*height)
    contours = {}
    for path in root:
        key = path.attrib["id"]
        color = bytes.fromhex(path.attrib["fill"][1:])
        assert key not in contours
        contours[key] = list(segments(path.attrib["d"]))
        rows = defaultdict(list)
        for a, b in contours[key]:
            low, high = sorted([a.imag, b.imag])
            for y in range(ceil(low-.5), ceil(high-.5)):
                x = a.real + (y+.5-a.imag)*(b.real-a.real)/(b.imag-a.imag)
                rows[y].append(x)
        for y, xs in rows.items():
            xs.sort()
            assert len(xs) % 2 == 0
            for l, r in zip(xs[::2], xs[1::2]):
                for x in range(ceil(l-.5), ceil(r-.5)):
                    i = y*width+x
                    assert 0 <= x < width and 0 <= y < height and labels[i] is None
                    labels[i] = key
                    rgb[3*i:3*i+3] = color
    assert None not in labels
    assert rgb == (ROOT / "input.rgb").read_bytes()
    return contours, labels, width, height


def distance(p, a, b):
    d = b-a
    t = min(1, max(0, ((p-a)/d).real)) if d else 0
    return abs(p-a-t*d)


def directed(src, dst, lower):
    # The verified half-pixel bound makes a one-pixel neighborhood sufficient.
    bins = defaultdict(list)
    for a, b in dst:
        for x in range(floor(min(a.real,b.real))-1, floor(max(a.real,b.real))+2):
            for y in range(floor(min(a.imag,b.imag))-1, floor(max(a.imag,b.imag))+2):
                bins[x, y].append((a, b))
    pending = src.copy()
    while pending:
        p, q = pending.pop()
        mid = (p+q)/2
        local = bins[floor(mid.real), floor(mid.imag)]
        a, b = min(local, key=lambda edge: distance(mid, *edge))
        d = distance(mid, a, b)
        lower = max(lower, d)
        # Distance to a set is 1-Lipschitz. Distance to a single segment
        # is convex, giving a second bound for long parallel runs.
        upper = min(d+abs(p-q)/2, max(distance(p,a,b), distance(q,a,b)))
        if upper > lower+EPS:
            pending.extend(((p,mid), (mid,q)))
    return lower


def rendered(svg, width, height, scale):
    png = svg.with_suffix(f".{scale}x.png")
    subprocess.run(["inkscape", str(svg), "-w", str(width*scale), "-o", str(png)],
                   env=dict(os.environ, NO_AT_BRIDGE="1"), check=True)
    with Image.open(png) as image:
        assert image.size == (width*scale,height*scale)
        alpha = image.convert("RGBA").getchannel("A")
        return sum(alpha.histogram()[:-1])


def main():
    print(subprocess.check_output(["inkscape", "--version"], text=True).strip())
    ref, original, width, height = read(ROOT / "boat-0.svg")
    print("mpx,lower_px,upper_px,partial_alpha_1x,partial_alpha_4x")
    for tol in (0, 200, 350, 450, 499):
        svg = ROOT / f"boat-{tol}.svg"
        paths, labels, w, h = read(svg)
        assert labels == original and (width,height) == (w,h)
        assert paths.keys() == ref.keys()
        d = 0
        for key, target in paths.items():
            if ref[key] != target:
                d = directed(ref[key], target, d)
                d = directed(target, ref[key], d)
        lo = max(0, d-FLAT)
        hi = 0 if paths == ref else d+EPS+FLAT
        assert lo <= tol/1000+1e-10
        print(f"{tol},{lo:.6f},{hi:.6f}", rendered(svg,w,h,1), rendered(svg,w,h,4), sep=",")


if __name__ == "__main__":
    main()
