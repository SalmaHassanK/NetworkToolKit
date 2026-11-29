import XCTest
@testable import NetworkToolKit

final class InterceptionTests: XCTestCase {

    private var session: URLSession!

    override func setUp() {
        super.setUp()
        NetworkInspector.shared.enable()
        InMemoryNetworkRecorder.shared.clearAll()
        session = makeSession()
    }

    override func tearDown() {
        session.invalidateAndCancel()
        NetworkInspector.shared.disable()
        super.tearDown()
    }

    private var chains: [APIRequestChain] { InMemoryNetworkRecorder.shared.chains.value }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Caller": "demo"]
        return NetworkInspector.shared.makeSession(configuration: configuration)
    }

    private func url(_ path: String) -> URL {
        URL(string: "https://stub.test\(path)")!
    }

    @discardableResult
    private func send(
        _ path: String,
        inspection: InspectionContext? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> (data: Data?, response: HTTPURLResponse?, error: Error?) {
        let done = expectation(description: path)
        var result: (Data?, HTTPURLResponse?, Error?)
        session.dataTask(
            with: URLRequest(url: url(path)),
            inspection: inspection ?? .init(tag: path)
        ) { data, response, error in
            result = (data, response as? HTTPURLResponse, error)
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        return result
    }

    func testSuccessIsRecordedBeforeCompletion() throws {
        let result = send("/ok")

        XCTAssertEqual(result.response?.statusCode, 200)
        let chain = try XCTUnwrap(chains.first)
        XCTAssertTrue(chain.isResolved.value)
        XCTAssertEqual(chain.lastAttempt?.response?.httpStatusCode, 200)
        XCTAssertEqual(chain.lastAttempt?.response?.body, #"{"path":"/ok"}"#)
    }

    func testCallerConfigurationIsUsedForForwarding() {
        send("/ok")

        XCTAssertEqual(StubURLProtocol.lastRequest?.value(forHTTPHeaderField: "X-Caller"), "demo")
    }

    func testTransportFailureIsRecorded() throws {
        let result = send("/offline")

        XCTAssertEqual((result.error as? URLError)?.code, .notConnectedToInternet)
        let chain = try XCTUnwrap(chains.first)
        XCTAssertTrue(chain.isResolved.value)
        guard case .networkError = chain.finalOutcome else {
            return XCTFail("Expected a network error, got \(chain.finalOutcome)")
        }
    }

    func testFallbackJoinsTheSameChain() throws {
        let id = UUID().uuidString
        let mode = RequestMode.async { $0.statusCode == 200 }

        send("/missing", inspection: .init(correlationId: id, tag: "profile", mode: mode))
        XCTAssertEqual(chains.first?.isResolved.value, false)
        send("/ok", inspection: .init(correlationId: id, tag: "profile", mode: mode))

        XCTAssertEqual(chains.count, 1)
        let chain = try XCTUnwrap(chains.first)
        XCTAssertEqual(chain.attempts.value.map(\.httpStatusCode), [404, 200])
        XCTAssertTrue(chain.isResolved.value)
    }

    func testCancellationReachesTheCaller() {
        let done = expectation(description: "cancelled")
        let task = session.dataTask(with: URLRequest(url: url("/hang")), inspection: .init(tag: "hang")) { _, _, error in
            XCTAssertEqual((error as? URLError)?.code, .cancelled)
            done.fulfill()
        }
        task.resume()
        waitUntil { StubURLProtocol.lastRequest?.url?.path == "/hang" }
        task.cancel()
        wait(for: [done], timeout: 5)

        waitUntil { self.chains.first?.isResolved.value == true }
        XCTAssertEqual(chains.first?.lastAttempt?.response != nil, true)
    }

    func testTimeoutIsRecorded() {
        let done = expectation(description: "timed out")
        var request = URLRequest(url: url("/hang"))
        request.timeoutInterval = 1
        session.dataTask(with: request, inspection: .init(tag: "timeout")) { _, _, error in
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)

        waitUntil { self.chains.first?.isResolved.value == true }
        guard case .networkError(let message) = chains.first?.finalOutcome else {
            return XCTFail("Expected a network error")
        }
        XCTAssertEqual(message, URLError(.timedOut).localizedDescription)
    }

    private func waitUntil(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let met = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in condition() },
            object: nil
        )
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: 5), .completed, file: file, line: line)
    }

    func testManyConcurrentRequestsAllComplete() {
        let done = expectation(description: "all")
        done.expectedFulfillmentCount = 100
        for index in 0..<100 {
            session.dataTask(with: URLRequest(url: url("/ok")), inspection: .init(tag: "\(index)")) { _, response, _ in
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                done.fulfill()
            }.resume()
        }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(chains.count, 100)
        XCTAssertTrue(chains.allSatisfy { $0.isResolved.value })
    }

    func testDisabledInspectorRecordsNothing() {
        NetworkInspector.shared.disable()
        session.invalidateAndCancel()
        session = makeSession()

        XCTAssertEqual(send("/ok").response?.statusCode, 200)
        XCTAssertTrue(chains.isEmpty)
    }
}
