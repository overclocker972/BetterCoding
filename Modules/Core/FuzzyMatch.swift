/// Recherche approximative pour la palette de commandes et l'ouverture rapide :
/// les lettres de la requête doivent apparaître dans l'ordre, pas forcément côte à côte.
public enum FuzzyMatch {
    public struct Result: Equatable, Sendable {
        /// Plus c'est grand, mieux c'est.
        public let score: Int
        /// Positions (en caractères) des lettres trouvées, pour les mettre en gras.
        public let indices: [Int]
    }

    /// `nil` si la requête ne correspond pas. Une requête vide correspond à tout (score 0).
    /// Bonus : lettres consécutives, début de mot, début du texte, casse identique.
    public static func match(_ query: String, in candidate: String) -> Result? {
        let needle = Array(query.filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return Result(score: 0, indices: []) }
        let hay = Array(candidate)
        guard needle.count <= hay.count else { return nil }

        var indices: [Int] = []
        indices.reserveCapacity(needle.count)
        var score = 0
        var position = 0
        var previous = -2
        for letter in needle {
            var found: Int?
            while position < hay.count {
                defer { position += 1 }
                if same(hay[position], letter) { found = position; break }
            }
            guard let index = found else { return nil }
            score += 1
            if index == previous + 1 { score += 5 }
            if index == 0 { score += 8 } else if isBoundary(hay, index) { score += 6 }
            if hay[index] == letter { score += 1 }
            indices.append(index)
            previous = index
        }
        // Les textes courts et les correspondances serrées passent devant.
        let span = (indices.last ?? 0) - (indices.first ?? 0) + 1
        score -= (span - needle.count) / 2
        score -= hay.count / 16
        return Result(score: score, indices: indices)
    }

    private static func same(_ a: Character, _ b: Character) -> Bool {
        a == b || a.lowercased() == b.lowercased()
    }

    /// Début de mot : après un séparateur, ou majuscule après une minuscule (camelCase).
    private static func isBoundary(_ hay: [Character], _ index: Int) -> Bool {
        let before = hay[index - 1]
        if " /_-.:>".contains(before) { return true }
        return hay[index].isUppercase && before.isLowercase
    }
}
