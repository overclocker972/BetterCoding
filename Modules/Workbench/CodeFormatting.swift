import AppKit
import Core
import LanguageServer

/// « Formater le document » (⇧⌥F) et « Corriger les problèmes » : ruff réécrit le fichier Python.
///
/// Seule la partie qui change est remplacée (début et fin communs gardés) : ⌘Z annule
/// d'un coup, le curseur et le défilement restent à peu près en place.
extension CodeNSTextView {
    @objc func formatDocument(_ sender: Any?) {
        runRuff(.format)
    }

    @objc func fixLintProblems(_ sender: Any?) {
        runRuff(.fix)
    }

    var canRunRuff: Bool { isEditable && onRuffRequest != nil }

    private func runRuff(_ action: RuffTool.Action) {
        guard canRunRuff, let request = onRuffRequest else { NSSound.beep(); return }
        let original = string
        Task { @MainActor [weak self] in
            guard let result = await request(action, original) else { NSSound.beep(); return }
            // Texte modifié pendant que ruff travaillait : on n'écrase pas la frappe.
            guard let self, self.string == original, result != original else { return }
            self.replaceChangedPart(with: result,
                                    actionName: L(action == .format ? "editor.formatDocument" : "editor.fixProblems"))
        }
    }

    /// Remplace le texte par `text` en ne touchant qu'à la partie différente (une seule annulation).
    func replaceChangedPart(with text: String, actionName: String) {
        let old = string as NSString, new = text as NSString
        let shortest = min(old.length, new.length)
        var prefix = 0
        while prefix < shortest, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < shortest - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        // Ne pas couper une paire UTF-16 (émoji…).
        while prefix > 0, UTF16.isTrailSurrogate(old.character(at: prefix)) || UTF16.isTrailSurrogate(new.character(at: prefix)) {
            prefix -= 1
        }
        while suffix > 0, UTF16.isTrailSurrogate(old.character(at: old.length - suffix)) {
            suffix -= 1
        }
        let range = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix))
        guard range.length > 0 || !replacement.isEmpty else { return }

        collapseCarets()
        let caret = selectedRange().location
        let delta = (replacement as NSString).length - range.length
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        undoManager?.setActionName(actionName)

        let location: Int
        if caret <= range.location {
            location = caret
        } else if caret >= range.location + range.length {
            location = caret + delta
        } else {
            location = min(caret, range.location + (replacement as NSString).length)
        }
        setSelectedRange(NSRange(location: min(max(0, location), (string as NSString).length), length: 0))
        scrollRangeToVisible(selectedRange())
    }
}
