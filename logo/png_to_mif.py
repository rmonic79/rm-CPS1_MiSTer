#!/usr/bin/env python3
# This file is part of rm-CPS1_MiSTer.
#
# rm-CPS1_MiSTer is free software: you can redistribute it and/or modify it under the terms of the GNU General
# Public License as published by the Free Software Foundation, either version 3 of the License, or (at your
# option) any later version. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
# without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General
# Public License for more details: LICENSE in the root of the repository, or <https://www.gnu.org/licenses/>.
#
# Author: Umberto Parisi (rmonic79)
#
# Converts LogoJoystickCentraleNoAlpha.png, 48x48, to 2 bits per pixel (4 colours).
# Output: logo.mem (2304 words of 2 bits), and the palette printed on the screen.

from PIL import Image
import sys
from collections import Counter

src = "LogoJoystickCentraleNoAlpha.png"
img = Image.open(src).convert("RGB")
print(f"size: {img.size}, mode: {img.mode}")

# Count the colours
pixels = list(img.getdata())
counter = Counter(pixels)
print(f"unique colors: {len(counter)}")
for c, n in counter.most_common():
    print(f"  {c}: {n} px")

# The 4 most frequent colours -> index 0..3
top4 = [c for c, _ in counter.most_common(4)]
while len(top4) < 4:
    top4.append((0,0,0))
pal = {c: i for i, c in enumerate(top4)}

W, H = img.size

with open("logo.mem", "w") as f:
    for y in range(H):
        for x in range(W):
            c = pixels[y*W + x]
            if c in pal:
                idx = pal[c]
            else:
                idx = min(pal.items(), key=lambda kv: sum((a-b)**2 for a,b in zip(kv[0],c)))[1]
            f.write(f"{idx:02b}\n")

# Print the palette in Verilog format
print("\n// Palette (RGB888):")
for i, c in enumerate(top4):
    r, g, b = c
    print(f"// pal[{i}] = 24'h{r:02X}{g:02X}{b:02X}  // RGB({r},{g},{b})")
print(f"\nGenerated logo.mem: {W*H} entries x 2 bit = {W*H*2} bits ({(W*H*2)//1024}.{((W*H*2)%1024)//100} kbit)")
