# Remapping the keyboard to type the proof symbols

This lets you type the 40 proof symbols in any application, not only in an editor with an input method. The symbols and their meanings are in [README.md](README.md). Nothing here changes ASCII typing: the symbols sit on extra layers (AltGr on Windows and Linux, Option on macOS), so Silica code is typed as before.

## Key assignment

One assignment is used on all three systems. "AltGr" is the right Alt key (on Windows it is Ctrl+Alt; on macOS use Option). The base layout is US. A symbol marked `Shift+` is typed with Shift added to the modifier.

| Symbol | Key (with AltGr / Option held) | Why |
|---|---|---|
| ∧ | `a` | And / All |
| ∀ | `Shift+a` | And / All |
| ∨ | `o` | Or |
| ∃ | `x` | eXists |
| ⊤ | `t` | Top; shifted is bottom |
| ⊥ | `Shift+t` | Top; shifted is bottom |
| Γ | `g` | Gamma |
| ─ | `h` | Horizontal rule line |
| ₁ | `1` | 1 gives ₁; Shift+1 is ! (not) |
| ¬ | `Shift+1` | 1 gives ₁; Shift+1 is ! (not) |
| ₂ | `2` | 2 gives ₂ |
| ₙ | `3` | 1, 2, 3 read as ₁, ₂, ₙ |
| · | `8` | * is multiplication |
| ∈ | `9` | ( reads as element of |
| ∉ | `Shift+9` | ( reads as element of |
| ≤ | `,` | < sign |
| ≥ | `.` | > sign; shifted gives ellipsis |
| … | `Shift+.` | > sign; shifted gives ellipsis |
| ≠ | `/` | /= is not equal |
| − | `-` | minus |
| ⇒ | `=` | = and + read as => and <=> |
| ⇔ | `Shift+=` | = and + read as => and <=> |
| ⊢ | `\` | |- is the turnstile; |-> is maps-to |
| ↦ | `Shift+\` | |- is the turnstile; |-> is maps-to |
| ν | `v` | v looks like nu (not `n`: Option+N is a dead key on macOS) |
| ⊆ | `s` | Subset |
| ∪ | `Shift+s` | Union (shifted subset) |
| × | `m` | Multiplication sign: product (not `x`: that is ∃) |
| ℛ | `r` | Registered names (script capital R) |
| ∅ | `0` | 0 with a slash is the empty set |
| ⟨ | `[` | Opening bracket: delivery |
| ⟩ | `]` | Closing bracket: delivery |
| ⟦ | `Shift+[` | Doubled bracket: accepted set |
| ⟧ | `Shift+]` | Doubled bracket: accepted set |
| ↑ | `k` | Kleene arrow up: undefined (not `u`: Option+U is a dead key on macOS) |
| ↓ | `j` | Kleene arrow down: defined (Vim's `j` is down, `k` is up) |
| ≡ | `c` | Congruence: three bars; c for congruent (not `e`: Option+E is a dead key on macOS) |
| ≜ | `d` | Defined |
| □ | `b` | Box (the modal "always" sign) |

Combinations avoided:

- macOS: Option+E, I, N, U and ` are dead keys for accents on the US layout, so no symbol uses them. Nothing uses Cmd or Ctrl.
- Windows: AltGr is Ctrl+Alt, so Ctrl+Alt+Delete, Ctrl+Alt+Tab and Ctrl+Alt+arrows are not used. The letters used (A, O, X, T, G, H, V, S, M, R, K, J, C, D, B) can clash with application shortcuts that use Ctrl+Alt+letter; if one does, use the hotstring or Compose routes instead.
- Linux: no Alt-only, Ctrl+Alt+F-key or Super combinations are used, and Alt+Shift (the usual layout switcher) is not touched.
- macOS already types `≤` on Option+Comma and `≥` on Option+Period, so those two agree with this table.

## macOS

### Keyboard layout with Ukelele (all applications)

I did not generate a `.keylayout` file: a correct one has to describe every key of the layout, and I could not check it here. Build it with Ukelele (free, from SIL) as follows.

1. Install Ukelele from SIL's site and open it.
2. Choose File > New From Current Input Source with the U.S. layout selected as the input source.
3. Open the keyboard window and switch it to the Option state (hold Option) and the Option+Shift state.
4. For each symbol in the table, double-click the key in the matching state and type the symbol (paste it from [README.md](README.md)). Also clear the dead keys on Option+E, I, N, U and ` only if you want those keys back to plain characters; the table does not use them.
5. Save the layout as `Silica Proof.keylayout`.
6. Copy it to `~/Library/Keyboard Layouts/` (create the folder if it is missing). To make it available to every user, use `/Library/Keyboard Layouts/` instead.
7. Log out and in again.
8. Open System Settings > Keyboard > Text Input > Input Sources > Edit, press `+`, choose the layout (it is listed under "Others"), and add it.
9. Select it in the menu bar input menu. Option+key and Option+Shift+key now type the symbols per the table.

### Text Replacements (light option)

`macos/silica_proof_text_replacements.plist` holds one text replacement per abbreviation, for example `\vdash` to `⊢`.

1. Open System Settings > Keyboard > Text Replacements.
2. Drag the plist file into the list (or select the entries it adds and confirm).
3. In a text field, type `\vdash` and then a space; it becomes `⊢`.

Limits: text replacement works only in apps that use the system text system. Many terminals, some editors (including editors with their own text engine) and password fields do not apply it. It triggers after a space or punctuation, not as you type. I have not tested the import on this machine.

## Windows

### Keyboard layout with MSKLC (all applications)

I did not generate a `.klc` file: it must list every key of the layout and I could not check it here.

1. Install Microsoft Keyboard Layout Creator 1.4.
2. File > Load Existing Keyboard, choose US.
3. Open Project > Properties and give the layout a name such as "Silica Proof".
4. Turn on the Ctrl+Alt (AltGr) and Shift+Ctrl+Alt states under View > Shift State, or the equivalent Alt+Ctrl and Shift+Alt+Ctrl columns.
5. Click each key listed in the table, and in the AltGr or Shift+AltGr column enter the symbol.
6. Project > Build DLL and Setup Package. Run the `setup.exe` it produces.
7. Open Settings > Time & language > Language & region, open the language's options, and add the new keyboard. Switch with Win+Space.

### WinCompose

1. Install WinCompose.
2. Copy `linux/XCompose` to `%USERPROFILE%\.XCompose` (the same format as on Linux).
3. Restart WinCompose. Press the Compose key (right Alt by default; set it in WinCompose settings), then a backslash, then the two letters from the table below. For example Compose, `\`, `v`, `d` gives `⊢`.

The sequences are two letters after the backslash (all 40 are different, and none is the start of another):

| Symbol | Letters after Compose and backslash |
|---|---|
| ⊢ | `\vd` |
| Γ | `\Gm` |
| ─ | `\rl` |
| ₁ | `\s1` |
| ₂ | `\s2` |
| ₙ | `\sn` |
| ₛ | `\sb` |
| ≠ | `\ne` |
| ≤ | `\le` |
| ≥ | `\ge` |
| − | `\mi` |
| · | `\cd` |
| ∧ | `\an` |
| ∨ | `\or` |
| ¬ | `\ng` |
| ⇒ | `\ip` |
| ⇔ | `\if` |
| ⊤ | `\tp` |
| ⊥ | `\bt` |
| ∀ | `\fa` |
| ∃ | `\ex` |
| ∈ | `\in` |
| ∉ | `\ni` |
| ↦ | `\mt` |
| … | `\dt` |
| ν | `\nu` |
| ⟦ | `\ll` |
| ⟧ | `\rr` |
| ⟨ | `\la` |
| ⟩ | `\ra` |
| ⊆ | `\ss` |
| ∪ | `\cu` |
| × | `\tm` |
| ℛ | `\sR` |
| ∅ | `\es` |
| ↑ | `\ua` |
| ↓ | `\da` |
| ≡ | `\eq` |
| ≜ | `\td` |
| □ | `\bx` |

### AutoHotkey v2

1. Install AutoHotkey v2.
2. Double-click `windows/silica_proof_symbols.ahk`. To run it at every login, put a shortcut to it in `shell:startup`.
3. Type `\vdash` and then Space, Tab or Enter; it becomes `⊢`. The abbreviations are the same as in [README.md](README.md). The ending key is not typed.

The script works in most applications, but not in windows that run as administrator unless the script runs as administrator too.

## Linux

### XKB layout with AltGr levels

`linux/xkb/silica_proof` is a US layout with the table above on AltGr (level 3) and AltGr+Shift (level 4).

X11:

1. `mkdir -p ~/.config/xkb/symbols` and copy `linux/xkb/silica_proof` into it.
2. Run `setxkbmap -I$HOME/.config/xkb -layout silica_proof`. Add that line to your session start-up (for example `~/.xprofile`) to keep it.
3. To go back, run `setxkbmap us`.

If your xkb-data is old and ignores `~/.config/xkb`, copy the file to `/usr/share/X11/xkb/symbols/silica_proof` as root and drop the `-I` option.

GNOME and KDE on Wayland:

- Wayland sessions read the same XKB data, so the file must be in a place the compositor searches: `~/.config/xkb/symbols/` on recent libxkbcommon, otherwise `/usr/share/X11/xkb/symbols/`. Then select the layout by name. In KDE, edit `~/.config/kxkbrc` (`LayoutList=silica_proof`) or add the layout in System Settings > Keyboard > Layouts if it is listed. In GNOME, add `('xkb', 'silica_proof')` to `org.gnome.desktop.input-sources sources` with `gsettings`.
- I could not test any Wayland step here, and some desktop versions list only layouts registered in `evdev.xml`; if yours does, use the Compose route below.

### Compose key

1. Copy `linux/XCompose` to `~/.XCompose`.
2. Enable a Compose key: GNOME Settings > Keyboard > Keyboard Shortcuts > Typing > Compose Key; KDE System Settings > Keyboard > Advanced > Position of Compose key; X11 in general: `setxkbmap -option compose:ralt`.
3. Press Compose, backslash, then the two letters from the table above.
4. GTK and Qt applications read `~/.XCompose` through their input method. If it is ignored, set `GTK_IM_MODULE=xim` (GTK) or `QT_IM_MODULE=compose` (Qt) in the environment before the application starts, and log in again. With IBus or Fcitx running, that input method may take over and the Compose file is then read only if the engine supports it.

## Which route to pick

- Layout (Ukelele, MSKLC, XKB): works in every application, one key press per symbol, but needs the symbols learned.
- Text replacement, AutoHotkey, Compose: type a readable abbreviation, but coverage depends on the application.
- Inside VS Code, Emacs or Vim, use the editor input methods described in [README.md](README.md).
