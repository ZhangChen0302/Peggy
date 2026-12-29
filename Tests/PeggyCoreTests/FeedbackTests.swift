import XCTest
import PeggyCore

final class FeedbackTests: XCTestCase {
    func testFormLinks() throws {
        for kind in Feedback.allCases {
            let url = kind.url(version: "0.1.0-beta.2", macOS: "15.2.0", chip: "Apple Silicon", includeEnvironment: true)
            XCTAssertEqual(url.host, "github.com")
            XCTAssertEqual(url.path, "/ZhangChen0302/Peggy/issues/new")
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") }),
                           ["template": kind.rawValue, "peggy_version": "0.1.0-beta.2", "macos_version": "15.2.0", "chip": "Apple Silicon"])
        }
    }

    func testWithoutDeviceInformation() {
        for kind in Feedback.allCases {
            XCTAssertEqual(kind.url(version: "dev", macOS: "15", chip: "Intel", includeEnvironment: false).query,
                           "template=" + kind.rawValue)
        }
    }
}
