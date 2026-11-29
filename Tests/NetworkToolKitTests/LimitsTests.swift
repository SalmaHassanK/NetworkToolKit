import XCTest
@testable import NetworkToolKit

final class LimitsTests: XCTestCase {

    override func tearDown() {
        NetworkInspector.shared.enable()
        NetworkInspector.shared.disable()
        super.tearDown()
    }

    func testRecordedBodiesAreCappedAndTheCallerGetsEverything() throws {
        NetworkInspector.shared.enable(configuration: .init(maxBodyBytes: 100))
        InMemoryNetworkRecorder.shared.clearAll()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = NetworkInspector.shared.makeSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: URL(string: "https://stub.test/large")!)
        request.httpMethod = "POST"
        request.httpBody = Data(String(repeating: "b", count: 500).utf8)

        let done = expectation(description: "large")
        var received = 0
        session.dataTask(with: request, inspection: .init(tag: "large")) { data, _, _ in
            received = data?.count ?? 0
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)

        XCTAssertEqual(received, 4096)
        let attempt = try XCTUnwrap(InMemoryNetworkRecorder.shared.chains.value.first?.lastAttempt)
        XCTAssertTrue(try XCTUnwrap(attempt.responseBody).hasSuffix("(recorded 100 of 4096 bytes)"))
        XCTAssertLessThan(try XCTUnwrap(attempt.requestBody).count, 200)
    }

    func testTruncationDoesNotSplitACharacter() {
        let data = Data("aéé".utf8)
        XCTAssertEqual(String(data: data.utf8SafePrefix(2), encoding: .utf8), "a")
        XCTAssertEqual(String(data: data.utf8SafePrefix(3), encoding: .utf8), "aé")
    }

    func testIdleChainsExpire() {
        let registry = ChainRegistry.shared
        registry.timeToLive = 60
        _ = registry.chain(correlationId: "abandoned", tag: "a", defaultDecryptor: nil)
        XCTAssertNotNil(registry.existingChain(correlationId: "abandoned"))

        _ = registry.chain(correlationId: "later", tag: "b", defaultDecryptor: nil, now: Date() + 120)

        XCTAssertNil(registry.existingChain(correlationId: "abandoned"))
    }

    func testExportFileNamesAreSafe() {
        XCTAssertEqual(ExportStorage.safeFileName("../a/b.txt"), "_a_b.txt")
        let long = ExportStorage.safeFileName(String(repeating: "x", count: 500) + ".md")
        XCTAssertEqual(long.utf8.count, 200)
        XCTAssertTrue(long.hasSuffix(".md"))
    }

    func testExportFilesCanBeRemoved() throws {
        let url = try APILogExporter.writeTempFile(named: "log.txt", content: "secret")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        ExportStorage.remove(url)

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
