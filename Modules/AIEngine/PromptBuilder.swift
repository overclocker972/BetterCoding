public import Foundation

/// Niveau de l'utilisateur (même valeurs que `ExperienceLevel` des réglages).
public enum AILevel: String, Sendable, CaseIterable {
    case beginner, intermediate, advanced
}

/// Ce que l'utilisateur demande à l'IA.
public enum AITask: String, Sendable, CaseIterable {
    /// Discussion libre dans le panneau.
    case chat
    /// Écrire ou modifier le code selon une consigne (affiché en diff).
    case writeCode
    /// Corriger une erreur d'exécution.
    case fixError
    /// Expliquer du code.
    case explain
    /// Améliorer du code (lisibilité, robustesse).
    case improve
    /// Ajouter des commentaires.
    case comment
    /// Écrire des tests.
    case writeTests
    /// Petite leçon sur une notion, adaptée au niveau.
    case lesson

    /// Usage auquel appartient la tâche (chaque usage peut avoir son propre modèle).
    public var use: AIUse {
        switch self {
        case .fixError: .debugging
        case .lesson: .lessons
        case .chat, .writeCode, .explain, .improve, .comment, .writeTests: .chat
        }
    }

    /// La réponse attendue est-elle du code à appliquer dans le fichier ?
    public var editsCode: Bool {
        switch self {
        case .writeCode, .fixError, .improve, .comment: true
        case .chat, .explain, .writeTests, .lesson: false
        }
    }
}

/// Grands usages de l'IA : chacun peut utiliser un modèle différent.
public enum AIUse: String, Sendable, CaseIterable {
    /// Discussion et modifications de code (le moteur principal).
    case chat
    /// Autocomplétion pendant la frappe.
    case completion
    /// Correction d'erreurs.
    case debugging
    /// Leçons.
    case lessons
}

/// Le code que voit l'IA.
public struct AICodeContext: Sendable, Equatable {
    public var fileName: String
    /// Nom du langage pour les blocs de code (`python`, `html`, `javascript`…).
    public var language: String
    public var text: String
    /// Ligne du curseur (à partir de 1).
    public var cursorLine: Int?
    /// Lignes sélectionnées (à partir de 1) : l'IA travaille sur elles seules.
    public var focusLines: ClosedRange<Int>?
    /// Sortie d'erreur de la dernière exécution.
    public var errorOutput: String?

    public init(
        fileName: String,
        language: String,
        text: String,
        cursorLine: Int? = nil,
        focusLines: ClosedRange<Int>? = nil,
        errorOutput: String? = nil
    ) {
        self.fileName = fileName
        self.language = language
        self.text = text
        self.cursorLine = cursorLine
        self.focusLines = focusLines
        self.errorOutput = errorOutput
    }
}

/// Un échange précédent de la conversation.
public struct AITurn: Sendable, Equatable {
    public enum Speaker: Sendable { case user, assistant }
    public var speaker: Speaker
    public var text: String

    public init(_ speaker: Speaker, _ text: String) {
        self.speaker = speaker
        self.text = text
    }
}

/// Demande prête à envoyer, avec ce qu'il faut pour appliquer la réponse.
public struct AIPromptPlan: Sendable, Equatable {
    public var request: AIRequest
    /// Lignes du fichier montrées à l'IA (à partir de 1) ; une réponse en code les remplace.
    public var codeLines: ClosedRange<Int>?
    /// Le fichier entier a-t-il été envoyé ?
    public var sentWholeFile: Bool
}

/// Assemble les consignes et le contexte en respectant la fenêtre du modèle.
///
/// Le modèle d'Apple Intelligence n'a que ~4096 jetons pour tout : consignes,
/// question, code, historique **et** réponse. On réserve d'abord la réponse, puis on
/// remplit avec le code utile (autour du curseur si le fichier est trop long) et enfin
/// avec les derniers échanges.
public struct PromptBuilder: Sendable {
    public var contextSize: Int
    public var responseReserve: Int
    public var level: AILevel
    /// `fr` ou `en` : langue des réponses.
    public var languageCode: String
    /// Consigne ajoutée par l'utilisateur (vide = aucune).
    public var customInstructions: String

