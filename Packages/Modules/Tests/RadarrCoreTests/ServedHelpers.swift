import Core
import Foundation
import LibraryManagerCore
@testable import RadarrCore

let mainServer = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, name: "Radarr")
let otherServer = ServerTag(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!, name: "Radarr 4K")

/// An item id on a server; the main one unless another is named.
func sid(_ item: Int, on server: ServerTag = mainServer) -> ServedID {
    ServedID(server: server.id, item: item)
}

extension MovieLibraryModel {
    /// A library with only the one server, as most tests need.
    convenience init(client: any RadarrServicing) {
        self.init(servers: [ServerClient(tag: mainServer, client: client)])
    }
}
