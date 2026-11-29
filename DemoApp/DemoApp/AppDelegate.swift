import UIKit
import NetworkToolKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {

        // Enable before any session is created. The inspector records headers
        // and payloads: in a real app, gate this to non-production builds.
        NetworkInspector.shared.enable(
            uiConfiguration: .init(
                environment: "Demo",
                exportFormats: [.plainText, .markdown]
            ),
            configuration: .init(
                maxChains: 200,
                maxPendingChains: 500,
                pendingChainTTL: 15 * 60
            )
        )

        return true
    }
}
