import AppKit
import Combine

@MainActor
final class ApplicationIndex: ObservableObject {
    @Published private(set) var records: [UUID: AppRecord] = [:]
    @Published private(set) var ready = false
    @Published private(set) var errorMessage: String?
    private var searchIndex = SearchIndex(records: [])
    private let queue = DispatchQueue(label: "OVIA.ApplicationIndex", qos: .userInitiated)
    private let storage: CatalogStorage
    private let events = ApplicationEvents()
    private var notifications = Set<AnyCancellable>()
    private var pendingChanges = Set<String>()
    private var debounce: Task<Void, Never>?
    private var roots: [URL] = []

    init(directory: URL) {
        storage = CatalogStorage(directory: directory)
    }

    func start(roots: [URL]) {
        self.roots = roots
        if notifications.isEmpty {
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
                NSWorkspace.shared.notificationCenter.publisher(for: name)
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.rescan() }
                    .store(in: &notifications)
            }
        }
        rescan()
    }

    func rescan() {
        debounce?.cancel()
        pendingChanges.removeAll()
        events.stop()
        submit(.scan(roots: AppDiscovery.defaults + roots))
    }

    func add(urls: [URL], completion: @escaping ([UUID]) -> Void) {
        submit(.add(urls), completion: completion)
    }

    func restore(_ id: UUID) { submit(.restore(id)) }
    func clearCache() { IconCache.shared.clear() }
    func refresh(_ id: UUID) { submit(.refresh(id)) }

    func search(_ query: String, aliases: [UUID: String], includeOffline: Bool = false) -> [UUID] {
        let hits = searchIndex.find(query, aliases: aliases)
        return includeOffline ? hits : hits.filter { records[$0]?.available == true }
    }

    func launch(_ id: UUID, failure: @escaping (String) -> Void) {
        guard let record = records[id], record.available else {
            failure(tr("Application unavailable"))
            return
        }
        let url = URL(fileURLWithPath: record.path, isDirectory: true)
        Task {
            let valid = await Task.detached(priority: .userInitiated) {
                AppDiscovery.read(url)?.bundleID == record.bundleID
            }.value
            guard valid else {
                refresh(id)
                failure(tr("Application unavailable"))
                return
            }
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } catch {
                refresh(id)
                failure(tr("Unable to open the app. Check its location and permissions."))
            }
        }
    }

    private func submit(_ request: CatalogStorage.Request, completion: (([UUID]) -> Void)? = nil) {
        queue.async { [weak self, storage] in
            do {
                if let cached = try storage.open() {
                    DispatchQueue.main.async { [weak self] in self?.publish(cached) }
                }
                let result = try storage.process(request)
                DispatchQueue.main.async { [weak self] in
                    if let result { self?.publish(result) }
                    if case .scan = request { self?.ready = true }
                    completion?(result?.added ?? [])
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.errorMessage = tr("Cannot read or write the application index. Check storage and backups.")
                    completion?([])
                }
            }
        }
    }

    private func publish(_ result: CatalogStorage.Result) {
        searchIndex = result.search
        if records != result.records { records = result.records }
        let observing = events.watch(result.watch) { [weak self] paths in
            guard let self else { return }
            guard let paths else { self.rescan(); return }
            self.pendingChanges.formUnion(paths)
            self.debounce?.cancel()
            self.debounce = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard let self else { return }
                self.submit(.changes(Array(self.pendingChanges)))
                self.pendingChanges.removeAll()
            }
        }
        let issue = observing ? nil : tr("Directory monitoring unavailable. Refresh manually.")
        if errorMessage != issue { errorMessage = issue }
    }
}
