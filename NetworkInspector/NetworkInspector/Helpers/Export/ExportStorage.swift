//
//  ExportStorage.swift
//  NetworkInspector
//
//  Temporary files produced by the share action. They hold recorded headers
//  and bodies, so they get file protection, live in one directory and are
//  removed once shared.
//

import Foundation

enum ExportStorage {

    static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("NetworkToolKitExports", isDirectory: true)

    /// Removes files an earlier launch left behind. Runs once per process.
    static let removeLeftovers: Void = {
        try? FileManager.default.removeItem(at: root)
    }()

    /// A fresh location for a file called `name`.
    static func newURL(named name: String) throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(safeFileName(name))
    }

    static func write(_ contents: Data, named name: String) throws -> URL {
        let url = try newURL(named: name)
        try contents.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        return url
    }

    /// Deletes a file created here. Other locations are left alone.
    static func remove(_ url: URL) {
        let directory = url.deletingLastPathComponent()
        guard directory.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// `name` without path separators or control characters, short enough for
    /// the file system, keeping its extension.
    static func safeFileName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.newlines)
        let cleaned = name.components(separatedBy: forbidden).joined(separator: "_")
        let pathExtension = (cleaned as NSString).pathExtension
        let suffix = pathExtension.isEmpty || pathExtension.utf8.count > 16 ? "" : ".\(pathExtension)"
        var stem = String(cleaned.dropLast(suffix.count).drop { $0 == "." })
        while stem.utf8.count + suffix.utf8.count > 200 { stem.removeLast() }
        return (stem.isEmpty ? "export" : stem) + suffix
    }
}
