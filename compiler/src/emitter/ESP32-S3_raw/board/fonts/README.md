# Source fonts for the board's text drivers

| File | What | Licence |
|---|---|---|
| `spleen-8x16.bdf` | Spleen 2.3.0, 8x16 bitmap font, Copyright (c) 2018-2026 Frederic Cambus, https://github.com/fcambus/spleen (downloaded unchanged from the repository's `spleen-8x16.bdf`) | BSD 2-Clause, `LICENSE.spleen` (the copyright notice and the licence text must stay with the font and with anything generated from it) |

`../tools/gen_bitmap_font.py` turns a BDF into a Silica module (`../apps/device_lib/font_spleen_16.silica`
for this file). The generated module carries the attribution in its header. Spleen has no U+FFFD
(replacement character); the script draws one (a solid diamond), which is the only glyph not taken
from the font.

The generated `glyph_word` is split into chunk functions of at most 400 arms each (`MAX_ARMS` in the
script). The split exists only because the compiler fails on a `case` with 512 or more arms (error
E1069); it was approved as a workaround on 2026-12-06 and can be removed (one flat `case`, no chunk
functions) once the compiler is fixed. Code points and glyph keys are `int64`, the type `byte_at`
returns, so the text path needs no data type conversion for them.
