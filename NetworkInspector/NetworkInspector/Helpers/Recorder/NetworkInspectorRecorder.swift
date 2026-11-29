//
//  NetworkInspectorRecorder.swift
//  NetworkInspector
//
//  Recording contract for the network inspector.
//
//  ## Shape
//  - `startRequestChain` opens a new chain keyed by `correlationId`.
//  - `appendToRequestChain` appends a follow-up attempt (fallback, silent push,
//    retry…) onto an existing chain.
//  - `completeCurrentAttempt` records the outcome of the last attempt and
//    either closes the chain or keeps it open for follow-ups.
//  - `closeRequestChain` closes a chain whose last attempt was already completed.
//
//  ## Correlation ID
//  The chain key. Two attempts share a chain iff the caller passes the same
//  `correlationId`. The ID is supplied in-process by the network layer at the
//  recorder call site — it is never written to or read from an HTTP header,
//  so backend contracts are unaffected.
//
//  ## Decryptor
//  Optional host-supplied closure for apps that encrypt payloads. Stored on
//  the attempt and applied while the attempt is recorded. The closure owns its
//  cipher, so key rotation does not invalidate it.
//
//  ## Enabling
//  `NetworkInspector.shared.enable(uiConfiguration:configuration:)` turns recording on by
//  installing the in-memory recorder. While disabled, the interceptor
//  short-circuits on the nil-check (`NetworkInspector.shared.recorder?…`).
//

import Foundation
import Combine

/// Host-supplied ciphertext-to-plaintext closure, stored per attempt and
/// applied while the attempt is recorded.
public typealias AttemptDecryptor = (Data) throws -> Data

/// Read-only surface the inspector UI (``APILogsPanelVC``, ``APILogExporter``)
/// uses to access recorded chains. The concrete recorder
/// ``InMemoryNetworkRecorder`` conforms to this so the UI stays decoupled
/// from the recording implementation.
protocol NetworkInspectorReadable: AnyObject {
    var chains: CurrentValueSubject<[APIRequestChain], Never> { get }
    var environmentName: String? { get }
    func clearAll()
}

/// Classifies an attempt within a chain. Drives UI labelling and result mapping.
public enum AttemptKind: Equatable {
    /// HTTP round-trip attempt.
    case http
    /// Out-of-band completion delivered via push notification, resolving an
    /// existing logical request after the HTTP round-trip has finished.
    case pushNotification
}

public extension AttemptKind {
    /// `true` for synthetic completions delivered outside an HTTP round-trip.
    /// Drives type-specific UI rendering.
    var isExternalCompletion: Bool {
        self == .pushNotification
    }
}

/// Terminal outcome for an attempt. Carries raw transport bytes so the UI can
/// render ciphertext or invoke the attempt's decryptor on demand.
public enum AttemptResult {
    case success(data: Data, response: NetworkResponseSnapshot)
    case failure(error: Error, partialData: Data?, response: NetworkResponseSnapshot?)
}

/// The 3-method recording contract called by the network layer.
///
/// Implementations are responsible for:
/// - thread-safe storage of chains keyed by `correlationId`,
/// - eviction policy (max chains, TTL on unresolved chains),
/// - exposing chains to the inspector UI.
protocol NetworkInspectorRecorder: AnyObject {

    /// Open a new chain. Idempotent — calling with the same `correlationId`
    /// of an unresolved chain is a no-op.
    ///
    /// - Parameters:
    ///   - correlationId: Stable key shared by every attempt in this chain.
    ///   - tag: Human-readable label (request name / URL path).
    ///   - kind: Classification of the chain's first attempt. Chains open
    ///     with `.http`; `.pushNotification` opens a chain only when the
    ///     completion arrives for an unknown correlation ID.
    ///   - request: Portable transport snapshot captured by the host adapter.
    ///   - decryptor: Per-request payload decryptor. `nil` for plaintext
    ///     requests.
    func startRequestChain(
        correlationId: String,
        tag: String,
        kind: AttemptKind,
        request: NetworkRequestSnapshot,
        decryptor: AttemptDecryptor?
    )

