import LidarrUI
import BazarrUI
import BeszelUI
import PortainerUI
import ProwlarrUI
import SSHUI
import RadarrUI
import SharedUI
import SonarrUI
import SwiftUI
import SeerrUI
import TracearrUI

@main
struct FoyerApp: App {
    /// Register service modules here. Adding a service is one line in this array.
    @State private var environment: AppEnvironment
    @State private var feedback = FeedbackCenter()

    init() {
        let environment = AppEnvironment.live(modules: [SonarrModule(), RadarrModule(), LidarrModule(), ProwlarrModule(), BazarrModule(), BeszelModule(), PortainerModule(), SSHModule(), TracearrModule(), SeerrModule()])
        _environment = State(initialValue: environment)
        // Here, not in a view: a background refresh can launch Foyer with no window, and a
        // tapped notification can launch it before the first screen draws.
        AlertWatcher.shared.configure(environment)
        NotificationRouter.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(environment)
                .environment(feedback)
        }
        // Notifications catch up when iOS wakes Foyer.
        .backgroundTask(.appRefresh(AlertWatcher.refreshID)) {
            await AlertWatcher.shared.backgroundPass()
        }
    }
}
