import XCTest
@testable import NetworkToolKit

/// A delegate that implements no challenge or redirect callbacks.
private final class SilentDelegate: NSObject, URLSessionDelegate {}

/// Pins at session level and also handles task-level challenges.
private final class PinningDelegate: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var _calls: [String] = []
    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }
    private func record(_ call: String) { lock.lock(); _calls.append(call); lock.unlock() }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        record("session")
        completionHandler(.performDefaultHandling, nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        record("task")
        completionHandler(.performDefaultHandling, nil)
    }
}

private final class RedirectBlockingDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class SecurityTests: XCTestCase {

    override func setUp() {
        super.setUp()
        NetworkInspector.shared.enable()
        InMemoryNetworkRecorder.shared.clearAll()
    }

    override func tearDown() {
        NetworkInspector.shared.enable()
        NetworkInspector.shared.disable()
        super.tearDown()
    }

    @discardableResult
    private func send(_ path: String, delegate: URLSessionDelegate? = nil) -> HTTPURLResponse? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = NetworkInspector.shared.makeSession(configuration: configuration, forwardingTo: delegate)
        defer { session.invalidateAndCancel() }

        let done = expectation(description: path)
        var result: HTTPURLResponse?
        session.dataTask(
            with: URLRequest(url: URL(string: "https://stub.test\(path)")!),
            inspection: .init(tag: path)
        ) { _, response, _ in
            result = response as? HTTPURLResponse
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        return result
    }

    func testDelegateWithoutChallengeMethodsDoesNotHang() {
        XCTAssertEqual(send("/trust", delegate: SilentDelegate())?.statusCode, 200)
    }

    func testServerTrustGoesToTheSessionLevelPinner() {
        let delegate = PinningDelegate()
        send("/trust", delegate: delegate)
        XCTAssertEqual(delegate.calls, ["session"])
    }

    func testOtherChallengesGoToTheTaskLevelMethod() {
        let delegate = PinningDelegate()
        send("/basic", delegate: delegate)
        XCTAssertEqual(delegate.calls, ["task"])
    }

    func testHostCanBlockRedirects() {
        XCTAssertEqual(send("/redirect", delegate: RedirectBlockingDelegate())?.statusCode, 302)
    }

    func testReadingWhileRecordingIsThreadSafe() {
        let recorder = InMemoryNetworkRecorder.shared
        for index in 0..<200 {
            let id = "race-\(index)"
            recorder.startRequestChain(
                correlationId: id, tag: id, kind: .http,
                request: .init(target: "https://stub.test", method: "GET"), decryptor: nil
            )
        }
        let chains = recorder.chains.value
        let done = expectation(description: "writes")
        DispatchQueue.global().async {
            for index in 0..<200 {
                recorder.completeCurrentAttempt(
                    correlationId: "race-\(index)",
                    result: .success(data: Data("{}".utf8), response: .init(statusCode: 200)),
                    keepChainOpen: false
                )
            }
            done.fulfill()
        }
        for _ in 0..<50 {
            for chain in chains {
                _ = chain.finalOutcome
                _ = chain.lastAttempt?.responseBody
                _ = chain.isResolved.value
            }
        }
        wait(for: [done], timeout: 20)
    }
}
