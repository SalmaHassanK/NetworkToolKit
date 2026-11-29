//
//  NetworkInspectorURLProtocol.swift
//  NetworkInspector
//
//  URLProtocol-based transport interceptor. Reads the lifecycle context
//  attached to the request as a URLProtocol property (never serialized to
//  the wire) and records the request lifecycle without relying on a wrapper
//  URLSession delegate.
//

import Foundation

public final class NetworkInspectorURLProtocol: URLProtocol {
    private static let handledKey = "NetworkInspectorURLProtocolHandled"

    private var dataTask: URLSessionDataTask?
    private var response: URLResponse?
    private var receivedData = Data()
    private var lifecycle: InspectedChain?
    private var forwardedDelegate: URLSessionDelegate?
    private var decryptor: AttemptDecryptor?
    private var forwarder: ForwardingSession?

    // `URLProtocolClient` must be called on the thread that called
    // `startLoading`, in a run-loop mode that thread is serving.
    private var clientThread: Thread?
    private var clientModes: [String] = []
    /// Only read and written on the client thread.
    private var isStopped = false

    private var startedAt = Date()
    private let outcomeLock = NSLock()
    private var hasRecordedOutcome = false

    // Note: this deliberately keys on the attached context rather than on
    // `NetworkInspector.shared.isEnabled` — while disabled, no request is
    // ever instrumented (see `networkInspectorDataTask`), so nothing matches
    // here. The context is a URLProtocol property, so an unintercepted
    // request leaks nothing to the wire either way.
    public override class func canInit(with request: URLRequest) -> Bool {
        guard URLProtocol.property(forKey: handledKey, in: request) as? Bool != true else {
            return false
        }

        return NetworkInspectorRequestContext.context(for: request) != nil
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    public override func startLoading() {
        startedAt = Date()
        clientThread = Thread.current
        var modes = [RunLoop.Mode.default.rawValue]
        if let mode = RunLoop.current.currentMode?.rawValue, modes.contains(mode) == false {
            modes.append(mode)
        }
        clientModes = modes

        let sanitizedRequest = sanitizedInterceptedRequest(from: request)

        if let context = NetworkInspectorRequestContext.context(for: request) {
            lifecycle = context.lifecycle
            forwardedDelegate = context.forwardedDelegate
            decryptor = context.decryptor
            forwarder = context.forwarder
            beginLifecycle(
                context.lifecycle,
                kind: context.kind,
                // Snapshot captured before the request entered the URL loading
                // system — inside the protocol `httpBody` reads as nil because
                // the system converts it to `httpBodyStream`.
                request: context.requestSnapshot,
                decryptor: decryptor,
                mode: context.mode
            )
        }

        let forwarder = self.forwarder ?? ForwardingSession.fallback
        self.forwarder = forwarder
        let dataTask = forwarder.session.dataTask(with: sanitizedRequest)
        self.dataTask = dataTask
        forwarder.delegate.register(self, for: dataTask)
        dataTask.resume()
    }

    public override func stopLoading() {
        isStopped = true
        if let dataTask {
            forwarder?.delegate.unregister(dataTask)
            dataTask.cancel()
            recordAbandonedLoad()
        }
        dataTask = nil
        forwarder = nil
    }

    /// Copy handed to the internal session: the lifecycle context is removed
    /// and the request is marked handled so it can't be re-intercepted.
    private func sanitizedInterceptedRequest(from request: URLRequest) -> URLRequest {
        let fallbackURL = request.url ?? URL(string: "about:blank")!
        let mutableRequest = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest ?? NSMutableURLRequest(url: fallbackURL)

        NetworkInspectorRequestContext.removeContext(from: mutableRequest)
        URLProtocol.setProperty(true, forKey: Self.handledKey, in: mutableRequest)
        return mutableRequest as URLRequest
    }

    private func beginLifecycle(
        _ lifecycle: InspectedChain,
        kind: AttemptKind,
        request: NetworkRequestSnapshot,
        decryptor: AttemptDecryptor?,
        mode: RequestMode
    ) {
        lifecycle.beginAttempt(
            kind: kind,
            request: request,
            decryptor: decryptor,
            mode: mode
        )
    }

    /// The loading system stopped this load before the transport finished: the
    /// caller cancelled the task, or the task timed out. `URLProtocol` isn't
    /// told which, so the elapsed time decides. Does nothing if the load
    /// already finished.
    private func recordAbandonedLoad() {
        let timedOut = Date().timeIntervalSince(startedAt) >= request.timeoutInterval - 0.1
        // The partial body is left out: it belongs to the delegate queue.
        recordOutcomeOnce { lifecycle in
            lifecycle.completeCurrentAttempt(
                result: .failure(
                    error: URLError(timedOut ? .timedOut : .cancelled),
                    partialData: nil,
                    response: nil
                )
            )
        }
    }

    /// A finished load and a stop can race; only the first one is recorded, so
    /// a late one can't complete a follow-up attempt on the same chain.
    private func recordOutcomeOnce(_ record: (InspectedChain) -> Void) {
        outcomeLock.lock()
        let isFirst = hasRecordedOutcome == false
        hasRecordedOutcome = true
        outcomeLock.unlock()
        guard isFirst, let lifecycle else { return }
        record(lifecycle)
    }

    private func completeLifecycle(error: Error?) {
        recordOutcomeOnce { complete($0, error: error) }
    }

    private func complete(_ lifecycle: InspectedChain, error: Error?) {

        if let error {
            lifecycle.completeCurrentAttempt(
                result: .failure(
                    error: error,
                    partialData: receivedData.isEmpty ? nil : receivedData,
                    response: response.map { NetworkResponseSnapshot(response: $0) }
                )
            )
            return
        }

        guard let response else {
            lifecycle.completeCurrentAttempt(
                result: .failure(
                    error: MissingProtocolResponseError(),
                    partialData: receivedData.isEmpty ? nil : receivedData,
                    response: nil
                )
            )
            return
        }

        lifecycle.completeCurrentAttempt(
            result: .success(
                data: receivedData,
                response: NetworkResponseSnapshot(response: response)
            )
        )
    }

    // MARK: - Callbacks routed from the forwarding session delegate
    //
    // `response` and `receivedData` are only touched from the forwarding
    // session's serial delegate queue. Anything sent to `client` hops back to
    // the client thread.

    fileprivate func didReceive(
        response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        self.response = response
        performOnClientThread { [unowned self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        completionHandler(.allow)
    }

    fileprivate func didReceive(data: Data) {
        receivedData.append(data)
        performOnClientThread { [unowned self] in
            client?.urlProtocol(self, didLoad: data)
        }
    }

    fileprivate func didReceive(
        challenge: URLAuthenticationChallenge,
        session: URLSession,
        task: URLSessionTask,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // Same routing URLSession applies: connection-level challenges go to
        // the session-level method when the delegate has one, everything else
        // to the task-level method. A delegate with neither gets the default
        // handling, so the load can't stall waiting for an answer.
        if Self.sessionLevelMethods.contains(challenge.protectionSpace.authenticationMethod),
           let sessionDelegate = forwardedDelegate,
           sessionDelegate.responds(to: #selector(URLSessionDelegate.urlSession(_:didReceive:completionHandler:))) {
            sessionDelegate.urlSession?(
                session,
                didReceive: challenge,
                completionHandler: completionHandler
            )
            return
        }

        if let taskDelegate = forwardedDelegate as? URLSessionTaskDelegate,
           taskDelegate.responds(to: #selector(URLSessionTaskDelegate.urlSession(_:task:didReceive:completionHandler:))) {
            taskDelegate.urlSession?(session, task: task, didReceive: challenge, completionHandler: completionHandler)
            return
        }

        completionHandler(.performDefaultHandling, nil)
    }

    private static let sessionLevelMethods: Set<String> = [
        NSURLAuthenticationMethodServerTrust,
        NSURLAuthenticationMethodClientCertificate,
        NSURLAuthenticationMethodNTLM,
        NSURLAuthenticationMethodNegotiate
    ]

    /// Lets the host's delegate decide about a redirect. Returning `nil` there
    /// delivers the redirect response itself to the caller.
    fileprivate func willRedirect(
        session: URLSession,
        task: URLSessionTask,
        response: HTTPURLResponse,
        newRequest: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let selector = #selector(URLSessionTaskDelegate.urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:))
        guard let delegate = forwardedDelegate as? URLSessionTaskDelegate,
              delegate.responds(to: selector)
        else {
            completionHandler(newRequest)
            return
        }
        delegate.urlSession?(
            session,
            task: task,
            willPerformHTTPRedirection: response,
            newRequest: newRequest,
            completionHandler: completionHandler
        )
    }

    fileprivate func didComplete(error: Error?) {
        // Recorded before the client is told, so the inspector is up to date
        // by the time the app's completion handler runs.
        completeLifecycle(error: error)
        performOnClientThread { [unowned self] in
            if let error {
                client?.urlProtocol(self, didFailWithError: error)
            } else {
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    // MARK: - Client thread

    /// Runs `block` on the client thread, preserving call order, unless
    /// loading has been stopped by then.
    private func performOnClientThread(_ block: @escaping () -> Void) {
        guard let clientThread else { return }
        perform(
            #selector(runClientBlock(_:)),
            on: clientThread,
            with: ClientBlock(block),
            waitUntilDone: false,
            modes: clientModes
        )
    }

    // `perform` retains the receiver until the selector has run, which keeps
    // `unowned self` inside the blocks safe.
    @objc private func runClientBlock(_ box: ClientBlock) {
        guard isStopped == false else { return }
        box.block()
    }
}

private final class ClientBlock: NSObject {
    let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
}

// MARK: - ForwardingSession

/// The internal session that performs intercepted requests on behalf of one
/// instrumented session. It uses the caller's configuration (headers,
/// timeouts, cookies, custom protocol classes) minus the inspector protocol,
/// and is shared by that session's requests so connections are reused.
///
/// Invalidated when its owner and all in-flight requests have released it.
final class ForwardingSession {

    /// Used for requests issued on sessions not built by `makeSession`.
    static let fallback = ForwardingSession(configuration: .default)

    let session: URLSession
    fileprivate let delegate = MultiplexingSessionDelegate()

    init(configuration: URLSessionConfiguration) {
        let forwarding = configuration.copy() as? URLSessionConfiguration ?? configuration
        forwarding.protocolClasses = (forwarding.protocolClasses ?? [])
            .filter { $0 != NetworkInspectorURLProtocol.self }
        session = URLSession(configuration: forwarding, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }
}

// MARK: - MultiplexingSessionDelegate

/// Routes shared-session callbacks to the protocol instance that owns each
/// task. Instances are registered in `startLoading` and removed on completion
/// or `stopLoading` — whichever comes first — so they are retained exactly as
/// long as their load.
private final class MultiplexingSessionDelegate: NSObject, URLSessionDataDelegate {

    private let lock = NSLock()
    private var handlers: [Int: NetworkInspectorURLProtocol] = [:]

    func register(_ handler: NetworkInspectorURLProtocol, for task: URLSessionTask) {
        lock.lock()
        defer { lock.unlock() }
        handlers[task.taskIdentifier] = handler
    }

    func unregister(_ task: URLSessionTask) {
        lock.lock()
        defer { lock.unlock() }
        handlers.removeValue(forKey: task.taskIdentifier)
    }

    private func handler(for task: URLSessionTask) -> NetworkInspectorURLProtocol? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[task.taskIdentifier]
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let handler = handler(for: dataTask) else {
            completionHandler(.cancel)
            return
        }
        handler.didReceive(response: response, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        handler(for: dataTask)?.didReceive(data: data)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard let handler = handler(for: task) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        handler.didReceive(
            challenge: challenge,
            session: session,
            task: task,
            completionHandler: completionHandler
        )
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let handler = handler(for: task) else {
            completionHandler(nil)
            return
        }
        handler.willRedirect(
            session: session,
            task: task,
            response: response,
            newRequest: request,
            completionHandler: completionHandler
        )
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let handler = handler(for: task) else { return }
        unregister(task)
        handler.didComplete(error: error)
    }
}

private struct MissingProtocolResponseError: LocalizedError {
    var errorDescription: String? {
        "The URLProtocol interceptor completed without response metadata."
    }
}
