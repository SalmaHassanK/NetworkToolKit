import Foundation

/// Answers the demo's requests locally, so every scenario behaves the same on
/// any network. Installed through the session configuration; the inspector
/// still sees and records each request.
final class DemoStubProtocol: URLProtocol {

    private var timer: Timer?

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let delay: TimeInterval
        switch url.path {
        case "/delay/2":  delay = 2
        case "/delay/10": delay = request.timeoutInterval
        default:          delay = 0.4
        }

        // A run-loop timer keeps the `client` calls on the loading thread.
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.respond(to: url)
        }
        RunLoop.current.add(timer, forMode: .common)
        self.timer = timer
    }

    override func stopLoading() {
        timer?.invalidate()
        timer = nil
    }

    private func respond(to url: URL) {
        if url.path == "/delay/10" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }

        let (status, json) = Self.stub(method: request.httpMethod ?? "GET", url: url)
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: json)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func stub(method: String, url: URL) -> (Int, Any) {
        let post: [String: Any] = ["userId": 1, "id": 1, "title": "Sample post", "body": "Stubbed response."]

        switch (method, url.path) {
        case ("GET", "/posts/1"), ("GET", "/posts/2"):
            return (200, post)
        case ("GET", "/posts"):
            return (200, [post, post])
        case ("POST", "/posts"):
            return (201, ["id": 101])
        case ("DELETE", "/posts/1"):
            return (200, [String: Any]())
        case ("GET", "/users/1"):
            return (200, ["id": 1, "name": "Sample User", "email": "user@example.com"])
        case ("GET", "/todos/1"):
            return (200, ["id": 1, "title": "Sample todo", "completed": false])
        case ("GET", "/comments"):
            return (200, [["id": 1, "body": "First"], ["id": 2, "body": "Second"]])
        case ("GET", "/delay/2"):
            return (200, ["delayed": true])
        case ("GET", "/status/500"):
            return (500, ["error": "Internal Server Error"])
        default:
            return (404, ["error": "Not Found"])
        }
    }
}
