import Foundation
import NetworkToolKit

class APIClient {

    private let session: URLSession
    private let base = "https://jsonplaceholder.typicode.com"
    private let delayBase = "https://httpbin.org"

    /// - Parameter useLiveNetwork: `false` answers every request locally with
    ///   ``DemoStubProtocol``; `true` calls the public test services.
    init(useLiveNetwork: Bool = false) {
        let configuration = URLSessionConfiguration.ephemeral
        if useLiveNetwork == false {
            configuration.protocolClasses = [DemoStubProtocol.self]
        }
        self.session = NetworkInspector.shared.makeSession(
            configuration: configuration,
            forwardingTo: nil
        )
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    // MARK: - GET /posts/1

    func getPost(completion: @escaping (Result<String, Error>) -> Void) {
        let url = URL(string: "\(base)/posts/1")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        session.dataTask(
            with: request,
            inspection: .init(tag: "GET /posts/1")
        ) { data, response, error in
            completion(Self.parse(data: data, response: response, error: error, keys: ["title"]))
        }.resume()
    }

    // MARK: - POST /posts

    func createPost(completion: @escaping (Result<String, Error>) -> Void) {
        let url = URL(string: "\(base)/posts")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body: [String: Any] = ["title": "NetworkInspector Demo", "body": "Inspecting traffic.", "userId": 1]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        session.dataTask(
            with: request,
            inspection: .init(tag: "POST /posts")
        ) { data, response, error in
            completion(Self.parse(data: data, response: response, error: error, keys: ["id"]))
        }.resume()
    }

    // MARK: - DELETE /posts/1

    func deletePost(completion: @escaping (Result<String, Error>) -> Void) {
        let url = URL(string: "\(base)/posts/1")!
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"

        session.dataTask(
            with: request,
            inspection: .init(tag: "DELETE /posts/1")
        ) { data, response, error in
            let result = Self.parse(data: data, response: response, error: error, keys: [])
            completion(result.map { _ in "Post deleted" })
        }.resume()
    }

    // MARK: - Primary → Fallback chain (async mode, same correlationId)

    func makeAsyncRequest(completion: @escaping (Result<String, Error>) -> Void) {
        let correlationId = UUID().uuidString
        let url = URL(string: "\(base)/nonexistent-endpoint-999")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        let mode = RequestMode.async(maxOpenInterval: 60) { attempt in
            guard let status = attempt.statusCode else { return false }
            return (200..<300).contains(status)
        }

        // `self` is captured strongly so the fallback runs even if the client
        // is replaced while the primary request is in flight.
        session.dataTask(
            with: request,
            inspection: .init(correlationId: correlationId, tag: "Primary Request (will fail)", mode: mode)
        ) { data, response, error in
            switch Self.parse(data: data, response: response, error: error, keys: []) {
            case .success(let message):
                completion(.success("Primary succeeded\n\(message)"))
            case .failure(let primaryError):
                self.makeFallbackRequest(correlationId: correlationId) { fallbackResult in
                    completion(fallbackResult.map { "Primary: \(primaryError.localizedDescription)\nFallback: \($0)" })
                }
            }
        }.resume()
    }

    private func makeFallbackRequest(correlationId: String, completion: @escaping (Result<String, Error>) -> Void) {
        let url = URL(string: "\(base)/users/1")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // Last step of the chain: the default `.sync` mode closes it.
        session.dataTask(
            with: request,
            inspection: .init(correlationId: correlationId, tag: "Fallback Request")
        ) { data, response, error in
            completion(Self.parse(data: data, response: response, error: error, keys: ["name", "email"]))
        }.resume()
    }

    // MARK: - Parallel Burst (4 independent requests fired simultaneously)

    func parallelBurst(completion: @escaping ([Result<String, Error>]) -> Void) {
        let paths = ["/posts/1", "/posts/2", "/users/1", "/todos/1"]
        let group = DispatchGroup()
        let lock = NSLock()
        var results: [Int: Result<String, Error>] = [:]

        for (index, path) in paths.enumerated() {
            group.enter()
            let url = URL(string: "\(base)\(path)")!
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            session.dataTask(
                with: request,
                inspection: .init(tag: "Burst\(index + 1): \(path)")
            ) { data, response, error in
                let result = Self.parse(data: data, response: response, error: error, keys: ["title", "name"])
                lock.lock(); results[index] = result; lock.unlock()
                group.leave()
            }.resume()
        }

        group.notify(queue: .global()) {
            completion((0..<paths.count).compactMap { results[$0] })
        }
    }

    // MARK: - Sequential Chain (3 steps, same correlationId, chain stays open between steps)

    func sequentialChain(completion: @escaping (Result<String, Error>) -> Void) {
        let correlationId = UUID().uuidString
        // keepOpen mode: chain stays open after each successful step
        let keepOpen = RequestMode.async(maxOpenInterval: 120) { _ in false }

        step1GetUser(correlationId: correlationId, mode: keepOpen) { result in
            guard case .success = result else {
                NetworkInspector.shared.closeChainIfOpen(correlationId: correlationId)
                completion(result)
                return
            }

            self.step2GetPosts(correlationId: correlationId, mode: keepOpen) { result in
                guard case .success = result else {
                    NetworkInspector.shared.closeChainIfOpen(correlationId: correlationId)
                    completion(result)
                    return
                }

                self.step3GetComments(correlationId: correlationId, completion: completion)
            }
        }
    }

    private func step1GetUser(correlationId: String, mode: RequestMode, completion: @escaping (Result<String, Error>) -> Void) {
        let url = URL(string: "\(base)/users/1")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        session.dataTask(
            with: request,
            inspection: .init(correlationId: correlationId, tag: "Step 1: GET /users/1", mode: mode)
        ) { data, response, error in
            completion(Self.parse(data: data, response: response, error: error, keys: ["name"]))
        }.resume()
    }

    private func step2GetPosts(correlationId: String, mode: RequestMode, completion: @escaping (Result<String, Error>) -> Void) {
        let url = URL(string: "\(base)/posts?userId=1")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        session.dataTask(
            with: request,
            inspection: .init(correlationId: correlationId, tag: "Step 2: GET /posts?userId=1", mode: mode)
        ) { data, response, error in
            completion(Self.parse(data: data, response: response, error: error, keys: []))
        }.resume()
    }

    private func step3GetComments(correlationId: String, completion: @escaping (Result<String, Error>) -> Void) {
        let url = URL(string: "\(base)/comments?postId=1")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // Default mode (.sync) — closes the chain on completion
        session.dataTask(
            with: request,
            inspection: .init(correlationId: correlationId, tag: "Step 3: GET /comments?postId=1")
        ) { data, response, error in
            if let data = data, Self.isSuccess(response),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                completion(.success("Status: \(status)\nLoaded \(arr.count) comments for post 1"))
            } else {
                completion(Self.parse(data: data, response: response, error: error, keys: []))
            }
        }.resume()
    }

