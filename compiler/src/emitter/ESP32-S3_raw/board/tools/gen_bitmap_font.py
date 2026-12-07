#!/usr/bin/env python3
# Copyright 2026 Lee Scott Barney
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
"""Generate a Silica bitmap-font module from a BDF font.

Usage: gen_bitmap_font.py [--check] [--bdf FILE] [--module NAME] [--out DIR]

Default: read board/fonts/spleen-8x16.bdf (Spleen 2.3.0, BSD-2-Clause, see fonts/LICENSE.spleen) and
write board/apps/device_lib/font_spleen_16.silica. --check regenerates into memory and compares with
the file on disk (exit 1 on difference).

Coverage: ASCII 0x20-0x7E, Latin-1 0xA0-0xFF and U+FFFD (the replacement character). Spleen has no
U+FFFD, so this script draws one (a solid diamond, REPLACEMENT_ROWS_8x16); a font that has U+FFFD uses
its own. Characters outside the coverage have no arm: the driver draws them as an empty box.

The module's shape (the driver, device_st7789_text, depends on it, so a new size is one more module
of the same shape):
  font_height() -> uint32           cell height in pixels
  font_row_bits() -> uint32         bits per stored row (a multiple of 8, at most 24)
  font_rows_per_word() -> uint32    rows in one stored word (32 // row_bits)
  font_default_advance() -> uint32  the width of the box drawn for a code point without a glyph
  glyph_advance(cp) -> uint32       (cp: int64, the type byte_at works in) the glyph's advance in pixels, 0 when the font has no glyph for cp
  glyph_word(key) -> uint32         (key: int64) key = cp * 32 + word index; row r of a glyph is word r // rows_per_word,
                                    slot r % rows_per_word, at bit shift slot * row_bits; the leftmost
                                    pixel of a row is its most significant of row_bits bits. A word
                                    that is zero has no arm (the default arm answers 0).
Each glyph is a flat `case` with one arm per value; nothing nests.
glyph_word is split into chunk functions because a `case` of 512 or more arms fails with E1069 in the
compiler; the split can be removed once that is fixed (see MAX_ARMS).
"""
import argparse, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
BOARD = os.path.normpath(os.path.join(HERE, ".."))
DEFAULT_BDF = os.path.join(BOARD, "fonts", "spleen-8x16.bdf")
DEFAULT_OUT = os.path.join(BOARD, "apps", "device_lib")
# The compiler does not parse a `case` of 512 or more arms (error E1069), so glyph_word is split into chunk functions of at most
# MAX_ARMS arms each. This split is a workaround for that compiler limit (approved by Lee, 2026-12-06): remove the chunking
# (MAX_ARMS and the chunk code in generate) once a case of that size compiles.
MAX_ARMS = 400

# Drawn by this script, not taken from the font: U+FFFD as a solid diamond, rows 0..15 of the 8x16 cell.
REPLACEMENT_ROWS_8x16 = [0x00, 0x00, 0x00, 0x00, 0x18, 0x3C, 0x7E, 0xFF, 0xFF, 0x7E, 0x3C, 0x18, 0x00, 0x00, 0x00, 0x00]

LICENCE = """{-

   Copyright 2026 Lee Scott Barney

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not USE this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
-}
"""


def wanted(cp):
    return 0x20 <= cp <= 0x7E or 0xA0 <= cp <= 0xFF or cp == 0xFFFD


def parse_bdf(path):
    """Return (bbox, comments, {cp: (dwidth, bbx, [row ints])})."""
    text = open(path, encoding="utf-8").read()
    bbox = tuple(int(v) for v in re.search(r"^FONTBOUNDINGBOX (-?\d+) (-?\d+) (-?\d+) (-?\d+)", text, re.M).groups())
    glyphs = {}
    for blk in re.finditer(r"^STARTCHAR [^\n]*\n(.*?)^ENDCHAR", text, re.M | re.S):
        b = blk.group(1)
        cp = int(re.search(r"^ENCODING (-?\d+)", b, re.M).group(1))
        if cp < 0 or not wanted(cp):
            continue
        dw = int(re.search(r"^DWIDTH (\d+)", b, re.M).group(1))
        bbx = tuple(int(v) for v in re.search(r"^BBX (-?\d+) (-?\d+) (-?\d+) (-?\d+)", b, re.M).groups())
        rows = re.search(r"^BITMAP\n(.*)", b, re.M | re.S).group(1).split()
        glyphs[cp] = (dw, bbx, [(int(r, 16), len(r) * 4) for r in rows])
    return bbox, glyphs


