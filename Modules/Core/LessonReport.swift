public import Foundation

/// Bilan d'une leçon réussie : à garder, imprimer ou montrer (HTML autonome ou PDF).
public struct LessonReport: Sendable {
    /// Une ligne du bilan (« Essais : 3 »).
    public struct Fact: Equatable, Sendable {
        public var label: String
        public var value: String
    }

    public var courseTitle: String?
    public var lessonTitle: String
    public var task: String
    public var code: String
    public var facts: [Fact]
    public var french: Bool

    public init(course: LessonCourse?, lesson: Lesson, record: LessonRecord, code: String,
                french: Bool, date: Date = Date(), timeZone: TimeZone = .current) {
        courseTitle = course?.title.resolved(french: french)
        lessonTitle = lesson.title.resolved(french: french)
        task = lesson.task.resolved(french: french)
        self.code = code
        self.french = french

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: french ? "fr_FR" : "en_US")
        formatter.timeZone = timeZone
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        let finished = formatter.string(from: record.completedAt ?? date)

        let level: String = switch lesson.difficulty {
        case .beginner: french ? "Débutant" : "Beginner"
        case .intermediate: french ? "Intermédiaire" : "Intermediate"
        case .advanced: french ? "Avancé" : "Advanced"
        }
        var facts = [
            Fact(label: french ? "Réussie le" : "Completed on", value: finished),
            Fact(label: french ? "Niveau" : "Level", value: level),
            Fact(label: french ? "Vérifications lancées" : "Checks run", value: String(record.attempts)),
            Fact(label: french ? "Indices utilisés" : "Hints used", value: "\(record.hintsShown) / \(lesson.hints.count)"),
            Fact(label: french ? "Solution regardée" : "Solution viewed",
                 value: record.solutionShown ? (french ? "Oui" : "Yes") : (french ? "Non" : "No")),
        ]
        if !lesson.quiz.isEmpty {
            let score = record.bestQuizScore.map { "\($0) / \(lesson.quiz.count)" } ?? (french ? "Pas encore fait" : "Not taken yet")
            facts.append(Fact(label: french ? "Quiz (meilleur score)" : "Quiz (best score)", value: score))
        }
        self.facts = facts
    }

    /// Titre de la page : « Parcours — Leçon ».
    public var title: String {
        courseTitle.map { "\($0) — \(lessonTitle)" } ?? lessonTitle
    }

    public var badge: String { french ? "Réussie" : "Completed" }

    public var taskHeading: String { french ? "Consigne" : "Task" }
    public var codeHeading: String { french ? "Mon code" : "My code" }
    public var footer: String { french ? "Bilan créé avec BetterCoding" : "Report made with BetterCoding" }

    /// Nom de fichier proposé, sans extension (« bilan-03-fonctions »).
    public func suggestedFileName(lessonID: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_")
        let base = String(lessonID.lowercased().map { allowed.contains($0) ? $0 : "-" })
        return (french ? "bilan-" : "report-") + (base.isEmpty ? "lecon" : base)
    }

    /// Page HTML autonome, thème clair, code coloré.
    public func html(theme: CodeTheme = .light) -> String {
        let e = CodeExport.escapeHTML
        var rows = ""
        for fact in facts {
            rows += "<tr><th>\(e(fact.label))</th><td>\(e(fact.value))</td></tr>\n"
        }
        let course = courseTitle.map { "<p class=\"course\">\(e($0))</p>\n" } ?? ""
        return """
        <!DOCTYPE html>
        <html lang="\(french ? "fr" : "en")"><head><meta charset="utf-8"><title>\(e(title))</title>
        <meta name="generator" content="BetterCoding">
        <style>
        body{margin:32px auto;max-width:760px;padding:0 24px;background:#F4F4F6;color:#222;\
        font-family:-apple-system,'Helvetica Neue',sans-serif;line-height:1.5}
        .course{margin:0;color:#6B6B76;font-size:13px;text-transform:uppercase;letter-spacing:.06em}
        h1{font-size:24px;margin:4px 0 6px}
        .badge{display:inline-block;background:#1F9D55;color:#fff;border-radius:999px;padding:2px 10px;font-size:12px;font-weight:600}
        h2{font-size:15px;margin:26px 0 8px}
        table{border-collapse:collapse;margin-top:18px}
        th{text-align:left;font-weight:500;color:#6B6B76;padding:3px 18px 3px 0}
        td{padding:3px 0;font-weight:600}
        .task{white-space:pre-wrap;background:#fff;border-radius:10px;padding:12px 14px;border:1px solid #E2E2E8}
        footer{margin-top:28px;color:#9A9AA4;font-size:12px}
        </style>
        </head><body>
        \(course)<h1>\(e(lessonTitle))</h1>
        <span class="badge">✓ \(badge)</span>
        <table>
        \(rows)</table>
        <h2>\(e(taskHeading))</h2>
        <div class="task">\(e(task))</div>
        <h2>\(e(codeHeading))</h2>
        \(CodeExport.htmlBlock(code, language: .python, theme: theme, lineNumbers: true))
        <footer>\(e(footer))</footer>
        </body></html>
        """
    }
}
