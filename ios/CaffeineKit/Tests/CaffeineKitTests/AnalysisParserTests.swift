import XCTest
@testable import CaffeineKit

final class AnalysisParserTests: XCTestCase {
    private let md = """
    Pulled a bit fast but tasty.

    ## The numbers
    - **Pressure:** peaked at 9.1 bar.
    - **Flow**: steady at 2 ml/s
      and a little more.

    ## Preparation
    1. Grind one step finer.
    2. Tamp level.

    ## Recipe
    - Raise the pressure. `SET variable pressure_hold = 8.5`
    - Drop the weight cut-off — REMOVE exit_trigger weight FROM stage "Pour"
    - Longer decline: SET exit_trigger time = 35 ON stage 'Decline'
    - Just a thought with no directive.
    """

    func testSections() {
        let p = ParsedAnalysis(markdown: md)
        XCTAssertTrue(p.ok)
        XCTAssertEqual(p.tldr, "Pulled a bit fast but tasty.")
        XCTAssertEqual(p.observations.map(\.label), ["Pressure", "Flow"])
        XCTAssertEqual(p.observations[1].body, "steady at 2 ml/s and a little more.")
        XCTAssertEqual(p.preparation, ["Grind one step finer.", "Tamp level."])
        XCTAssertTrue(p.suggestions.isEmpty)
    }

    func testRecipeDirectives() {
        let r = ParsedAnalysis(markdown: md).recipe
        XCTAssertEqual(r.count, 4)
        XCTAssertEqual(r[0].change, .setVariable(key: "pressure_hold", value: 8.5))
        XCTAssertEqual(r[0].body, "Raise the pressure.")
        XCTAssertEqual(r[1].change, .removeExitTrigger(stage: "Pour", type: "weight"))
        XCTAssertEqual(r[1].body, "Drop the weight cut-off")
        XCTAssertEqual(r[2].change, .setExitTrigger(stage: "Decline", type: "time", value: 35))
        XCTAssertNil(r[3].change)
    }

    func testVariableKeyMayHaveSpaces() {
        let item = ParsedAnalysis.recipeChange("SET variable time_Decline Duration = 12")
        XCTAssertEqual(item.change, .setVariable(key: "time_Decline Duration", value: 12))
    }

    func testLegacySuggestionsOnlyWhenNothingElse() {
        let legacy = ParsedAnalysis(markdown: "## Suggestions\n- Grind finer")
        XCTAssertEqual(legacy.suggestions, ["Grind finer"])
        XCTAssertTrue(legacy.ok)
        let both = ParsedAnalysis(markdown: "## Preparation\n- Tamp\n## Suggestions\n- Grind finer")
        XCTAssertTrue(both.suggestions.isEmpty)
    }

    func testPlainTextIsNotOk() {
        let p = ParsedAnalysis(markdown: "Just a paragraph, no sections.")
        XCTAssertFalse(p.ok)
        XCTAssertEqual(p.tldr, "Just a paragraph, no sections.")
    }

    func testPhaseAndLabel() {
        XCTAssertEqual(MachinePhase(state: nil), .idle)
        XCTAssertEqual(MachinePhase(state: "Idle"), .idle)
        XCTAssertEqual(MachinePhase(state: "retracting"), .post)
        XCTAssertEqual(MachinePhase(state: "Pressure Hold"), .extracting)
        XCTAssertEqual(MachinePhase.label(for: "retracting"), "Purging")
        XCTAssertEqual(MachinePhase.label(for: "Pressure Hold"), "Pressure Hold")
        XCTAssertEqual(MachinePhase.label(for: nil), "–")
    }
}