    /// Append a follow-up attempt to an existing chain.
    ///
    /// Used for fallback HTTP retries and silent-push deliveries that
    /// resolve a pending sync request.
    func appendToRequestChain(
        with correlationId: String,
        kind: AttemptKind,
        request: NetworkRequestSnapshot,
        decryptor: AttemptDecryptor?
    )

    /// Record the terminal outcome of the current attempt without necessarily
    /// closing the logical request chain. Use this when the HTTP round-trip has
    /// finished, but the overall request may continue through fallback, polling,
    /// push delivery, or another synthetic follow-up.
    func completeCurrentAttempt(
        correlationId: String,
        result: AttemptResult,
        keepChainOpen: Bool
    )

    /// Close the logical request chain after its latest attempt has already
    /// been completed. Useful for multi-stage flows where the transport result
    /// was recorded earlier and a later business decision determines that the
    /// chain is now terminal.
    func closeRequestChain(
        correlationId: String
    )
}

// MARK: - Storage configuration

/// Tunables for the in-memory recorder (storage / eviction only — UI-level
/// options live on ``NetworkInspectorUIConfiguration``).
///
/// - `maxChains`: Maximum number of completed chains to retain.
/// - `maxPendingChains`: Maximum number of unresolved chains to track.
/// - `pendingChainTTL`: Time-to-live for unresolved chains before eviction.
/// - `maxBodyBytes`: Largest request or response body kept per attempt; the
///   rest is dropped from the log (the app still receives it). Zero or less
///   keeps whole bodies.
public struct NetworkInspectorConfiguration {
    public var maxChains: Int
    public var maxPendingChains: Int
    public var pendingChainTTL: TimeInterval
    public var maxBodyBytes: Int

    public init(
        maxChains: Int = 200,
        maxPendingChains: Int = 500,
        pendingChainTTL: TimeInterval = 15 * 60, // 15 minutes
        maxBodyBytes: Int = 1024 * 1024 // 1 MB
    ) {
        self.maxChains = maxChains
        self.maxPendingChains = maxPendingChains
        self.pendingChainTTL = pendingChainTTL
        self.maxBodyBytes = maxBodyBytes
    }
}

// MARK: - UI configuration

/// Output format offered by the inspector's share action.
public enum ExportFormat: CaseIterable {
    /// Human-readable plain-text dump (one `.txt` file).
    case plainText
    /// Markdown dump with collapsible chains/attempts (one `.md` file).
    case markdown

    /// Title shown in the format picker action sheet.
    public var displayTitle: String {
        switch self {
        case .plainText:        return "Plain text (.txt)"
        case .markdown:         return "Markdown (.md)"
        }
    }
}

/// Host-supplied UI configuration for the inspector. Passed once at
/// ``NetworkInspector/enable(uiConfiguration:)`` time and read back by the
/// inspector view controllers.
///
/// All fields are UI concerns:
/// - ``environment`` — label rendered in the panel title and export file
///   names. `nil` (default) hides the segment entirely.
/// - ``insights`` — extension point for badges and the
///   "Business insights" section in chain detail.
/// - ``exportFormats`` — built-in formats offered by the share action.
/// - ``customExporters`` — host-supplied formats listed after the built-in
///   ones. With a single format in total the share dialog opens directly; with
///   more than one a picker is shown first.
public struct NetworkInspectorUIConfiguration {
    public var environment: String?
    public var insights: ChainBusinessInsights?
    public var exportFormats: [ExportFormat]
    public var customExporters: [NetworkLogExporter]

    public init(
        environment: String? = nil,
        insights: ChainBusinessInsights? = nil,
        exportFormats: [ExportFormat] = [.plainText],
        customExporters: [NetworkLogExporter] = []
    ) {
        self.environment = environment
        self.insights = insights
        self.exportFormats = exportFormats
        self.customExporters = customExporters
    }
}
