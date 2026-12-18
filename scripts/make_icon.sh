#!/bin/bash
# Draw a simple clay-style Toon Studio icon and turn it into a .icns with
# iconutil. Usage: scripts/make_icon.sh [output.icns]
set -euo pipefail

OUT="${1:-ToonStudio.icns}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/toon-icon.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

python3 - "$TMP/icon_1024.png" <<'PY'
import math
import sys
from PIL import Image, ImageDraw, ImageFilter

size = 1024
img = Image.new("RGBA", (size, size), (0, 0, 0, 0))

# Warm dark studio backdrop with a soft vignette.
bg = Image.new("RGBA", (size, size), (0, 0, 0, 0))
draw = ImageDraw.Draw(bg)
for y in range(size):
    t = y / (size - 1)
    r = int(58 + 34 * (1 - t))
    g = int(38 + 22 * (1 - t))
    b = int(28 + 16 * (1 - t))
    draw.line([(0, y), (size, y)], fill=(r, g, b, 255))
# Rounded square mask.
mask = Image.new("L", (size, size), 0)
ImageDraw.Draw(mask).rounded_rectangle([56, 56, size - 56, size - 56], radius=190, fill=255)
img.paste(bg, (0, 0), mask)

# Soft floor shadow under the clay head.
shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
ImageDraw.Draw(shadow).ellipse([230, 780, 800, 930], fill=(0, 0, 0, 120))
shadow = shadow.filter(ImageFilter.GaussianBlur(34))
img = Image.alpha_composite(img, Image.composite(shadow, Image.new("RGBA", (size, size), (0, 0, 0, 0)), mask))

# Clay dog head, ears, muzzle and scarf.
clay = Image.new("RGBA", (size, size), (0, 0, 0, 0))
d = ImageDraw.Draw(clay)
# Left ear (upright).
d.ellipse([270, 190, 420, 560], fill=(206, 170, 128, 255))
# Right ear (floppy).
d.ellipse([600, 360, 760, 690], fill=(178, 138, 98, 255))
# Head.
d.ellipse([292, 280, 732, 760], fill=(236, 222, 198, 255))
# Muzzle.
d.ellipse([390, 520, 650, 760], fill=(250, 242, 226, 255))
# Scarf at the bottom of the head.
d.rounded_rectangle([300, 700, 730, 790], radius=44, fill=(196, 126, 44, 255))
d.ellipse([520, 700, 650, 860], fill=(172, 104, 34, 255))
# Eyes.
d.ellipse([398, 452, 462, 528], fill=(38, 28, 24, 255))
d.ellipse([562, 452, 626, 528], fill=(38, 28, 24, 255))
d.ellipse([414, 464, 434, 488], fill=(255, 250, 240, 255))
d.ellipse([578, 464, 598, 488], fill=(255, 250, 240, 255))
# Nose and mouth.
d.ellipse([482, 566, 552, 622], fill=(42, 30, 26, 255))
d.arc([450, 600, 586, 700], start=20, end=160, fill=(60, 42, 34, 255), width=10)
# Eyebrow spots.
d.ellipse([400, 400, 452, 432], fill=(214, 176, 128, 255))
d.ellipse([572, 400, 624, 432], fill=(214, 176, 128, 255))

# Clay shading: soft highlight and rim, plus faint fingerprint rings.
shade = Image.new("RGBA", (size, size), (0, 0, 0, 0))
sd = ImageDraw.Draw(shade)
sd.ellipse([360, 320, 600, 520], fill=(255, 250, 240, 70))
sd.arc([300, 290, 740, 760], start=200, end=330, fill=(120, 88, 60, 70), width=18)
for i in range(6):
    cx, cy = 640 + i * 4, 600 - i * 3
    sd.arc([cx - 60, cy - 60, cx + 60, cy + 60], start=20, end=210, fill=(150, 116, 82, 34), width=3)
shade = shade.filter(ImageFilter.GaussianBlur(10))

clay = Image.alpha_composite(clay, shade)
# Keep clay inside the rounded square.
img = Image.alpha_composite(img, Image.composite(clay, Image.new("RGBA", (size, size), (0, 0, 0, 0)), mask))

# Tiny warm gleam in the eyes.
gleam = Image.new("RGBA", (size, size), (0, 0, 0, 0))
ImageDraw.Draw(gleam).ellipse([410, 460, 426, 476], fill=(255, 255, 255, 210))
img = Image.alpha_composite(img, gleam)

img.save(sys.argv[1])
PY

ICONSET="$TMP/ToonStudio.iconset"
mkdir -p "$ICONSET"
make_icon() {
    local px="$1" name="$2"
    sips -z "$px" "$px" "$TMP/icon_1024.png" --out "$ICONSET/$name" >/dev/null
}
make_icon 16  icon_16x16.png
make_icon 32  icon_16x16@2x.png
make_icon 32  icon_32x32.png
make_icon 64  icon_32x32@2x.png
make_icon 128 icon_128x128.png
make_icon 256 icon_128x128@2x.png
make_icon 256 icon_256x256.png
make_icon 512 icon_256x256@2x.png
make_icon 512 icon_512x512.png
make_icon 1024 icon_512x512@2x.png

mkdir -p "$(dirname "$OUT")"
iconutil -c icns "$ICONSET" -o "$OUT"
echo "Icon written to $OUT"
