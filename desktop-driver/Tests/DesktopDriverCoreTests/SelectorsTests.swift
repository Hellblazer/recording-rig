// SPDX-License-Identifier: MIT
import XCTest
@testable import DesktopDriverCore

final class SelectorsTests: XCTestCase {
    private func repoSelectors() throws -> Selectors {
        return try Selectors.load(path: repoSelectorsURL().path)
    }

    private func repoSelectorsURL() -> URL {
        let here = URL(fileURLWithPath: #filePath)
        let repoRoot = here
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return repoRoot.appendingPathComponent("bin/desktop-ax-selectors.json")
    }

    func testDecodesNavSequenceWithDescriptionAndTitleSelectors() throws {
        let json = """
        { "surfaces": {
            "chat": {
              "nav": [
                { "role": "AXRadioButton", "description": "Chat and Cowork" },
                { "role": "AXRadioButton", "title": "Chat" }
              ],
              "composer": { "role": "AXTextArea", "description": "Write your prompt to Claude" }
            }
        } }
        """
        let chat = try Selectors.decode(Data(json.utf8)).surface("chat")
        XCTAssertEqual(chat.nav, [
            Selector(role: "AXRadioButton", axDescription: "Chat and Cowork"),
            Selector(role: "AXRadioButton", title: "Chat"),
        ])
        XCTAssertEqual(chat.composer.axDescription, "Write your prompt to Claude")
    }

    func testLegacyNavButtonDecodesAsOneElementNav() throws {
        // Pre-rr-ay1 selectors files carry a single `navButton`; they must keep
        // decoding so an older selectors file never silently loses its nav.
        let json = """
        { "surfaces": {
            "chat": {
              "navButton": { "role": "AXButton", "description": "Chat" },
              "composer": { "role": "AXTextArea", "description": "Write your prompt to Claude" }
            }
        } }
        """
        let chat = try Selectors.decode(Data(json.utf8)).surface("chat")
        XCTAssertEqual(chat.nav, [Selector(role: "AXButton", axDescription: "Chat")])
    }

    func testSelectorWithNeitherDescriptionNorTitleFailsLoud() {
        let json = """
        { "surfaces": { "chat": {
            "nav": [ { "role": "AXRadioButton" } ],
            "composer": { "role": "AXTextArea", "description": "x" }
        } } }
        """
        XCTAssertThrowsError(try Selectors.decode(Data(json.utf8))) {
            guard case DriverError.badSelectors(let msg) = $0 else {
                return XCTFail("expected badSelectors, got \($0)")
            }
            XCTAssertTrue(msg.contains("description or a title"), msg)
        }
    }

    func testEmptyNavFailsLoud() {
        let json = """
        { "surfaces": { "chat": {
            "nav": [],
            "composer": { "role": "AXTextArea", "description": "x" }
        } } }
        """
        XCTAssertThrowsError(try Selectors.decode(Data(json.utf8))) {
            guard case DriverError.badSelectors = $0 else {
                return XCTFail("expected badSelectors, got \($0)")
            }
        }
    }

    func testMatchesRequiresEveryGivenAttribute() {
        let byDesc = Selector(role: "AXRadioButton", axDescription: "Code")
        XCTAssertTrue(byDesc.matches(role: "AXRadioButton", description: "Code", title: nil))
        XCTAssertFalse(byDesc.matches(role: "AXButton", description: "Code", title: nil))
        XCTAssertFalse(byDesc.matches(role: "AXRadioButton", description: nil, title: "Code"))

        let byTitle = Selector(role: "AXRadioButton", title: "Chat")
        XCTAssertTrue(byTitle.matches(role: "AXRadioButton", description: nil, title: "Chat"))
        XCTAssertFalse(byTitle.matches(role: "AXRadioButton", description: "Chat", title: nil))

        let both = Selector(role: "AXRadioButton", axDescription: "Surface", title: "Chat")
        XCTAssertTrue(both.matches(role: "AXRadioButton", description: "Surface", title: "Chat"))
        XCTAssertFalse(both.matches(role: "AXRadioButton", description: "Surface", title: "Cowork"))
    }

    func testUnknownSurfaceFailsLoud() throws {
        let s = try Selectors.decode(Data("{ \"surfaces\": {} }".utf8))
        XCTAssertThrowsError(try s.surface("code")) {
            XCTAssertEqual($0 as? DriverError, .badSelectors("no selectors for surface 'code'"))
        }
    }

    func testMalformedJSONFailsLoud() {
        XCTAssertThrowsError(try Selectors.decode(Data("not json{".utf8))) {
            guard case DriverError.badSelectors = $0 else {
                return XCTFail("expected badSelectors, got \($0)")
            }
        }
    }

    func testRepoSelectorsFileMatchesLiveClaudeApp18198411() throws {
        // The committed bin/desktop-ax-selectors.json must carry the locators
        // observed live on Claude.app 18.19841.1 (read-only ax-dump, 2026-12-03,
        // GH #57): the top-left AXRadioGroup "Mode" holds two AXRadioButtons,
        // desc/title "Claude" and "Code". The old "Chat and Cowork" mode radio and
        // the composer's "Surface" Chat/Cowork group are gone (Chat and Cowork are
        // one "Unified Claude" surface), so the file has two surfaces, each ONE
        // press. Composers: "Write your prompt to Claude" (Claude tab), "Prompt" (Code).
        let s = try repoSelectors()

        let claude = try s.surface("claude")
        XCTAssertEqual(claude.nav, [Selector(role: "AXRadioButton", axDescription: "Claude")])
        XCTAssertEqual(claude.composer, Selector(role: "AXTextArea", axDescription: "Write your prompt to Claude"))

        let code = try s.surface("code")
        XCTAssertEqual(code.nav, [Selector(role: "AXRadioButton", axDescription: "Code")])
        XCTAssertEqual(code.composer, Selector(role: "AXTextArea", axDescription: "Prompt"))
    }

    func testRepoSelectorsFileKeepsChatAndCoworkAsAliasesOfClaude() throws {
        // chat and cowork are the same Claude tab now: existing specs that name
        // either must still load, and must NOT point at a control that is gone.
        let s = try repoSelectors()
        let claude = try s.surface("claude")
        XCTAssertEqual(try s.surface("chat"), claude)
        XCTAssertEqual(try s.surface("cowork"), claude)

        let raw = try String(contentsOf: repoSelectorsURL(), encoding: .utf8)
        XCTAssertFalse(raw.contains("Chat and Cowork"), "the removed mode radio must not be in the shipped file")
        XCTAssertFalse(raw.contains("\"Cowork\""), "the removed Surface radio must not be in the shipped file")
    }

    func testSurfaceLookupFallsBackToCanonicalButExplicitEntryWins() throws {
        let json = """
        { "surfaces": {
            "claude": { "nav": [ { "role": "AXRadioButton", "description": "Claude" } ],
                        "composer": { "role": "AXTextArea", "description": "A" } },
            "cowork": { "nav": [ { "role": "AXRadioButton", "description": "Custom" } ],
                        "composer": { "role": "AXTextArea", "description": "B" } }
        } }
        """
        let s = try Selectors.decode(Data(json.utf8))
        XCTAssertEqual(try s.surface("chat"), try s.surface("claude"), "chat falls back to claude")
        XCTAssertEqual(try s.surface("cowork").composer.axDescription, "B", "an explicit entry is not shadowed")
        XCTAssertThrowsError(try s.surface("bogus")) {
            guard case DriverError.badSelectors = $0 else { return XCTFail("expected badSelectors, got \($0)") }
        }
    }

    func testCanonicalSurfaceCollapsesChatAndCoworkOntoClaude() {
        XCTAssertEqual(SurfaceName.canonical("claude"), "claude")
        XCTAssertEqual(SurfaceName.canonical("chat"), "claude")
        XCTAssertEqual(SurfaceName.canonical("cowork"), "claude")
        XCTAssertEqual(SurfaceName.canonical("code"), "code")
        XCTAssertEqual(SurfaceName.canonical("bogus"), "bogus")
    }

    func testNavigationIsSkippedOnlyWhenTheResolvedNavSequenceIsUnchanged() throws {
        // The shipped file: chat and cowork both resolve to the claude entry, so a
        // Chat -> CoWork hop is the same tab and its nav is skipped; Code differs.
        let s = try repoSelectors()
        XCTAssertTrue(try s.needsNavigation(from: nil, to: "code"), "first step always navigates")
        XCTAssertTrue(try s.needsNavigation(from: "code", to: "chat"))
        XCTAssertFalse(try s.needsNavigation(from: "chat", to: "cowork"))
        XCTAssertFalse(try s.needsNavigation(from: "claude", to: "chat"))
        XCTAssertTrue(try s.needsNavigation(from: "cowork", to: "code"))
        XCTAssertTrue(try s.needsNavigation(from: "code", to: "claude"))
        // Same name twice behaves as before the alias change: it navigates.
        XCTAssertTrue(try s.needsNavigation(from: "chat", to: "chat"))
        XCTAssertTrue(try s.needsNavigation(from: "code", to: "code"))
        XCTAssertTrue(try s.needsNavigation(from: "claude", to: "claude"))
    }

    func testAnOldCustomFileThatGivesCoworkItsOwnNavStillNavigates() throws {
        // A pre-Unified file (1.46388): chat and cowork press different radios, so
        // the hop must navigate even though both names alias "claude".
        let json = """
        { "surfaces": {
            "chat": { "nav": [ { "role": "AXRadioButton", "description": "Chat and Cowork" },
                               { "role": "AXRadioButton", "title": "Chat" } ],
                      "composer": { "role": "AXTextArea", "description": "Write your prompt to Claude" } },
            "cowork": { "nav": [ { "role": "AXRadioButton", "description": "Chat and Cowork" },
                                 { "role": "AXRadioButton", "title": "Cowork" } ],
                        "composer": { "role": "AXTextArea", "description": "Write your prompt to Claude" } }
        } }
        """
        let s = try Selectors.decode(Data(json.utf8))
        XCTAssertTrue(try s.needsNavigation(from: "chat", to: "cowork"))
        XCTAssertTrue(try s.needsNavigation(from: "cowork", to: "chat"))
    }

    func testNeedsNavigationFailsLoudOnAnUnknownSurface() throws {
        let s = try repoSelectors()
        XCTAssertThrowsError(try s.needsNavigation(from: "code", to: "bogus"))
        XCTAssertThrowsError(try s.needsNavigation(from: "bogus", to: "code"))
    }
}