def cell_rows(glyph, bbox, row_bits):
    """The glyph's rows placed in the font's cell, each as a row_bits-wide int, leftmost pixel on top."""
    dw, (w, h, xo, yo), rows = glyph
    fb_w, fb_h, fb_xo, fb_yo = bbox
    ascent = fb_h + fb_yo
    top = ascent - (yo + h)
    out = [0] * fb_h
    for i, (val, nbits) in enumerate(rows):
        r = top + i
        if not 0 <= r < fb_h:
            continue
        glyph_bits = ((nbits + 7) // 8) * 8
        # bit (glyph_bits-1) of the BDF row is the glyph's column 0; column c lands at cell column xo + c
        for c in range(w):
            if (rows[i][0] >> (glyph_bits - 1 - c)) & 1:
                col = xo - fb_xo + c
                if 0 <= col < row_bits:
                    out[r] |= 1 << (row_bits - 1 - col)
    return out


def generate(bdf, module, size_label):
    bbox, glyphs = parse_bdf(bdf)
    fb_w, fb_h = bbox[0], bbox[1]
    row_bits = ((fb_w + 7) // 8) * 8
    if row_bits > 24:
        sys.exit("rows wider than 24 bits are not supported")
    rpw = 32 // row_bits
    words_per_glyph = (fb_h + rpw - 1) // rpw
    if words_per_glyph > 32:
        sys.exit("more than 32 words per glyph")
    cells = {}
    adv = {}
    for cp in sorted(wanted_all()):
        if cp in glyphs:
            cells[cp] = cell_rows(glyphs[cp], bbox, row_bits)
            adv[cp] = glyphs[cp][0]
        elif cp == 0xFFFD:
            if (fb_w, fb_h) != (8, 16):
                sys.exit("no U+FFFD in the font and no replacement drawing for this cell size")
            cells[cp] = list(REPLACEMENT_ROWS_8x16)
            adv[cp] = fb_w
        else:
            sys.exit("the font has no glyph for U+%04X" % cp)
    src = os.path.basename(bdf)
    o = [LICENCE]
    o.append("// GENERATED by board/tools/gen_bitmap_font.py from board/fonts/%s -- do not edit; run the script again.\n" % src)
    o.append("// Font: Spleen 2.3.0, Copyright (c) 2018-2026 Frederic Cambus, BSD 2-Clause (board/fonts/LICENSE.spleen).\n")
    o.append("// Cell %d x %d, %d bits per stored row, %d rows per 32-bit word, %d words per glyph.\n" % (fb_w, fb_h, row_bits, rpw, words_per_glyph))
    o.append("// Coverage: ASCII 0x20-0x7E, Latin-1 0xA0-0xFF, U+FFFD (drawn by the generator: the font has none).\n")
    o.append("// Shape (device_st7789_text depends on it): font_height, font_row_bits, font_rows_per_word,\n")
    o.append("// font_default_advance, glyph_advance(cp) (0 = no glyph), glyph_word(cp * 32 + word index).\n")
    o.append("// Row r of a glyph: word r / rows_per_word, shifted right by (r % rows_per_word) * row_bits,\n")
    o.append("// masked to row_bits; the leftmost pixel is the most significant bit of the row.\n\n")
    o.append("export font_height/0;\nexport font_row_bits/0;\nexport font_rows_per_word/0;\nexport font_default_advance/0;\n")
    o.append("export glyph_advance/1;\nexport glyph_word/1;\n\n")
    o.append("fn font_height() -> uint32 { %d }\n" % fb_h)
    o.append("fn font_row_bits() -> uint32 { %d }\n" % row_bits)
    o.append("fn font_rows_per_word() -> uint32 { %d }\n" % rpw)
    o.append("fn font_default_advance() -> uint32 { %d }\n\n" % fb_w)
    o.append("// The advance of each covered code point; a code point without an arm has no glyph.\n")
    o.append("fn glyph_advance(cp: int64) -> uint32 {\n    case cp of {\n")
    for cp in sorted(adv):
        o.append("        %d -> %d;\n" % (cp, adv[cp]))
    o.append("        _: int64 -> 0\n    }\n}\n\n")
    arms = []   # (key, word, cp, word index)
    for cp in sorted(cells):
        rows = cells[cp]
        for wi in range(words_per_glyph):
            word = 0
            for sl in range(rpw):
                r = wi * rpw + sl
                if r < fb_h:
                    word |= rows[r] << (sl * row_bits)
            if word:
                arms.append((cp * 32 + wi, word, cp, wi))
    # A case of 512 or more arms fails with E1069 (compiler limit), so the words are split into chunk functions of at most
    # MAX_ARMS arms, chosen by key shr (5 + shift) in one flat case: the largest shift (fewest chunks) that fits.
    shift = 12
    while True:
        chunks = {}
        for arm in arms:
            chunks.setdefault(arm[0] >> (5 + shift), []).append(arm)
        if max(len(v) for v in chunks.values()) <= MAX_ARMS or shift == 0:
            break
        shift -= 1
    o.append("// The stored words of each glyph, key = code point * 32 + word index, in chunks of at most %d arms.\n" % MAX_ARMS)
    o.append("// A word that is zero has no arm. glyph_word picks the chunk by key / %d (the shift operators work on unsigned types only, the key is int64).\n" % (1 << (5 + shift)))
    o.append("// The split exists only because a case with 512 or more arms fails with E1069 in the compiler; it can be removed once that is fixed.\n")
    for cid in sorted(chunks):
        o.append("fn glyph_word_chunk_%d(key: int64) -> uint32 {\n    case key of {\n" % cid)
        for key, word, cp, wi in chunks[cid]:
            o.append("        %d -> %d; // U+%04X word %d\n" % (key, word, cp, wi))
        o.append("        _: int64 -> 0\n    }\n}\n\n")
    o.append("fn glyph_word(key: int64) -> uint32 {\n    case key / %d of {\n" % (1 << (5 + shift)))
    for cid in sorted(chunks):
        o.append("        %d -> glyph_word_chunk_%d(key);\n" % (cid, cid))
    o.append("        _: int64 -> 0\n    }\n}\n")
    return "".join(o)


def wanted_all():
    return list(range(0x20, 0x7F)) + list(range(0xA0, 0x100)) + [0xFFFD]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--bdf", default=DEFAULT_BDF)
    ap.add_argument("--module", default="font_spleen_16")
    ap.add_argument("--out", default=DEFAULT_OUT)
    a = ap.parse_args()
    text = generate(a.bdf, a.module, a.module)
    path = os.path.join(a.out, a.module + ".silica")
    if a.check:
        same = os.path.exists(path) and open(path, encoding="utf-8").read() == text
        print("%s: %s" % (path, "up to date" if same else "DIFFERS"))
        sys.exit(0 if same else 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print("wrote %s (%d bytes, %d lines)" % (path, len(text), text.count("\n")))


if __name__ == "__main__":
    main()
