import SwiftUI

extension LauncherView {
    @ViewBuilder func tileMenu(_ tile:Tile) -> some View {
        let ids = s.selection.contains(tile.id) ? s.selection : [tile.id]
        let apps = Set(s.layout.appIDs)
        let selected = ids.flatMap { id in
            s.layout.pages.joined().first { $0.id == id && $0.isFolder }?.children ?? [id]
        }
        if tile.isFolder {
            Button(tr("Open")) { s.folder = tile.id }
            Button(tr("Rename"), icon: .edit) {
                if let name = host.ask(tr("Folder name"),value:tile.name), !name.isEmpty { rename(tile.id,name) }
            }.disabled(s.layout.locked)
        } else if let record = index.records[tile.id] {
            Button(tr("Open")) { if s.editing { index.launch(tile.id) { s.issue = $0 } } else { s.open(tile.id) } }
                .disabled(!record.available)
            Button(tr("Show in Finder"), icon: .show) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:record.path)]) }
                .disabled(!record.available)
            Button(tr("Get Info"), icon: .about) { host.inform([record.name,record.version,record.bundleID,record.path].joined(separator:"\n")) }
            Button(tr("Display Name"), icon: .edit) {
                if let value = host.ask(tr("Display Name"),value:s.title(tile.id)) {
                    let alias = value.isEmpty || value == record.name ? nil : value
                    if s.editing { s.state.draft?.aliases[tile.id] = alias } else { s.state.aliases[tile.id] = alias }
                }
            }
            Button(tr("Refresh Icon"), icon: .refresh) { index.refresh(tile.id) }
        }
        Divider()
        if !s.editing {
            if !s.quick {
                Button(tr("Add to Favorites")) {
                    let existing = Set(s.state.panel.appIDs)
                    s.state.panel.move(selected.filter { !existing.contains($0) },to:.end(0))
                }.disabled(s.state.panel.locked || Set(selected).isSubset(of:Set(s.state.panel.appIDs)))
            }
            Menu(tr("Add to Preset")) {
                ForEach(s.state.presets) { layout in
                    Button(s.state.displayName(for: layout)) {
                        if let i = s.state.presets.firstIndex(where:{ $0.id == layout.id }) {
                            let existing = Set(layout.appIDs)
                            s.state.presets[i].move(selected.filter { !existing.contains($0) },to:.end(layout.pages.count-1))
                        }
                    }.disabled(layout.locked || Set(selected).isSubset(of:Set(layout.appIDs)))
                }
            }
        }
        if !s.quick {
            Menu(tr("Move to Page")) {
                ForEach(s.layout.pages.indices,id:\.self) { i in
                    Button(String(format: tr("Page %d"), i + 1)) { s.move(ids,to:.end(i)) }
                }
                Button(tr("New Page"), icon: .add) { s.move(ids,to:.end(s.layout.pages.count)) }
            }.disabled(s.layout.locked)
            let folders = s.layout.pages.joined().filter { $0.isFolder }
            if !tile.isFolder && !folders.isEmpty {
                Menu(tr("Move to Folder")) {
                    ForEach(folders) { t in Button(t.name) { s.move(ids,to:.inside(t.id,t.children.count)) } }
                }.disabled(s.layout.locked)
            }
            Button(tr("Hide"), icon: .hide) {
                s.change { layout in layout.remove(ids); layout.hidden.formUnion(selected) }
            }.disabled(s.layout.locked)
        }
        Button(tr("Remove from Layout")) {
            s.change { $0.remove(ids) }
        }.disabled(s.layout.locked || apps.isDisjoint(with:selected))
        if !tile.isFolder, let record = index.records[tile.id], s.isCustomApp(record) {
            Divider()
            Button(tr("Remove from Custom Apps"), icon: .delete) {
                s.removeCustomApp(id: record.id)
            }
        }
    }
}