    // MARK: - Error scenarios

    func badUrl(completion: @escaping (Result<String, Error>) -> Void) {
        send("\(base)/does/not/exist/999", tag: "GET /does/not/exist/999", completion: completion)
    }

    func serverError(completion: @escaping (Result<String, Error>) -> Void) {
        // The live test service for 500 is httpbin.
        send("\(delayBase)/status/500", tag: "GET /status/500", completion: completion)
    }

    func timeoutRequest(completion: @escaping (Result<String, Error>) -> Void) {
        send("\(delayBase)/delay/10", tag: "GET /delay/10 (times out)", timeout: 3, completion: completion)
    }

    // MARK: - Slow Request (~2s delay)

    func slowRequest(completion: @escaping (Result<String, Error>) -> Void) {
        send("\(delayBase)/delay/2", tag: "GET /delay/2 (slow)", timeout: 30, completion: completion)
    }

    // MARK: - Private helpers

    private func send(
        _ address: String,
        tag: String,
        timeout: TimeInterval = 15,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        var request = URLRequest(url: URL(string: address)!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = timeout

        session.dataTask(with: request, inspection: .init(tag: tag)) { data, response, error in
            completion(Self.parse(data: data, response: response, error: error, keys: []))
        }.resume()
    }

    private static func isSuccess(_ response: URLResponse?) -> Bool {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        return (200..<300).contains(status)
    }

    private static func parse(data: Data?, response: URLResponse?, error: Error?, keys: [String]) -> Result<String, Error> {
        if let error = error { return .failure(error) }
        guard let data = data, let http = response as? HTTPURLResponse else {
            return .failure(NSError(domain: "APIClient", code: -1, userInfo: [NSLocalizedDescriptionKey: "No response"]))
        }
        let status = http.statusCode
        guard isSuccess(http) else {
            return .failure(NSError(domain: "APIClient", code: status, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"]))
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let values = keys.compactMap { key -> String? in
                guard let value = json[key] else { return nil }
                return "\(key): \(value)"
            }
            let detail = values.isEmpty ? "\(data.count) bytes" : values.joined(separator: "\n")
            return .success("Status: \(status)\n\(detail)")
        }
        return .success("Status: \(status) — \(data.count) bytes")
    }
}
