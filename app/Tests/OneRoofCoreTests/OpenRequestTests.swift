import XCTest
@testable import OneRoofCore

/// LAB-2926 · roof-open requests and oneroof://web links.
final class OpenRequestTests: XCTestCase {
    func testOnlyWebAddressesAreTaken() {
        XCTAssertEqual(OpenRequest(json: ["seq": 3, "url": "https://github.com/login/device"])?.seq, 3)
        XCTAssertNil(OpenRequest(json: ["seq": 4, "url": "file:///etc/passwd"]))
        let st = RoofdRuntime.sessionState(["id": "s", "open": [["seq": 1, "url": "http://localhost:3000"], ["seq": 2, "url": "javascript:x"]]])
        XCTAssertEqual(st?.openRequests, [OpenRequest(seq: 1, url: "http://localhost:3000")])
    }

    func testWebLinkOpensOnlyPages() {
        XCTAssertEqual(RoofLink.parse(URL(string: "oneroof://web?url=http%3A%2F%2Flocalhost%3A5173&session=dev")!),
                       .web(url: "http://localhost:5173", session: "dev"))
        XCTAssertEqual(RoofLink.parse(URL(string: "oneroof://web?url=https://example.com")!), .web(url: "https://example.com", session: nil))
        XCTAssertNil(RoofLink.parse(URL(string: "oneroof://web?url=file:///tmp/x")!))
        XCTAssertNil(RoofLink.parse(URL(string: "oneroof://web")!))
    }
}
