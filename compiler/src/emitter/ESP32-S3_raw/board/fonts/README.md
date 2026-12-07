# Source fonts for the board's text drivers

| File | What | Licence |
|---|---|---|
| `spleen-8x16.bdf` | Spleen 2.3.0, 8x16 bitmap font, Copyright (c) 2018-2026 Frederic Cambus, https://github.com/fcambus/spleen (downloaded unchanged from the repository's `spleen-8x16.bdf`) | BSD 2-Clause, `LICENSE.spleen` (the copyright notice and the licence text must stay with the font and with anything generated from it) |

`../tools/gen_bitmap_font.py` turns a BDF into a Silica module (`../apps/device_lib/font_spleen_16.silica`
for this file). The generated module carries the attribution in its header. Spleen has no U+FFFD
(replacement character); the script draws one (a solid diamond), which is the only glyph not taken
from the font.

Code points are `int64`, the type `byte_at` returns, and the generated `glyph_word(cp, index)` takes the code point as `int64` and the word index as `uint32`, so the text path needs no data type conversion.
