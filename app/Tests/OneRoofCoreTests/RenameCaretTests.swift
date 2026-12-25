import XCTest

/// ONR-150 (owner 2026-12-17): the Rename session dialog showed no caret ("impossible to know where you are"): it opened
/// with the whole name selected, and a selection hides the caret. Both rename fields now open with the caret at the end
/// and nothing selected. The app target has no test target, so this guards the source.
final class RenameCaretTests: XCTestCase {
    func test_ONR150_renameFieldsOpenWithAVisibleCaretNotASelection() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/OneRoof/UI/Components/SessionRow.swift").path
        let src = try String(contentsOfFile: file, encoding: .utf8)
        XCTAssertFalse(src.contains("editor.selectAll(nil)"), "selecting the whole name hides the caret")
        XCTAssertGreaterThanOrEqual(src.components(separatedBy: "setSelectedRange(NSRange(location: (f.stringValue as NSString).length, length: 0))").count - 1, 2,
                                    "both the inline field and the dialog put the caret at the end")
        XCTAssertTrue(src.contains("inModes: [.modalPanel, .common]"), "the dialog's focus runs inside the modal run loop")
    }
}
