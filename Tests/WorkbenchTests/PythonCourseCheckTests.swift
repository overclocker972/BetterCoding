import Core
import Execution
import Foundation
import Testing

/// Chaque leçon du parcours : la solution réussit toutes les vérifications, le code de départ non.
@Suite("Parcours Python — solutions vérifiées", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct PythonCourseCheckTests {
    let checker = LessonChecker(interpreter: PythonLocator.defaultInterpreter()!, timeout: .seconds(8))

    @Test(arguments: LessonCourse.python.lessons.map(\.id))
    func solutionPassesAndStarterFails(id: String) async throws {
        let lesson = try #require(LessonCourse.lesson(id: id, generated: []))
        let expressions = lesson.checks.map(\.expression)

        let solved = await checker.check(source: lesson.solution, checks: expressions)
        #expect(solved.failure == nil, "\(id) : \(solved.failure ?? "")")
        #expect(solved.error == nil, "\(id) : \(solved.error?.message ?? "")")
        #expect(solved.allPassed, "\(id) : \(solved.outcomes)")

        for starter in [lesson.starterCode.fr, lesson.starterCode.en] {
            let started = await checker.check(source: starter, checks: expressions)
            #expect(!started.allPassed, "\(id) : le code de départ ne doit pas déjà réussir")
        }
    }
}
