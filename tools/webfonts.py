#!/usr/bin/env python3
"""Builds the module page's two fonts in module/webroot/fonts/ from Google's own files, pinned by commit and SHA-256.

  python3 -I tools/webfonts.py [--src DIR]

- GoogleSansFlex.woff2: Google Sans Flex (SIL OFL 1.1, google/fonts ofl/googlesansflex), Latin only, with the
  weight (300-800) and roundness (ROND 0-100) axes; width, slant and optical size are fixed.
- MaterialSymbolsRounded.woff2: Material Symbols Rounded (Apache 2.0, google/material-design-icons), only the
  code points in index.html's SYM table, with the fill axis (FILL 0-1) and weight 400-600; grade and optical size fixed.

Downloads from raw.githubusercontent.com, or reads the same file names from --src. Needs fontTools and brotli
(pip install fonttools brotli). The output is byte-identical for the same inputs and fontTools version.
Run it again after adding an icon to SYM in index.html: a name or code point the font doesn't have is an error,
and so is a code point the page's CSS uses (content: "\\e5ca") that SYM doesn't list.
"""
import hashlib, io, os, re, sys, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB = os.path.join(ROOT, "module", "webroot")
OUT = os.path.join(WEB, "fonts")
GF = "https://raw.githubusercontent.com/google/fonts/9af209c2898b2f685f75fff1d41048e9aaba75d9/ofl/googlesansflex/"
MD = "https://raw.githubusercontent.com/google/material-design-icons/10ecc14790612ca8fd164e3f4ffe9c16fc50d5b7/variablefont/"
SRC = {
    "GoogleSansFlex.ttf": (GF + "GoogleSansFlex%5BROND,opsz,slnt,wdth,wght%5D.ttf", "a9ac770798857d5e8ac593ced42b22e40a7c08cec98319f92b0eccc2783a77ba"),
    "MSR.ttf": (MD + "MaterialSymbolsRounded%5BFILL,GRAD,opsz,wght%5D.ttf", "7e74e36533ccee12c2b81e75bfcf3ccf123d3bb7e7e46d65d94445f23db0c97c"),
    "MSR.codepoints": (MD + "MaterialSymbolsRounded%5BFILL,GRAD,opsz,wght%5D.codepoints", "a7404d9e5a1b63f496cf05ace45d386075886b5a7f123fba9f29527cb6006fde"),
}
# Basic Latin, Latin-1, general punctuation (dashes, quotes, bullet, ellipsis), arrows, minus, trade mark
TEXT = list(range(0x20, 0x7F)) + list(range(0xA0, 0x100)) + list(range(0x2010, 0x2028)) + list(range(0x2030, 0x203B)) \
    + [0x2190, 0x2191, 0x2192, 0x2193, 0x2212, 0x2122]


def fetch(name, src):
    url, want = SRC[name]
    if src:
        data = open(os.path.join(src, name), "rb").read()
    else:
        with urllib.request.urlopen(url, timeout=120) as r:
            data = r.read()
    got = hashlib.sha256(data).hexdigest()
    if want and got != want:
        sys.exit(f"{name}: SHA-256 {got}, expected {want}")
    return data


def build(data, unicodes, limits, out, features):
    from fontTools import subset
    from fontTools.ttLib import TTFont
    from fontTools.varLib import instancer
    f = TTFont(io.BytesIO(data), recalcTimestamp=False)
    o = subset.Options()
    o.layout_features = features
    o.name_IDs = ["*"]; o.name_languages = ["*"]; o.notdef_outline = True; o.drop_tables += ["DSIG"]
    s = subset.Subsetter(o); s.populate(unicodes=unicodes); s.subset(f)   # subset first: the instancer chokes on the whole font
    f = instancer.instantiateVariableFont(f, limits)
    f.flavor = "woff2"
    f.save(os.path.join(OUT, out))
    print(f"{out}: {os.path.getsize(os.path.join(OUT, out))} bytes")


def main():
    src = sys.argv[sys.argv.index("--src") + 1] if "--src" in sys.argv else None
    from fontTools.ttLib import TTFont
    html = open(os.path.join(WEB, "index.html"), encoding="utf-8").read()
    table = dict(re.findall(r'(\w+): "([0-9a-f]{4,5})"', re.search(r"const SYM = \{(.*?)\};", html, re.S).group(1)))
    msr = fetch("MSR.ttf", src)
    names = {}
    for line in fetch("MSR.codepoints", src).decode().splitlines():
        n, c = line.split()
        names.setdefault(int(c, 16), set()).add(n)
    cmap = TTFont(io.BytesIO(msr)).getBestCmap()
    bad = [f"{n} ({c})" for n, c in table.items() if int(c, 16) not in cmap or n not in names.get(int(c, 16), set()) | {cmap.get(int(c, 16))}]
    if bad:
        sys.exit("SYM names whose code point isn't that icon in Material Symbols Rounded: " + ", ".join(bad))
    css = {c.lower() for c in re.findall(r'content: "\\([0-9a-fA-F]{4,5})"', html)}
    if css - set(table.values()):
        sys.exit("the CSS uses code points SYM doesn't list: " + ", ".join(sorted(css - set(table.values()))))
    os.makedirs(OUT, exist_ok=True)
    build(fetch("GoogleSansFlex.ttf", src), TEXT, {"slnt": 0, "wdth": 100, "opsz": 18, "wght": (300, 800), "ROND": (0, 100)},
          "GoogleSansFlex.woff2", ["kern", "liga", "calt", "ccmp", "locl", "mark", "mkmk", "tnum", "case"])
    build(msr, sorted(int(c, 16) for c in table.values()), {"GRAD": 0, "opsz": 24, "wght": (400, 600), "FILL": (0, 1)},
          "MaterialSymbolsRounded.woff2", [])
    print(f"{len(table)} icons: {' '.join(sorted(table))}")


if __name__ == "__main__":
    main()
