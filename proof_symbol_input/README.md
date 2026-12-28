# Proof symbol input

Editor input methods for typing the Unicode symbols of Silica's proof notation directly. Type a backslash abbreviation such as `\vdash` and it becomes `⊢`, as in Lean and Agda. The symbols are listed in `compiler/design_documents/how_to_write_code_with_proofs.md`.

These methods only add symbols. Silica code stays ASCII (for example `<=`); nothing here changes ASCII typing.

Files:

- `vscode/silica-proof-symbols.code-snippets`: VS Code user snippets.
- `vscode/lean4-settings-snippet.json`: optional settings for the Lean 4 extension (as-you-type replacement).
- `emacs/silica-proof-input.el`: Emacs input method `silica-proof`.
- `vim/silica_proof_symbols.vim`: Vim and Neovim insert-mode mappings and digraphs.
- `keyboard_remapping.md`: remapping the keyboard at the OS level (macOS, Windows, Linux), with one key table for all three.
- `linux/xkb/silica_proof`, `linux/XCompose`, `windows/silica_proof_symbols.ahk`, `macos/silica_proof_text_replacements.plist`: ready-to-use files for that guide.

## Symbols

Symbols (40, the set listed in the how-to):

| Symbol | Code point | Abbreviations | Meaning |
|---|---|---|---|
| Γ | U+0393 | `\Gamma` | The context: the bindings and facts known at this point |
| ⊢ | U+22A2 | `\vdash` | "proves": what is on the right holds in the context on the left |
| ─ | U+2500 | `\rule` | Rule line: separates premises (above) from the conclusion (below) |
| ₁ | U+2081 | `\_1` | Subscript one: numbers similar items |
| ₂ | U+2082 | `\_2` | Subscript two: numbers similar items |
| ₙ | U+2099 | `\_n` | Subscript n: numbers similar items |
| ₛ | U+209B | `\_s` | Subscript s: marks the private set of a behaviour, as in ⟦b⟧ₛ |
| ≠ | U+2260 | `\ne`, `\neq` | Not equal |
| ≤ | U+2264 | `\le` | Less than or equal; may be chained |
| ≥ | U+2265 | `\ge` | Greater than or equal |
| − | U+2212 | `\minus` | Subtraction |
| · | U+00B7 | `\cdot` | Multiplication by a constant (linear arithmetic only) |
| ∧ | U+2227 | `\and`, `\wedge` | And, inside one proposition |
| ∨ | U+2228 | `\or`, `\vee` | Or |
| ¬ | U+00AC | `\neg`, `\lnot` | Not |
| ⇒ | U+21D2 | `\Rightarrow`, `\=>` | Implies |
| ⇔ | U+21D4 | `\Leftrightarrow`, `\<=>` | If and only if |
| ⊤ | U+22A4 | `\top` | True: always holds |
| ⊥ | U+22A5 | `\bot` | False: never holds |
| ∀ | U+2200 | `\forall`, `\all` | For every |
| ∃ | U+2203 | `\exists`, `\ex` | There is at least one |
| ∈ | U+2208 | `\in` | Is an element of a list, range or atom set |
| ∉ | U+2209 | `\notin` | Is not an element of |
| ↦ | U+21A6 | `\mapsto` | Substitution arrow in [x ↦ e]: every x replaced by e |
| … | U+2026 | `\dots`, `\ldots` | Ellipsis, as in a substitution [x ↦ …] |
| ν | U+03BD | `\nu` | Creation binder in spawn rules: introduces the new reference |
| ⟦ | U+27E6 | `\llbracket` | Opens an accepted set: ⟦a⟧ is the set of messages a accepts |
| ⟧ | U+27E7 | `\rrbracket` | Closes an accepted set |
| ⟨ | U+27E8 | `\langle` | Opens delivery: a⟨m⟩ means message m is delivered to a |
| ⟩ | U+27E9 | `\rangle` | Closes delivery |
| ⊆ | U+2286 | `\subseteq` | Is a subset of |
| ∪ | U+222A | `\cup` | Union of two sets, as in ⟦store⟧ ≜ ⟦carrier⟧ ∪ {:sync} |
| × | U+00D7 | `\times` | Cartesian product of two sets, as in {:deposit} × int64 |
| ℛ | U+211B | `\scrR` | The set of registered names |
| ∅ | U+2205 | `\emptyset` | The empty set; non-empty is written S ≠ ∅ |
| ↑ | U+2191 | `\uparrow` | Undefined: t↑ means the term t has no value and the actor ends without a new state |
| ↓ | U+2193 | `\downarrow` | Defined: t↓ means the term t has a value (the actor survives) |
| ≡ | U+2261 | `\equiv` | Congruence: a ≡ b (mod m) means a and b differ by a multiple of m |
| ≜ | U+225C | `\triangleq` | Is defined as: introduces a name, as in ⟦a⟧ ≜ … |
| □ | U+25A1 | `\Box` | Always, within a time window: □<d ¬ a⟨m⟩ means a never receives m before d |

The how-to also lists symbols that are plain ASCII (`:`, `,`, `=`, `<`, `>`, `+`, `.`, `[a, b)`, `{ … }`, `rec`); they need no input method. The first abbreviation in each row is the canonical one. To type the symbols in any application, see [keyboard_remapping.md](keyboard_remapping.md).

