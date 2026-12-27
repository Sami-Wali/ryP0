import XCTest
import SwiftUI
@testable import ryP0

// MARK: - Patch Notes Markdown Tests

final class PatchNotesMarkdownTests: XCTestCase {
    func testHeadingsParagraphsAndInlineStyles() throws {
        let blocks = AppMarkdownBlock.parse("# Changes\n\n**Fixed** a bug and *improved* [downloads](https://example.com/releases).")
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks[0].headingLevel, 1)
        XCTAssertEqual(String(blocks[0].text.characters), "Changes")
        XCTAssertEqual(String(blocks[1].text.characters), "Fixed a bug and improved downloads.")
        XCTAssertTrue(blocks[1].text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertTrue(blocks[1].text.runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
        XCTAssertEqual(blocks[1].text.runs.compactMap(\.link), [URL(string: "https://example.com/releases")!])
    }

    func testNestedAndNumberedListsKeepTheirMarkers() {
        let blocks = AppMarkdownBlock.parse("- First\n  - Nested\n- Second\n\n3. Third\n4. Fourth")
        XCTAssertEqual(blocks.map(\.listMarker), ["•", "•", "•", "3.", "4."])
        XCTAssertEqual(blocks.map(\.listDepth), [1, 2, 1, 1, 1])
        XCTAssertEqual(blocks.map { String($0.text.characters) }, ["First", "Nested", "Second", "Third", "Fourth"])
    }

    func testListContinuationDoesNotRepeatTheMarker() {
        let blocks = AppMarkdownBlock.parse("- First paragraph\n\n  More about the same change\n\n- Next change")
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks.map(\.listMarker), ["•", nil, "•"])
        XCTAssertEqual(blocks.map(\.listDepth), [1, 1, 1])
    }

    func testCodeAndQuotesPreserveTheirContent() throws {
        let blocks = AppMarkdownBlock.parse("> Important\n> Keep a backup\n\n```swift\nlet version = 2\nprint(version)\n```\n\nUse `Settings`.")
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0].quoteDepth, 1)
        XCTAssertEqual(String(blocks[0].text.characters), "Important\nKeep a backup")
        XCTAssertTrue(blocks[1].isCode)
        XCTAssertEqual(String(blocks[1].text.characters), "let version = 2\nprint(version)\n")
        XCTAssertTrue(blocks[2].text.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
    }

    func testPlainArabicNotesKeepLineBreaksAndEscapedSyntax() {
        let blocks = AppMarkdownBlock.parse("إصلاح مشكلة التنزيل\nتحسين الأداء\n\n\\*ملاحظة\\*")
        XCTAssertEqual(blocks.map { String($0.text.characters) }, ["إصلاح مشكلة التنزيل\nتحسين الأداء", "*ملاحظة*"])
        XCTAssertTrue(AppMarkdownBlock.parse("").isEmpty)
    }

    @MainActor func testMarkdownFitsNarrowScreensWithLargeArabicText() throws {
        let notes = "# ملاحظات التحديث\n\n- **تحسين الأداء** وإصلاح مشكلة التنزيل\n- [التفاصيل](https://example.com)\n\n```text\nA_long_code_sample_that_should_wrap_on_a_narrow_screen\n```"
        let content = AppMarkdownText(notes)
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.dynamicTypeSize, .accessibility3)
            .environment(\.colorScheme, .light)
            .padding(20)
            .frame(width: 320)
            .background(Color.white)
        let renderer = ImageRenderer(content: content)
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertEqual(image.size.width, 320)
        XCTAssertGreaterThan(image.size.height, 200)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Arabic Markdown — narrow screen and large text"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
