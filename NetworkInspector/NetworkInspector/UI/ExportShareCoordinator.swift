//
//  ExportShareCoordinator.swift
//  NetworkInspector
//
//  Centralises the share flow used by the inspector's panel and detail
//  screens: when more than one format is available a picker is presented
//  first, otherwise the share dialog opens directly.
//
//  Both call sites (``APILogsPanelVC`` for all chains, ``ChainDetailVC`` for
//  a single chain) supply small closures that produce the file to share.
//

import UIKit

struct ExportShareCoordinator {

    private enum Option {
        case builtIn(ExportFormat)
        case custom(NetworkLogExporter)

        var title: String {
            switch self {
            case .builtIn(let format):  return format.displayTitle
            case .custom(let exporter): return exporter.displayTitle
            }
        }
    }

    let formats: [ExportFormat]
    let customExporters: [NetworkLogExporter]
    let context: ExportContext
    let barButton: UIBarButtonItem?
    /// Chains handed to custom exporters. Evaluated on the main thread.
    let chains: () -> [ExportableChain]
    /// Returns the file name + content for the `.plainText` format.
    let plainText: () -> (name: String, content: String)
    /// Returns the file name + content for the `.markdown` format.
    let markdown: () -> (name: String, content: String)

    private var options: [Option] {
        formats.map(Option.builtIn) + customExporters.map(Option.custom)
    }

    func present(from viewController: UIViewController) {
        let options = self.options
        guard let first = options.first else { return }

        if options.count == 1 {
            run(first, from: viewController)
            return
        }

        let picker = UIAlertController(title: "Share as…", message: nil, preferredStyle: .actionSheet)
        for option in options {
            picker.addAction(UIAlertAction(title: option.title, style: .default) { _ in
                self.run(option, from: viewController)
            })
        }
        picker.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        picker.popoverPresentationController?.barButtonItem = barButton
        viewController.present(picker, animated: true)
    }

    private func run(_ option: Option, from viewController: UIViewController) {
        let build: () throws -> URL

        switch option {
        case .builtIn(let format):
            build = {
                let (name, content) = format == .plainText ? plainText() : markdown()
                return try APILogExporter.writeTempFile(named: name, content: content)
            }

        case .custom(let exporter):
            let snapshot = chains()
            build = {
                try Self.shareableURL(for: exporter.export(snapshot, context: context))
            }
        }

        // Export builders format every recorded body, so they run off-main;
        // the share sheet is presented once the file is ready.
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try build() }
            DispatchQueue.main.async {
                switch result {
                case .success(let url):     presentActivity(file: url, from: viewController)
                case .failure(let error):   presentFailure(error, from: viewController)
                }
            }
        }
    }

    /// Turns an artifact into a single file URL the share sheet can send.
    static func shareableURL(for artifact: ExportArtifact) throws -> URL {
        let fileManager = FileManager.default

        switch artifact {
        case .file(let name, let contents):
            return try ExportStorage.write(contents, named: name)

        case .directory(let directory):
            let zip = try ExportStorage.newURL(named: directory.lastPathComponent + ".zip")
            var coordinationError: NSError?
            var copyError: Error?
            // `.forUploading` hands the accessor a zipped copy of a directory
            // that only lives for the duration of the block.
            NSFileCoordinator().coordinate(
                readingItemAt: directory,
                options: .forUploading,
                error: &coordinationError
            ) { temporaryZip in
                do {
                    try fileManager.copyItem(at: temporaryZip, to: zip)
                    try fileManager.setAttributes(
                        [.protectionKey: FileProtectionType.completeUnlessOpen],
                        ofItemAtPath: zip.path
                    )
                } catch {
                    copyError = error
                }
            }
            if let error = coordinationError ?? copyError { throw error }
            return zip
        }
    }

    private func presentActivity(file: URL, from viewController: UIViewController) {
        let activity = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        activity.completionWithItemsHandler = { activityType, completed, _, _ in
            // Backing out of one activity leaves the sheet open, so the file
            // is still needed then.
            if completed || activityType == nil { ExportStorage.remove(file) }
        }
        activity.popoverPresentationController?.barButtonItem = barButton
        viewController.present(activity, animated: true)
    }

    private func presentFailure(_ error: Error, from viewController: UIViewController) {
        let alert = UIAlertController(
            title: "Export failed",
            message: error.localizedDescription,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        viewController.present(alert, animated: true)
    }
}