## VS Code

Snippets expand on Tab or Enter; they do not replace text as you type.

1. Open the command palette (macOS `Cmd+Shift+P`, Windows and Linux `Ctrl+Shift+P`) and run "Snippets: Configure Snippets".
2. Choose "New Global Snippets file...", name it `silica-proof-symbols`, then replace its contents with `vscode/silica-proof-symbols.code-snippets`. Or copy the file into the user snippets folder directly:
   - macOS: `~/Library/Application Support/Code/User/snippets/`
   - Windows: `%APPDATA%\Code\User\snippets\`
   - Linux: `~/.config/Code/User/snippets/`
3. Type `\vdash` and press Tab (or Enter when the suggestion is shown) to get `⊢`. If no suggestion appears, press `Ctrl+Space`. The suggestion popup must be allowed in the file type; for plain text and Markdown set `"editor.quickSuggestions": {"other": "on", "comments": "on", "strings": "on"}` if needed.

Scope: the snippets file has no `scope` property, so it applies to all file types, which also covers Markdown design documents. The repo defines a VS Code language with id `silica` (`editor_support/VSCode/.vscode/extensions/silica-language`, files `.silica`). To limit the snippets to `.silica` files, add `"scope": "silica"` to each snippet, or move the snippets to a `silica.json` file in the same snippets folder (a file named after a language id applies only to that language).

Alternative, as-you-type replacement: the Lean 4 extension (`leanprover.lean4`) has a setting `lean4.input.customTranslations` ("Add additional input Unicode translations") and `lean4.input.languages` (enable its Unicode input in other file types; default `["lean4", "lean"]`). Merge `vscode/lean4-settings-snippet.json` into your `settings.json` (command palette: "Preferences: Open User Settings (JSON)"). This installs the Lean extension, whose own abbreviations also become active for the listed languages. Your keys are entered without the backslash in the setting. I confirmed these setting names from the extension's `package.json`; I did not run it.

## Emacs

1. Put `emacs/silica-proof-input.el` somewhere on your `load-path`, for example `~/.emacs.d/lisp/` (macOS and Linux) or `%APPDATA%\.emacs.d\lisp\` (Windows; `~` is `%APPDATA%` unless `HOME` is set). Init file: `~/.emacs.d/init.el` or `~/.config/emacs/init.el` (macOS, Linux), `%APPDATA%\.emacs.d\init.el` (Windows).
2. Add to `init.el`:

   ```elisp
   (add-to-list 'load-path "~/.emacs.d/lisp")
   (require 'silica-proof-input)
   ```

   Or load it by path: `(load "/path/to/proof_symbol_input/emacs/silica-proof-input.el")`.
3. Activate it for the current buffer with `C-u C-\ silica-proof RET`, or `M-x set-input-method RET silica-proof RET`. After that `C-\` toggles it. Type `\vdash` to get `⊢`; while it is active, a backslash starts an abbreviation.
4. Optional: enable it automatically in `.silica` files (adjust the mode name to your Silica major mode, or use `find-file-hook`):

   ```elisp
   (add-hook 'find-file-hook
             (lambda ()
               (when (and buffer-file-name
                          (string-match-p "\\.silica\\'" buffer-file-name))
                 (silica-proof-input-enable))))
   ```

## Vim and Neovim

The file defines insert-mode mappings such as `inoremap \vdash ⊢`, plus digraphs. Abbreviations (`iabbrev`) do not work reliably with a leading backslash, so mappings are used.

`timeoutlen` interaction: some abbreviations are prefixes of others (`\le` and `\lambda`, `\in` and `\iff`, `\to` and `\top`). Vim waits for `timeoutlen` (default 1000 ms) after such a prefix before it expands the shorter one. Lower it (for example `set timeoutlen=400`) if the wait is annoying, or keep typing the next character to resolve it at once.

Install:

- Vim, macOS and Linux: copy the file to `~/.vim/plugin/`, or add `source /path/to/proof_symbol_input/vim/silica_proof_symbols.vim` to `~/.vimrc`.
- Vim, Windows: copy it to `%USERPROFILE%\vimfiles\plugin\`, or add the `source` line to `%USERPROFILE%\_vimrc`.
- Neovim, macOS and Linux: copy it to `~/.config/nvim/plugin/`, or `source` it from `~/.config/nvim/init.vim`.
- Neovim, Windows: copy it to `%LOCALAPPDATA%\nvim\plugin\`, or `source` it from `%LOCALAPPDATA%\nvim\init.vim`.

Only for `*.silica` files: put `let g:silica_proof_symbols_scope = 'silica'` in your vimrc before the file is loaded. The mappings are then made buffer-local on `FileType silica`. If your setup does not set that filetype, add `autocmd BufRead,BufNewFile *.silica set filetype=silica`.

Digraphs: type `CTRL-K` and two characters, for example `CTRL-K |-` gives `⊢`, `CTRL-K FA` gives `∀`, `CTRL-K TE` gives `∃`, `CTRL-K OS` gives `□` (Vim's standard digraph). The full list is at the end of `vim/silica_proof_symbols.vim`; `:digraphs` shows them in Vim. The subscripts ₁, ₂, ₙ and ₛ have no digraph (Vim has none for subscript letters); type `\_1`, `\_2`, `\_n` or `\_s` instead.
