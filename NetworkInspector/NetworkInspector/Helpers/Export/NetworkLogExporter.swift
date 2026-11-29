//
//  NetworkLogExporter.swift
//  NetworkInspector
//
//  Extension point for host-supplied export formats. The library ships plain
//  text and Markdown; an app that needs another format conforms to
//  ``NetworkLogExporter`` and passes it in
//  ``NetworkInspectorUIConfiguration/customExporters``.
//

import Foundation

// MARK: - NetworkLogExporter

/// A host-supplied export format offered by the inspector's share action.
public protocol NetworkLogExporter {

    /// Title shown in the format picker.
    var displayTitle: String { get }

    /// Builds the item to share. Called on a background queue.
    ///
    /// - Parameters:
    ///   - chains: Snapshot of the chains being shared, newest first.
    ///   - context: Information about the export that isn't tied to a chain.
    /// - Throws: Any error; the inspector shows it to the user.
    func export(_ chains: [ExportableChain], context: ExportContext) throws -> ExportArtifact
}

/// What a ``NetworkLogExporter`` produced.
public enum ExportArtifact {
    /// A single file, written by the library to a temporary location.
    case file(name: String, contents: Data)
    /// A directory the exporter created. The library zips it before sharing.
    case directory(URL)
}

/// Export-wide information handed to a ``NetworkLogExporter``.
public struct ExportContext {
    /// Label from ``NetworkInspectorUIConfiguration/environment``.
    public let environment: String?

    public init(environment: String? = nil) {
        self.environment = environment
    }
}

// MARK: - Snapshots

/// Immutable copy of one request chain.
public struct ExportableChain {
    public let correlationId: String
    public let tag: String
    public let isResolved: Bool
    /// Attempts in the order they were made.
    public let attempts: [ExportableAttempt]

    public init(
        correlationId: String,
        tag: String,
        isResolved: Bool,
        attempts: [ExportableAttempt]
    ) {
        self.correlationId = correlationId
        self.tag = tag
        self.isResolved = isResolved
        self.attempts = attempts
    }
}

/// Immutable copy of one attempt within a chain.
public struct ExportableAttempt {
    public let kind: AttemptKind
    public let label: String
    public let startedAt: Date
    /// `nil` while the attempt is still in flight.
    public let endedAt: Date?
    public let method: String
    public let url: String
    public let requestHeaders: [String: String]
    public let requestBody: Data?
    public let statusCode: Int?
    public let responseHeaders: [String: String]
    public let responseBody: String?

    public init(
        kind: AttemptKind = .http,
        label: String,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        method: String,
        url: String,
        requestHeaders: [String: String] = [:],
        requestBody: Data? = nil,
        statusCode: Int? = nil,
        responseHeaders: [String: String] = [:],
        responseBody: String? = nil
    ) {
        self.kind = kind
        self.label = label
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.method = method
        self.url = url
        self.requestHeaders = requestHeaders
        self.requestBody = requestBody
        self.statusCode = statusCode
        self.responseHeaders = responseHeaders
        self.responseBody = responseBody
    }
}

// MARK: - Internal mapping

extension ExportableChain {
    init(chain: APIRequestChain) {
        self.init(
            correlationId: chain.id,
            tag: chain.tag,
            isResolved: chain.isResolved.value,
            attempts: chain.attempts.value.map(ExportableAttempt.init(attempt:))
        )
    }
}

extension ExportableAttempt {
    init(attempt: APIAttempt) {
        self.init(
            kind: attempt.request.kind,
            label: attempt.label,
            startedAt: attempt.startedAt,
            endedAt: attempt.response?.endedAt,
            method: attempt.requestHTTPMethod,
            url: attempt.requestURL,
            requestHeaders: attempt.requestHeaders,
            requestBody: attempt.requestBody,
            statusCode: attempt.httpStatusCode,
            responseHeaders: attempt.responseHeaders ?? [:],
            responseBody: attempt.responseBody
        )
    }
}
