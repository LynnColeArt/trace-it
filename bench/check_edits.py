"""Compare the layered SVGs produced by zig build edits with scene sample renders."""
from pathlib import Path
import os
import subprocess
from xml.etree import ElementTree as Tree

from PIL import Image


def main():
    root = Path("zig-out/edits")
    print(subprocess.check_output(["inkscape", "--version"], text=True).strip())
    count = 0
    for family in ("disk", "gap", "ellipse", "diamond"):
        for method in ("visible", "convex", "straight", "tangent", "regularized"):
            original = None
            for edit in ("none", "remove", "move"):
                svg = root / f"{family}-{method}-{edit}.svg"
                groups = Tree.parse(svg).findall("{http://www.w3.org/2000/svg}g")
                ids = [group.attrib["id"] for group in groups]
                assert len(set(ids)) == len(ids)
                if edit == "none":
                    original = ids
                elif edit == "remove":
                    assert len(ids) + 1 == len(original)
                    assert ids == [k for k in original if k in ids]
                else:
                    assert ids == original
                    assert sum("transform" in g.attrib for g in groups) == 1
                if family == "gap":
                    assert svg.read_bytes() == (root / f"disk-{method}-{edit}.svg").read_bytes()
                png = svg.with_suffix(".png")
                subprocess.run(["inkscape", str(svg), "-o", str(png)],
                               env=dict(os.environ, NO_AT_BRIDGE="1"), check=True)
                with Image.open(png) as image:
                    assert image.size == (128, 128)
                    assert image.convert("RGBA").getchannel("A").getextrema() == (255, 255)
                    assert image.convert("RGB").tobytes() == svg.with_suffix(".rgb").read_bytes(), svg
                count += 1
    print(f"{count} SVGs agree with the object renderer, including deletion and translation")


if __name__ == "__main__":
    main()
