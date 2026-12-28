import Foundation

struct SearchIndex {
    private struct Terms {
        let literal: String
        let phonetic: String
        let initials: String

        init(_ value: String) {
            literal = normalize(value)
            let latin = value.unicodeScalars.allSatisfy(\.isASCII) ? value : value.applyingTransform(.toLatin, reverse: false) ?? value
            phonetic = normalize(latin)
            initials = normalize(latin.components(separatedBy: .alphanumerics.inverted).compactMap { $0.first.map(String.init) }.joined())
        }

        func rank(_ query: String) -> Int? {
            if literal == query { return 0 }
            if literal.hasPrefix(query) { return 1 }
            if literal.contains(query) { return 2 }
            if phonetic.hasPrefix(query) || initials.hasPrefix(query) { return 3 }
            if phonetic.contains(query) || initials.contains(query) { return 4 }
            guard query.count >= 2 else { return nil }
            var cursor = literal.makeIterator()
            return query.allSatisfy { target in
                while let next = cursor.next() {
                    if target == next { return true }
                }
                return false
            } ? 5 : nil
        }
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }

    private var ordered: [(id: UUID, names: [Terms])]
    private var cachedAliases: [UUID: String] = [:]
    private var aliasTerms: [UUID: Terms] = [:]

    init(records: [AppRecord]) {
        ordered = records.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }.map { app in
            var names = app.alternateNames
            names.append(app.name)
            names.append(URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent)
            return (app.id, Set(names).map(Terms.init))
        }
    }

    mutating func find(_ query: String, aliases: [UUID: String]) -> [UUID] {
        let needle = Self.normalize(query)
        guard !needle.isEmpty else { return ordered.map(\.id) }
        if cachedAliases != aliases {
            aliasTerms = aliases.mapValues(Terms.init)
            cachedAliases = aliases
        }
        var groups = [[UUID]](repeating: [], count: 6)
        for app in ordered {
            var rank = aliasTerms[app.id]?.rank(needle) ?? groups.count
            for name in app.names where rank > 0 {
                if let score = name.rank(needle) { rank = min(rank, score) }
            }
            if rank < groups.count { groups[rank].append(app.id) }
        }
        return groups.flatMap { $0 }
    }
}
