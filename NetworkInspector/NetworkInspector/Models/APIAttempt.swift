//
//  APIAttempt.swift
//  NetworkInspector
//
//

import Foundation

// MARK: - APIAttempt

/// A single network attempt within a request chain.
///
/// The recorder completes attempts on a background queue while the UI and the
/// exporters read them, so the mutable state sits behind a lock.
/// UI consumers should access data through the ``AttemptDisplayable`` protocol.
final class APIAttempt {
    let id: UUID = UUID()
    let index: Int
    let request: AttemptRequest

    /// Host-supplied payload decryptor. `nil` for plaintext requests.
    let decryptor: AttemptDecryptor?

    private let lock = NSLock()
    private var _response: AttemptResponse?
    private var _outcome: AttemptOutcome = .unknown

    var response: AttemptResponse? {
        lock.lock(); defer { lock.unlock() }
        return _response
    }

    var outcome: AttemptOutcome {
        lock.lock(); defer { lock.unlock() }
        return _outcome
    }

    init(request: AttemptRequest, index: Int, decryptor: AttemptDecryptor? = nil) {
        self.request = request
        self.index = index
        self.decryptor = decryptor
    }

    func complete(with response: AttemptResponse, outcome: AttemptOutcome) {
        lock.lock(); defer { lock.unlock() }
        _response = response
        _outcome = outcome
    }
}
