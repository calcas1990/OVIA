import Foundation

/// Logical pages keep the system section separate at every display capacity.
enum InitialLayout {
    private static let preferred = [
        "AppStore", "Safari", "mail", "AddressBook", "iCal", "reminders", "Notes",
        "FaceTime", "MobileSMS", "Maps", "findmy", "PhotoBooth", "Photos", "Music",
        "podcasts", "TV", "VoiceMemos", "iWork.Keynote", "iWork.Numbers", "iWork.Pages", "weather",
        "news", "stocks", "iBooksX", "clock", "calculator", "freeform", "Home",
        "siri.launcher", "ScreenContinuity", "Passwords", "systempreferences",
        "mobilephone", "journal", "GenerativePlaygroundApp"
    ].map { "com.apple." + $0 }

    static func precedes(_ a: AppRecord, _ b: AppRecord) -> Bool {
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.path < b.path : order == .orderedAscending
    }

    static func isSystemApp(_ app: AppRecord) -> Bool {
        let isIWork = app.bundleID.hasPrefix("com.apple.iWork.") && app.path.hasPrefix("/Applications/")
        return app.system || isIWork
    }

    static func partitionedForPutBack(_ apps: [AppRecord], aliases: [UUID: String] = [:]) -> (system: [AppRecord], thirdParty: [AppRecord]) {
        var seen = Set<UUID>()
        let unique = apps.filter { seen.insert($0.id).inserted }
        var preferredRank: [String: Int] = [:]
        for (idx, key) in preferred.enumerated() {
            preferredRank[key] = idx
        }
        func displayName(_ app: AppRecord) -> String {
            aliases[app.id] ?? app.name
        }
        let systemApps = unique.filter(isSystemApp).sorted { a, b in
            let ra = preferredRank[a.bundleID]
            let rb = preferredRank[b.bundleID]
            switch (ra, rb) {
            case let (la?, lb?): return la < lb
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                let order = displayName(a).localizedStandardCompare(displayName(b))
                return order == .orderedSame ? a.path < b.path : order == .orderedAscending
            }
        }
        let thirdPartyApps = unique.filter { !isSystemApp($0) }.sorted { a, b in
            let order = displayName(a).localizedStandardCompare(displayName(b))
            return order == .orderedSame ? a.path < b.path : order == .orderedAscending
        }
        return (systemApps, thirdPartyApps)
    }

    static func orderedForPutBack(_ apps: [AppRecord], aliases: [UUID: String] = [:]) -> [AppRecord] {
        let split = partitionedForPutBack(apps, aliases: aliases)
        return split.system + split.thirdParty
    }

    static func pages(for sortedApps: [AppRecord]) -> [[Tile]] {
        var primary: [String: Tile] = [:]
        var singleGame: Tile?
        var tools: [UUID] = [], remaining: [Tile] = []
        let games = sortedApps.filter { app in
            guard let category = app.category else { return false }
            return category == "public.app-category.games" ||
                (category.hasPrefix("public.app-category.") && category.hasSuffix("-games"))
        }.map(\.id)
        let grouped = games.count > 1 ? Set(games) : []
        for app in sortedApps where !grouped.contains(app.id) {
            let key = app.bundleID
            let isIWork = key.hasPrefix("com.apple.iWork.") && app.path.hasPrefix("/Applications/")
            if (app.system || isIWork), preferred.contains(key), primary[key] == nil {
                primary[key] = Tile(id: app.id)
            } else if games.first == app.id && app.system {
                singleGame = Tile(id: app.id)
            } else if app.system {
                tools.append(app.id)
            } else {
                remaining.append(Tile(id: app.id))
            }
        }

        var home = preferred.compactMap { primary[$0] }
        if let singleGame { home.append(singleGame) }
        if tools.count > 1 {
            home.append(Tile(id: UUID(), name: tr("Other"), children: tools))
        } else if let only = tools.first {
            home.append(Tile(id: only))
        }
        if !grouped.isEmpty { home.append(Tile(id: UUID(), name: tr("Games"), children: games)) }
        return [home, remaining].filter { !$0.isEmpty }
    }
}
