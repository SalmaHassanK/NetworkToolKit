import XCTest
@testable import NetworkToolKit

final class ExportTests: XCTestCase {

    private func makeChain() -> APIRequestChain {
        let chain = APIRequestChain(tag: "profile", requestId: "id-1")
        let attempt = chain.addAttemptOrReturnIfExist(request: AttemptRequest(
            id: "attempt-1",
            kind: .http,
            target: "https://stub.test/profile",
            httpMethod: "GET",
            headers: ["Accept": "application/json"],
            body: nil,
            startedAt: Date()
        ))
        attempt.complete(
            with: AttemptResponse(httpStatusCode: 200, headers: [:], body: "{}", endedAt: Date()),
            outcome: .success(statusCode: 200)
        )
        return chain
    }

    func testBuiltInExportsContainTheRequest() {
        let chain = makeChain()

        XCTAssertTrue(APILogExporter.exportAll(chains: [chain]).contains("https://stub.test/profile"))
        XCTAssertTrue(APILogExporter.exportAllMarkdownCollapsible(chains: [chain]).contains("https://stub.test/profile"))
    }

    func testSnapshotCopiesTheChain() {
        let snapshot = ExportableChain(chain: makeChain())

        XCTAssertEqual(snapshot.correlationId, "id-1")
        XCTAssertEqual(snapshot.attempts.map(\.url), ["https://stub.test/profile"])
        XCTAssertEqual(snapshot.attempts.first?.statusCode, 200)
        XCTAssertEqual(snapshot.attempts.first?.label, "Primary")
    }

    func testDirectoryArtifactIsZipped() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: directory.appendingPathComponent("a.txt"))

        let url = try ExportShareCoordinator.shareableURL(for: .directory(directory))

        XCTAssertEqual(url.pathExtension, "zip")
        XCTAssertEqual(try Data(contentsOf: url).prefix(2), Data("PK".utf8))
    }

    func testFileArtifactIsWritten() throws {
        let url = try ExportShareCoordinator.shareableURL(
            for: .file(name: "a/b.csv", contents: Data("x".utf8))
        )

        XCTAssertEqual(url.lastPathComponent, "a_b.csv")
        XCTAssertEqual(try Data(contentsOf: url), Data("x".utf8))
    }
}
