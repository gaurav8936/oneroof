import XCTest
@testable import OneRoofCore

/// LAB-2889 / LAB-2890: the Viewer's addresses, servers, offers, pages and typed addresses.
final class WebViewerTests: XCTestCase {
    func testExtractFindsDevServerLinesNewestFirst() {
        let text = """
          VITE v5.4.0  ready in 312 ms

          ➜  Local:   http://localhost:5173/
          ➜  Network: http://192.168.1.20:5173/
        Uvicorn running on http://0.0.0.0:8000 (Press CTRL+C to quit)
        """
        XCTAssertEqual(WebViewerLinks.extract(text), ["http://localhost:8000/", "http://192.168.1.20:5173/", "http://localhost:5173/"])
    }

    func testExtractStripsAnsiAndOsc8AndPunctuation() {
        let text = "\u{1B}[32mOpen \u{1B}]8;;http://localhost:3000/x\u{07}http://localhost:3000/x\u{1B}]8;;\u{07}\u{1B}[0m. See (https://example.com/a_(b)) and https://grafana.corp/d/1, done."
        XCTAssertEqual(WebViewerLinks.extract(text), ["https://grafana.corp/d/1", "https://example.com/a_(b)", "http://localhost:3000/x"])
    }

    func testExtractDedupesAndKeepsLatest() {
        XCTAssertEqual(WebViewerLinks.extract("http://localhost:3000 then https://a.dev then http://127.0.0.1:3000/"),
                       ["http://localhost:3000/", "https://a.dev/"])   // printed again last: newest
        XCTAssertEqual(WebViewerLinks.extract("no links here, http:// alone"), [])
    }

    func testLocalPortShort() {
        XCTAssertTrue(WebViewerLinks.isLocal("http://localhost:3000/"))
        XCTAssertTrue(WebViewerLinks.isLocal("http://app.localhost:3000/"))
        XCTAssertFalse(WebViewerLinks.isLocal("https://grafana.corp/"))
        XCTAssertEqual(WebViewerLinks.port("http://localhost:3000/"), 3000)
        XCTAssertEqual(WebViewerLinks.port("https://grafana.corp/"), 443)
        XCTAssertEqual(WebViewerLinks.short("http://localhost:5173/admin?x=1"), "localhost:5173/admin?x=1")
        XCTAssertEqual(WebViewerLinks.short("https://grafana.corp/"), "grafana.corp")
    }

    func testLsofParseKeepsLoopbackAndEveryAddressOnly() {
        let raw = "p100\ncnode\nn127.0.0.1:5173\nn[::1]:5173\np200\ncPython\nn*:8000\np300\ncrapportd\nn192.168.1.5:7000\n"
        XCTAssertEqual(ListeningPorts.parse(raw), [ListeningPort(port: 5173, pid: 100, command: "node"),
                                                   ListeningPort(port: 8000, pid: 200, command: "Python")])
    }

    func testForSessionFollowsTheProcessTree() {
        let ps = "  10     1\n  11    10\n  12    11\n  50     1\n"
        let lsof = "p12\ncnode\nn*:5173\np50\ncother\nn127.0.0.1:9000\np11\nczsh\nn127.0.0.1:7681\n"
        let mine = ListeningPorts.forSession(roots: [10], lsof: lsof, ps: ps, exclude: [7681])
        XCTAssertEqual(mine.map(\.port), [5173])
        XCTAssertEqual(ListeningPorts.forSession(roots: [], lsof: lsof, ps: ps), [])
    }

    func testOffersPreferPrintedPathAndDropDeadLocalhost() {
        let ports = [ListeningPort(port: 5173, pid: 1, command: "node")]
        let printed = ["https://grafana.corp/d/1", "http://localhost:5173/admin", "http://localhost:4000/"]
        let o = WebViewerOffers.merge(ports: ports, printed: printed)
        XCTAssertEqual(o.map(\.url), ["http://localhost:5173/admin", "https://grafana.corp/d/1"])
        XCTAssertEqual(o[0].source, .server("node"))
        XCTAssertEqual(o[1].source, .printed)
        XCTAssertEqual(WebViewerOffers.merge(ports: [ListeningPort(port: 3000, pid: 1, command: "ruby")], printed: []).map(\.url),
                       ["http://localhost:3000/"])
    }

    func testTabsOpenFocusReplaceClose() {
        var t = WebViewerTabs()
        let a = t.open("http://localhost:3000/")
        let b = t.open("http://localhost:4000/")
        XCTAssertEqual(t.current?.id, b)
        XCTAssertEqual(t.open("http://localhost:3000/"), a)   // already open: brought forward
        XCTAssertEqual(t.pages.count, 2)
        XCTAssertEqual(t.open("http://localhost:5000/", replace: true), a)
        XCTAssertEqual(t.pages.map(\.url), ["http://localhost:5000/", "http://localhost:4000/"])
        t.update(b, url: "http://localhost:4000/next", title: "Next")
        XCTAssertEqual(t.pages[1].title, "Next")
        t.close(b)
        XCTAssertEqual(t.current?.id, a)
        t.close(a)
        XCTAssertNil(t.current)
        for n in 0..<(WebViewerTabs.maxPages + 3) { t.open("http://localhost:\(3000 + n)/") }
        XCTAssertEqual(t.pages.count, WebViewerTabs.maxPages)
        XCTAssertEqual(t.pages.first?.url, "http://localhost:3003/")
    }

    func testTypedAddresses() {
        XCTAssertEqual(WebViewerAddress.url("3000"), "http://localhost:3000/")
        XCTAssertEqual(WebViewerAddress.url(":8080"), "http://localhost:8080/")
        XCTAssertEqual(WebViewerAddress.url("localhost:5173/admin"), "http://localhost:5173/admin")
        XCTAssertEqual(WebViewerAddress.url("grafana.corp/d/1"), "https://grafana.corp/d/1")
        XCTAssertEqual(WebViewerAddress.url("10.0.0.4:9000"), "http://10.0.0.4:9000/")
        XCTAssertEqual(WebViewerAddress.url("mac-mini.local:3000"), "http://mac-mini.local:3000/")
        XCTAssertEqual(WebViewerAddress.url("http://0.0.0.0:8000"), "http://localhost:8000/")
        XCTAssertNil(WebViewerAddress.url("how do I"))
        XCTAssertNil(WebViewerAddress.url("ftp://x"))
        XCTAssertNil(WebViewerAddress.url(""))
    }
}
