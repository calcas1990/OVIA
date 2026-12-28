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

    static func orderedForPutBack(_ apps: [AppRecord], aliases: [UUID: String] = [:]) -> [AppRecord] {
        var seen = Set<UUID>()
        let unique = apps.filter { seen.insert($0.id).inserted }
        var preferredRank: [String: Int] = [:]
        for (idx, key) in preferred.enumerated() {
            preferredRank[key] = idx
        }
        func displayName(_ app: AppRecord) -> String {
            aliases[app.id] ?? app.name
        }
        func tierAndRank(_ app: AppRecord) -> (Int, Int) {
            let isIWork = app.bundleID.hasPrefix("com.apple.iWork.") && app.path.hasPrefix("/Applications/")
            let isSystem = app.system || isIWork
            if isSystem, let rank = preferredRank[app.bundleID] {
                return (0, rank)
            }
            if isSystem {
                return (1, 0)
            }
            return (2, 0)
        }
        return unique.sorted { a, b in
            let ta = tierAndRank(a)
            let tb = tierAndRank(b)
            if ta.0 != tb.0 { return ta.0 < tb.0 }
            if ta.1 != tb.1 { return ta.1 < tb.1 }
            let order = displayName(a).localizedStandardCompare(displayName(b))
            return order == .orderedSame ? a.path < b.path : order == .orderedAscending
        }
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
