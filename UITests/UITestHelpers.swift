import AppKit
import XCTest

@MainActor
extension XCTestCase {
    func writePNG(width: Int, height: Int, to url: URL) throws {
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        bitmap.setFillColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let representation = NSBitmapImageRep(cgImage: try XCTUnwrap(bitmap.makeImage()))
        try XCTUnwrap(representation.representation(using: .png, properties: [:])).write(to: url)
    }

    func chooseLayout(_ title: String, in app: XCUIApplication) {
        let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
        layout.click()
        layout.menuItems[title].click()
    }

    func resize(_ window: XCUIElement, to width: CGFloat) {
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -1, dy: 0))
        let target = edge.withOffset(CGVector(dx: width - window.frame.width, dy: 0))
        edge.click(forDuration: 0.1, thenDragTo: target)
    }

    func detailRows(in app: XCUIApplication) -> XCUIElementQuery {
        app.outlines["folder-contents"].descendants(matching: .outlineRow)
    }

    func row(_ name: String, in app: XCUIApplication) -> XCUIElement {
        detailRows(in: app).containing(.any, identifier: name).firstMatch
    }

    func nameCell(_ name: String, in app: XCUIApplication) -> XCUICoordinate {
        row(name, in: app).cells.firstMatch.staticTexts[name]
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    func assertText(_ expected: String, in element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let value = element.value as? String ?? ""
        let label = element.label
        XCTAssertTrue(
            value.contains(expected) || label.contains(expected),
            "Expected \(expected) in value \(value) or label \(label).",
            file: file,
            line: line
        )
    }
}
