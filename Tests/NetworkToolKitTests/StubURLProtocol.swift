import Foundation

/// Answers requests to `stub.test` without touching the network.
/// `/ok` → 200, `/missing` → 404, `/offline` → transport error,
/// `/hang` → never answers, `/trust` and `/basic` → authentication challenge
/// then 200, `/redirect` → 302 to `/ok`, `/large` → 200 with a 4 KB body.
final class StubURLProtocol: URLProtocol, URLAuthenticationChallengeSender {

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
        case "/trust", "/basic":
            let space = URLProtectionSpace(
                host: "stub.test", port: 443, protocol: "https", realm: nil,
                authenticationMethod: url.path == "/trust"
                    ? NSURLAuthenticationMethodServerTrust
                    : NSURLAuthenticationMethodHTTPBasic
            )
            client?.urlProtocol(self, didReceive: URLAuthenticationChallenge(
                protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
                failureResponse: nil, error: nil, sender: self
            ))
        case "/redirect":
            let response = HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                headerFields: ["Location": "https://stub.test/ok"]
            )!
            var next = request
            next.url = URL(string: "https://stub.test/ok")
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        default:
            let status = url.path == "/missing" ? 404 : 200
            let response = HTTPURLResponse(
                url: url,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let body = url.path == "/large"
                ? String(repeating: "a", count: 4096)
                : #"{"path":"\#(url.path)"}"#
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    // MARK: - URLAuthenticationChallengeSender

    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) { answerChallenge() }
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) { answerChallenge() }
    func performDefaultHandling(for challenge: URLAuthenticationChallenge) { answerChallenge() }
    func rejectProtectionSpaceAndContinue(with challenge: URLAuthenticationChallenge) { answerChallenge() }
    func cancel(_ challenge: URLAuthenticationChallenge) {
        client?.urlProtocol(self, didFailWithError: URLError(.userCancelledAuthentication))
    }

    private func answerChallenge() {
        guard let url = request.url else { return }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}
