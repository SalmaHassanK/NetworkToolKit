import XCTest
// A plain import on purpose: a host app must be able to write an exporter
// using public API only.
import NetworkToolKit

private struct CSVExporter: NetworkLogExporter {
    let displayTitle = "CSV (.csv)"

    func export(_ chains: [ExportableChain], context: ExportContext) throws -> ExportArtifact {
        let rows = chains.flatMap { chain in
            chain.attempts.map { "\(chain.tag),\($0.method),\($0.url),\($0.statusCode ?? 0)" }
        }
        return .file(name: "logs.csv", contents: Data(rows.joined(separator: "\n").utf8))
    }
}

final class CustomExporterTests: XCTestCase {

    func testHostExporterCanBeInjected() throws {
        let configuration = NetworkInspectorUIConfiguration(customExporters: [CSVExporter()])
        let chain = ExportableChain(
            correlationId: "1",
            tag: "profile",
            isResolved: true,
            attempts: [ExportableAttempt(label: "Primary", method: "GET", url: "https://stub.test", statusCode: 200)]
        )

        let exporter = try XCTUnwrap(configuration.customExporters.first)
        guard case .file(let name, let contents) = try exporter.export([chain], context: ExportContext()) else {
            return XCTFail("Expected a file")
        }

        XCTAssertEqual(name, "logs.csv")
        XCTAssertEqual(String(data: contents, encoding: .utf8), "profile,GET,https://stub.test,200")
    }
}
