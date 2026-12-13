import Testing
@testable import Core

@Suite("Différences ligne à ligne")
struct HistoryDiffTests {
    @Test func identicalTextsHaveNoChanges() {
        let result = HistoryDiff.compute(old: "a\nb\nc", new: "a\nb\nc")
        #expect(result.isEmpty)
        #expect(result.rows.count == 1)
        #expect(result.rows.first?.kind == .skipped(3))
    }

    @Test func countsAddedAndRemovedLines() {
        let result = HistoryDiff.compute(old: "a\nb\nc", new: "a\nB\nc\nd")
        #expect(result.added == 2)
        #expect(result.removed == 1)
        let kinds = result.rows.map(\.kind)
        #expect(kinds == [.same, .removed, .added, .same, .added])
        #expect(result.rows[2].newLine == 2)
        #expect(result.rows[1].oldLine == 2)
    }

    @Test func hidesFarUnchangedLines() {
        let old = (1...20).map { "l\($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "l10\n", with: "dix\n")
        let result = HistoryDiff.compute(old: old, new: new, context: 2)
        #expect(result.rows.first?.kind == .skipped(7))
        #expect(result.rows.last?.kind == .skipped(8))
        #expect(result.rows.count == 1 + 2 + 2 + 2 + 1)
    }
}
