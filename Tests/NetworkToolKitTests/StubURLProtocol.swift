import Foundation

/// Answers requests to `stub.test` without touching the network.
/// `/ok` → 200, `/missing` → 404, `/offline` → transport error,
/// `/hang` → never answers.
final class StubURLProtocol: URLProtocol {

    private static let lock = NSLock()
    private static var _lastRequest: URLRequest?

    static var lastRequest: URLRequest? {
        lock.lock(); defer { lock.unlock() }
        return _lastRequest
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "stub.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._lastRequest = request
        Self.lock.unlock()

        guard let url = request.url else { return }
        switch url.path {
        case "/hang":
            return
        case "/offline":
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        default:
            let status = url.path == "/missing" ? 404 : 200
            let response = HTTPURLResponse(
                url: url,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"path":"\#(url.path)"}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