    public init(
        contextSize: Int = 4096,
        responseReserve: Int = 1200,
        level: AILevel = .beginner,
        languageCode: String = "fr",
        customInstructions: String = ""
    ) {
        self.contextSize = contextSize
        self.responseReserve = responseReserve
        self.level = level
        self.languageCode = languageCode
        self.customInstructions = customInstructions
    }

    private var french: Bool { languageCode != "en" }

    // MARK: - Consignes

    public func instructions(for task: AITask, wholeFile: Bool = true) -> String {
        var parts: [String] = []
        parts.append(french
            ? "Tu es l'assistant de programmation de BetterCoding, un éditeur de code. Tu tournes en local sur le Mac de l'utilisateur."
            : "You are the coding assistant of BetterCoding, a code editor. You run locally on the user's Mac.")
        parts.append(french ? "Réponds toujours en français." : "Always answer in English.")
        parts.append(levelInstruction)
        parts.append(taskInstruction(task, wholeFile: wholeFile))
        let custom = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            parts.append((french ? "Consigne de l'utilisateur : " : "User's instruction: ") + custom)
        }
        return parts.joined(separator: "\n")
    }

    private var levelInstruction: String {
        switch (level, french) {
        case (.beginner, true):
            "L'utilisateur débute : phrases courtes, mots simples, explique chaque terme technique, donne un exemple concret."
        case (.beginner, false):
            "The user is a beginner: short sentences, simple words, explain every technical term, give a concrete example."
        case (.intermediate, true):
            "L'utilisateur a des bases : sois clair et précis, explique seulement les notions moins courantes."
        case (.intermediate, false):
            "The user knows the basics: be clear and precise, explain only less common ideas."
        case (.advanced, true):
            "L'utilisateur est expérimenté : sois bref et technique, sans explications de base."
        case (.advanced, false):
            "The user is experienced: be brief and technical, skip the basics."
        }
    }

    private func taskInstruction(_ task: AITask, wholeFile: Bool) -> String {
        let target = french
            ? (wholeFile ? "le fichier complet modifié" : "uniquement les lignes fournies, modifiées")
            : (wholeFile ? "the complete modified file" : "only the provided lines, modified")
        let codeFormat = french
            ? "Réponds avec un seul bloc de code ``` contenant \(target), sans numéros de ligne, puis une ou deux phrases qui résument le changement."
            : "Answer with a single ``` code block containing \(target), without line numbers, then one or two sentences summarising the change."
        switch (task, french) {
        case (.chat, true):
            return "Réponds aux questions sur le code et la programmation. Mets le code dans des blocs ```. Tu peux lire les fichiers du projet avec les outils fournis."
        case (.chat, false):
            return "Answer questions about code and programming. Put code in ``` blocks. You can read project files with the provided tools."
        case (.writeCode, true):
            return "Modifie le code selon la consigne. Garde le style existant. " + codeFormat
        case (.writeCode, false):
            return "Change the code as asked. Keep the existing style. " + codeFormat
        case (.fixError, true):
            return "Le code a produit l'erreur indiquée. Trouve la cause et corrige-la en changeant le moins possible. " + codeFormat
        case (.fixError, false):
            return "The code raised the error shown. Find the cause and fix it with the smallest change. " + codeFormat
        case (.explain, true):
            return "Explique ce que fait le code, étape par étape. Ne réécris pas le code."
        case (.explain, false):
            return "Explain what the code does, step by step. Do not rewrite the code."
        case (.improve, true):
            return "Améliore le code : noms clairs, pas de répétition, erreurs gérées, sans changer ce qu'il fait. " + codeFormat
        case (.improve, false):
            return "Improve the code: clear names, no repetition, handled errors, without changing what it does. " + codeFormat
        case (.comment, true):
            return "Ajoute des commentaires utiles au code, sans changer le code lui-même. " + codeFormat
        case (.comment, false):
            return "Add helpful comments to the code without changing the code itself. " + codeFormat
        case (.writeTests, true):
            return "Écris des tests pour ce code dans un bloc ```, avec le framework de test habituel du langage (unittest ou pytest en Python)."
        case (.writeTests, false):
            return "Write tests for this code in a ``` block, using the language's usual test framework (unittest or pytest in Python)."
        case (.lesson, true):
            return "Donne une courte leçon sur la notion demandée : idée principale, petit exemple de code, piège courant, puis un mini exercice. " + lessonDepth
        case (.lesson, false):
            return "Give a short lesson on the requested topic: main idea, small code example, common pitfall, then a mini exercise. " + lessonDepth
        }
    }

    /// Profondeur d'une leçon selon le niveau de l'utilisateur.
    private var lessonDepth: String {
        switch (level, french) {
        case (.beginner, true):
            "Pars de zéro avec une comparaison de la vie courante, un exemple de 3 à 5 lignes et un exercice très facile."
        case (.beginner, false):
            "Start from scratch with an everyday comparison, a 3 to 5 line example and a very easy exercise."
        case (.intermediate, true):
            "Rappelle l'essentiel en une phrase, puis montre un usage réaliste et un exercice de difficulté moyenne."
        case (.intermediate, false):
            "Recap the basics in one sentence, then show a realistic use and a medium exercise."
        case (.advanced, true):
            "Va droit aux subtilités : cas limites, performances, bonnes pratiques, et un exercice exigeant."
        case (.advanced, false):
            "Go straight to the subtleties: edge cases, performance, best practices, and a challenging exercise."
        }
    }

    // MARK: - Assemblage

    /// Construit la demande complète pour `task`.
    public func plan(
        task: AITask,
        question: String,
        code: AICodeContext? = nil,
        history: [AITurn] = [],
        projectRoot: URL? = nil
    ) -> AIPromptPlan {
        let overhead = 48
        let questionText = Self.truncate(question, maxTokens: 600)
        var available = contextSize - responseReserve - overhead - TokenEstimator.estimate(questionText)
        // Consignes provisoires (fichier entier) pour estimer leur poids.
        available -= TokenEstimator.estimate(instructions(for: task, wholeFile: true)) + 8

        var sections: [String] = []
        var codeLines: ClosedRange<Int>?
        var wholeFile = true

        if let code, !code.text.isEmpty {
            var codeBudget = history.isEmpty ? available : available * 7 / 10
            if let error = code.errorOutput, !error.isEmpty {
                let errorText = Self.tail(error, maxTokens: min(400, max(80, codeBudget / 4)))
                codeBudget -= TokenEstimator.estimate(errorText) + 16
                sections.append((french ? "Erreur :\n" : "Error:\n") + "```\n\(errorText)\n```")
            }
            let excerpt = Self.excerpt(of: code, maxTokens: max(64, codeBudget), numbered: !task.editsCode)
            codeLines = excerpt.lines
            wholeFile = excerpt.isWholeFile
            let header: String
            if excerpt.isWholeFile {
                header = french ? "Fichier \(code.fileName) :" : "File \(code.fileName):"
            } else {
                header = french
                    ? "Fichier \(code.fileName), lignes \(excerpt.lines.lowerBound) à \(excerpt.lines.upperBound) :"
                    : "File \(code.fileName), lines \(excerpt.lines.lowerBound) to \(excerpt.lines.upperBound):"
            }
            let block = "\(header)\n```\(code.language)\n\(excerpt.text)\n```"
            sections.insert(block, at: 0)
            available -= sections.reduce(0) { $0 + TokenEstimator.estimate($1) }
        }

        if !history.isEmpty, available > 80 {
            let transcript = Self.transcript(history, maxTokens: available - 16, french: french)
            if !transcript.isEmpty {
                sections.insert((french ? "Conversation précédente :\n" : "Previous conversation:\n") + transcript, at: 0)
            }
        }

        let label = french ? "Demande :" : "Request:"
        sections.append("\(label) \(questionText)")

        let request = AIRequest(
            instructions: instructions(for: task, wholeFile: wholeFile),
            prompt: sections.joined(separator: "\n\n"),
            projectRoot: projectRoot,
            temperature: task.editsCode ? 0.2 : 0.5,
            maximumResponseTokens: responseReserve
        )
        return AIPromptPlan(request: request, codeLines: codeLines, sentWholeFile: wholeFile)
    }

    // MARK: - Outils purs

    /// Extrait du code qui tient dans `maxTokens` : la sélection, sinon le fichier
    /// entier, sinon une fenêtre centrée sur le curseur.
    static func excerpt(of code: AICodeContext, maxTokens: Int, numbered: Bool) -> (text: String, lines: ClosedRange<Int>, isWholeFile: Bool) {
        let lines = code.text.components(separatedBy: "\n")
        let count = max(1, lines.count)

        func render(_ range: ClosedRange<Int>) -> String {
            let width = String(range.upperBound).count
            return range.map { number in
                let line = lines[number - 1]
                guard numbered else { return line }
                let label = String(number)
                return String(repeating: " ", count: width - label.count) + label + "| " + line
            }.joined(separator: "\n")
        }

        if let focus = code.focusLines {
            let lower = min(max(1, focus.lowerBound), count)
            let upper = min(max(lower, focus.upperBound), count)
            var range = lower...upper
            // Sélection trop longue : on la coupe par la fin.
            while range.count > 1, TokenEstimator.estimate(render(range)) > maxTokens {
                range = range.lowerBound...(range.upperBound - max(1, range.count / 8))
            }
            return (render(range), range, range == 1...count)
        }

        let all = 1...count
        if TokenEstimator.estimate(render(all)) <= maxTokens {
            return (render(all), all, true)
        }

        // Fenêtre autour du curseur, élargie alternativement vers le haut et le bas.
        let cursor = min(max(1, code.cursorLine ?? 1), count)
        var lower = cursor
        var upper = cursor
        var used = TokenEstimator.estimate(render(cursor...cursor))
        var growUp = true
        while used < maxTokens, lower > 1 || upper < count {
            let next: Int
            if (growUp && lower > 1) || upper == count {
                next = lower - 1
            } else {
                next = upper + 1
            }
            let cost = TokenEstimator.estimate(render(next...next)) + 1
            if used + cost > maxTokens { break }
            used += cost
            if next < lower { lower = next } else { upper = next }
            growUp.toggle()
        }
        let range = lower...upper
        return (render(range), range, range == all)
    }

    /// Derniers échanges qui tiennent dans `maxTokens`, du plus ancien au plus récent.
    static func transcript(_ history: [AITurn], maxTokens: Int, french: Bool) -> String {
        var kept: [String] = []
        var used = 0
        for turn in history.reversed() {
            let who = switch (turn.speaker, french) {
            case (.user, true): "Utilisateur"
            case (.user, false): "User"
            case (.assistant, _): "Assistant"
            }
            let text = "\(who) : " + truncate(turn.text, maxTokens: 300)
            let cost = TokenEstimator.estimate(text)
            if used + cost > maxTokens { break }
            used += cost
            kept.append(text)
        }
        return kept.reversed().joined(separator: "\n")
    }

    /// Coupe `text` pour qu'il tienne dans `maxTokens` (garde le début).
    static func truncate(_ text: String, maxTokens: Int) -> String {
        guard TokenEstimator.estimate(text) > maxTokens else { return text }
        var cut = String(text.prefix(maxTokens * 3))
        while cut.count > 1, TokenEstimator.estimate(cut) > maxTokens {
            cut = String(cut.prefix(cut.count * 9 / 10))
        }
        return cut + " […]"
    }

    /// Garde la fin de `text` (la fin d'une erreur Python est la plus utile).
    static func tail(_ text: String, maxTokens: Int) -> String {
        guard TokenEstimator.estimate(text) > maxTokens else { return text }
        var cut = String(text.suffix(maxTokens * 3))
        while cut.count > 1, TokenEstimator.estimate(cut) > maxTokens {
            cut = String(cut.suffix(cut.count * 9 / 10))
        }
        return "[…] " + cut
    }
}
