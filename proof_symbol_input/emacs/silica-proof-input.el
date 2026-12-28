;;; silica-proof-input.el --- Input method for Silica proof notation  -*- lexical-binding: t; -*-

;;; Commentary:
;; Quail input method `silica-proof'.  Type a backslash abbreviation such
;; as \vdash and it becomes the symbol.  Only adds symbols.

;;; Code:

(require 'quail)

(quail-define-package
 "silica-proof" "UTF-8" "⊢" t
 "Input method for the Unicode symbols of Silica proof notation.
Type a backslash abbreviation, for example \\vdash gives ⊢."
 nil t nil nil nil nil nil nil nil nil t)

(quail-define-rules
 ("\\Gamma" ?Γ)
 ("\\vdash" ?⊢)
 ("\\rule" ?─)
 ("\\_1" ?₁)
 ("\\_2" ?₂)
 ("\\_n" ?ₙ)
 ("\\_s" ?ₛ)
 ("\\ne" ?≠)
 ("\\neq" ?≠)
 ("\\le" ?≤)
 ("\\ge" ?≥)
 ("\\minus" ?−)
 ("\\cdot" ?·)
 ("\\and" ?∧)
 ("\\wedge" ?∧)
 ("\\or" ?∨)
 ("\\vee" ?∨)
 ("\\neg" ?¬)
 ("\\lnot" ?¬)
 ("\\Rightarrow" ?⇒)
 ("\\=>" ?⇒)
 ("\\Leftrightarrow" ?⇔)
 ("\\<=>" ?⇔)
 ("\\top" ?⊤)
 ("\\bot" ?⊥)
 ("\\forall" ?∀)
 ("\\all" ?∀)
 ("\\exists" ?∃)
 ("\\ex" ?∃)
 ("\\in" ?∈)
 ("\\notin" ?∉)
 ("\\mapsto" ?↦)
 ("\\dots" ?…)
 ("\\ldots" ?…)
 ("\\nu" ?ν)
 ("\\llbracket" ?⟦)
 ("\\rrbracket" ?⟧)
 ("\\langle" ?⟨)
 ("\\rangle" ?⟩)
 ("\\subseteq" ?⊆)
 ("\\cup" ?∪)
 ("\\times" ?×)
 ("\\scrR" ?ℛ)
 ("\\emptyset" ?∅)
 ("\\uparrow" ?↑)
 ("\\downarrow" ?↓)
 ("\\equiv" ?≡)
 ("\\triangleq" ?≜)
 ("\\Box" ?□)
)

;;;###autoload
(defun silica-proof-input-enable ()
  "Make `silica-proof' the input method in the current buffer."
  (set-input-method "silica-proof"))

(provide 'silica-proof-input)
;;; silica-proof-input.el ends here
