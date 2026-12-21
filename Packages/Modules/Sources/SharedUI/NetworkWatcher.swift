import Foundation
import Network

/// Calls back when the device's network path changes (Wi-Fi ↔ cellular, VPN on or off).
/// The first report, which only describes the starting network, is skipped.
final class NetworkWatcher: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "foyer.network-watcher")
    private var lastPath: NWPath?

    init(onChange: @escaping @Sendable () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let previous = self.lastPath
            self.lastPath = path
            guard let previous else { return }
            if previous.status != path.status
                || previous.usesInterfaceType(.wifi) != path.usesInterfaceType(.wifi)
                || previous.usesInterfaceType(.cellular) != path.usesInterfaceType(.cellular)
                || previous.availableInterfaces.map(\.name) != path.availableInterfaces.map(\.name) {
                onChange()
            }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}
