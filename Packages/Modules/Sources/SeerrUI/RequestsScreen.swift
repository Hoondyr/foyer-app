import Core
import SeerrCore
import SharedUI
import SwiftUI

/// Every request on the Seerr servers, filtered by status (Pending first), paged.
struct RequestsScreen: View {
    let instances: [ServiceInstance]

    @Environment(AppEnvironment.self) private var environment
    @AppStorage("seerr.requests.filter") private var savedFilter = SeerrRequestFilter.pending.rawValue
    @AppStorage("seerr.requests.sort") private var savedSort = SeerrRequestSort.added.rawValue
    @State private var model: SeerrRequestsModel?
    @State private var loadedFor: [InstanceLoadKey]?
    @Environment(\.homePush) private var push

    private var filter: SeerrRequestFilter { SeerrRequestFilter(rawValue: savedFilter) ?? .pending }
    private var sort: SeerrRequestSort { SeerrRequestSort(rawValue: savedSort) ?? .added }

    var body: some View {
        Group {
            if let model {
                LoadableView(model.state, isEmpty: \.isEmpty, emptyTitle: emptyTitle, emptySystemImage: "tray", retry: { await model.load() }) { rows in
                    List {
                        if !model.failures.isEmpty {
                            ServerFailuresBanner(failures: model.failures)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                        }
                        ForEach(rows) { row in
                            RequestRowView(row: row, model: model, showsServer: instances.count > 1, showsStatus: true) { id in
                                push(HomeRoute(card: SeerrModule.cardID, screen: SeerrModule.titleScreen(server: row.server.id, id: id)))
                            }
                        }
                        if model.canLoadMore {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .task(id: model.pageLoads) { await model.loadMore() }
                        }
                    }
                    .listStyle(.plain)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .refreshable { await model?.load() }
        .navigationTitle("Requests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { filterMenu }
        }
        .task(id: environment.seerrKey(instances)) {
            let key = environment.seerrKey(instances)
            guard loadedFor != key else { return }
            let fresh = SeerrRequestsModel(servers: environment.seerrServers(instances), filter: filter, sort: sort)
            model = fresh
            loadedFor = key
            await fresh.load()
        }
    }

    private var emptyTitle: String { filter == .pending ? "No Pending Requests" : "No Requests" }

    private var filterMenu: some View {
        Menu("Sort and Filter", systemImage: filter == .pending ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
            Picker("Show", selection: Binding(get: { filter }, set: { new in
                savedFilter = new.rawValue
                Task { await model?.setFilter(new) }
            })) {
                ForEach(SeerrRequestFilter.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Sort By", selection: Binding(get: { sort }, set: { new in
                savedSort = new.rawValue
                Task { await model?.setSort(new) }
            })) {
                ForEach(SeerrRequestSort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
    }
}

