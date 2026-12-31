import XCTest
@testable import PiStatusBarKit

// Literal checks on the merged icon table: the display names the dashboard
// produces must each keep their symbol and asset, and one without an icon gets the code symbol.
final class LanguageMarksTests: XCTestCase {
    func testSymbolsForDisplayNames() {
        XCTAssertEqual(LanguageMarks.symbol(for: "Swift"), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(LanguageMarks.symbol(for: "SQL"), "cylinder")
        XCTAssertEqual(LanguageMarks.symbol(for: "JSON"), "curlybraces")
        XCTAssertEqual(LanguageMarks.symbol(for: "YAML"), "list.bullet.rectangle")
    }

    func testALanguageWithoutAnIconGetsTheCodeSymbol() {
        XCTAssertEqual(LanguageMarks.symbol(for: "Kotlin"), "chevron.left.forwardslash.chevron.right")
    }

    func testMarkAssets() {
        XCTAssertEqual(LanguageMarks.mark(for: "Swift")?.asset, "languages/swift")
        // No bundled SVG for these two: no mark, the symbol carries the row.
        XCTAssertNil(LanguageMarks.mark(for: "SQL"))
        XCTAssertNil(LanguageMarks.mark(for: "Kotlin"))
    }

    func testPiHasItsOwnLogo() {
        XCTAssertEqual(LanguageMarks.pi?.asset, "models/pi")
        XCTAssertEqual(LanguageMarks.pi?.image.size, NSSize(width: 24, height: 24), "a smaller one is not enlarged in the row")
    }

    // Pi's and OpenCode's bars are a little off their logos on purpose.
    func testABarHasTheColourOfItsLogo() {
        for agent in [Agent.claude, .codex, .antigravity] {
            XCTAssertEqual(LanguageMarks.mark(of: agent)?.color, Palette.fill(agent), agent.label)
        }
    }

    func testAModelGetsTheMarkOfItsFamilyWhoeverServesIt() {
        let expected = [
            "claude-opus-5-5": "claude", "cline-free/mimo-v2.6-flash": "xiaomi", "deepseek-v4.1-flash-free": "deepseek",
            "GLM-5.3": "zdotai", "minimaxai/minimax-m3.1-flash": "minimax", "muse-spark-1.3-contributor-free": "meta",
            "nvidia/llama-3.3-nemotron-super:free": "nvidia", "kimi-k3": "kimi", "google/gemini-3-pro": "googlegemini",
            "ollama/qwen4:8b": "qwen", "mistral-large": "mistralai", "llama3:8b": "meta",
            "gpt-6-luna": "codex", "big-pickle": "opencode",
        ]
        for (model, asset) in expected {
            XCTAssertEqual(LanguageMarks.mark(forModel: model)?.asset, "models/" + asset, model)
        }
        for model in ["grok-4.7", "ollama/phi4", "cline-free/step-5-preview", "unknown", "", "/"] {
            XCTAssertNil(LanguageMarks.mark(forModel: model), model)
        }
    }
}
