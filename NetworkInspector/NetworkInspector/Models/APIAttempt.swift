//
//  APIAttempt.swift
//  NetworkInspector
//
//

import Foundation

// MARK: - APIAttempt

/// A single network attempt within a request chain.
///
/// Internal state (`request`, `response`) is mutated by the chain tracker.
/// UI consumers should access data through the ``AttemptDisplayable`` protocol.
final class APIAttempt {
    let id: UUID = UUID()
    let index: Int
    let request: AttemptRequest
    private(set) var response: AttemptResponse?
    var outcome: AttemptOutcome = .unknown

    /// Host-supplied payload decryptor. `nil` for plaintext requests.
    var decryptor: AttemptDecryptor?

    init(request: AttemptRequest, index: Int) {
        self.request = request
        self.index = index
    }

    func setResponse(_ response: AttemptResponse) {
        self.response = response
    }
}
