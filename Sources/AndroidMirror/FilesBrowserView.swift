import SwiftUI
import UniformTypeIdentifiers

enum FilesSortField: String, CaseIterable, Identifiable {
    case name = "Name"
    case kind = "Kind"
    case date = "Date"
    case size = "Size"
    var id: String { rawValue }
}

enum FilesViewMode: String {
    case icons = "Icons"
    case list = "List"
}

enum FilesBottomTab: String, CaseIterable, Identifiable {
    case recents = "Recents"
    case browse = "Browse"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .recents: return "clock.fill"
        case .browse: return "folder.fill"
        }
    }
}

struct FilesBrowserView: View {
    @ObservedObject var vm: PhoneViewModel
    var onOpenMedia: ((PhoneFile) -> Void)? = nil

    private let rootPath = "/storage/emulated/0"
    @State private var currentPath: String = "/storage/emulated/0"
    @State private var backStack: [String] = []
    @State private var forwardStack: [String] = []

    @State private var directoryItems: [PhoneDirectoryItem] = []
    @State private var directoryCache: [String: [PhoneDirectoryItem]] = [:]
    @State private var isLoadingDir = false
    @State private var searchQuery = ""

    @State private var viewMode: FilesViewMode = .icons
    @State private var sortField: FilesSortField = .name
    @State private var sortAscending: Bool = true
    @State private var bottomTab: FilesBottomTab = .browse

    @State private var isSelecting = false
    @State private var selectedIDs = Set<String>()

    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var renamingItem: PhoneDirectoryItem?
    @State private var renameText = ""
    @State private var pendingDeleteItems: [PhoneDirectoryItem] = []
    @State private var showDeleteConfirm = false
    @State private var isDropTargeted = false

    @Namespace private var bottomTabNS

    private var currentTitle: String {
        if isSelecting {
            let count = selectedIDs.count
            return count == 1 ? "1 Item" : "\(count) Items"
        }
        if bottomTab == .recents {
            return "Recents"
        }
        if currentPath == rootPath {
            return vm.selectedDevice?.displayName ?? "Phone Storage"
        }
        return (currentPath as NSString).lastPathComponent
    }

    private var baseItems: [PhoneDirectoryItem] {
        if bottomTab == .recents {
            return vm.phoneFiles.filter { !$0.isMedia }.map {
                PhoneDirectoryItem(
                    path: $0.remotePath,
                    name: $0.name,
                    isDirectory: false,
                    sizeBytes: $0.sizeBytes,
                    modifiedAt: $0.modifiedAt,
                    childCount: nil
                )
            }
        }
        return directoryItems
    }

    private var displayedItems: [PhoneDirectoryItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = q.isEmpty ? baseItems : baseItems.filter {
            $0.name.localizedCaseInsensitiveContains(q)
        }
        return filtered.sorted { lhs, rhs in
            let asc = sortAscending
            switch sortField {
            case .name:
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory
                }
                let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                return asc ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            case .kind:
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory == asc
                }
                let extCmp = lhs.fileExtension.localizedCaseInsensitiveCompare(rhs.fileExtension)
                if extCmp != .orderedSame {
                    return asc ? (extCmp == .orderedAscending) : (extCmp == .orderedDescending)
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .date:
                return asc ? (lhs.modifiedAt < rhs.modifiedAt) : (lhs.modifiedAt > rhs.modifiedAt)
            case .size:
                if lhs.isDirectory != rhs.isDirectory {
                    return !lhs.isDirectory
                }
                return asc ? (lhs.sizeBytes < rhs.sizeBytes) : (lhs.sizeBytes > rhs.sizeBytes)
            }
        }
    }

    var body: some View {
        ZStack {
            ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topNavigationBar
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                searchBar
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)

                if isLoadingDir && displayedItems.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Loading \(currentTitle)…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if displayedItems.isEmpty {
                    ContentUnavailableView(
                        searchQuery.isEmpty ? "Empty Folder" : "No Matching Items",
                        systemImage: "folder",
                        description: Text(searchQuery.isEmpty ? "Drop files here or click New Folder." : "Try a different search term.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        if viewMode == .icons {
                            iconsGridView
                        } else {
                            listView
                        }

                        VStack(spacing: 2) {
                            Text("\(displayedItems.count) \(displayedItems.count == 1 ? "item" : "items")")
                                .font(.callout.weight(.semibold))
                            Text("On \(vm.selectedDevice?.displayName ?? "Phone")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 16)
                        .padding(.bottom, 96)
                    }
                }
            }

            // Bottom Floating Liquid Glass Bar
            if isSelecting {
                selectActionDock
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            } else {
                bottomNavigationPill
                    .padding(.bottom, 16)
            }
        }
        .overlay {
            if isDropTargeted && bottomTab == .browse {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 38))
                                .foregroundStyle(Color.accentColor)
                            Text("Drop to Upload into \(currentTitle)")
                                .font(.headline)
                        }
                    }
                    .padding(14)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard bottomTab == .browse else { return false }
            for provider in providers {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else {
                        resolvedURL = nil
                    }
                    guard let resolvedURL else { return }
                    Task { @MainActor in
                        await uploadFileToCurrentFolder(resolvedURL)
                    }
                }
            }
            return true
        }
        .sheet(isPresented: $showNewFolderSheet) {
            FolderNameSheet(
                title: "New Folder",
                placeholder: "Folder name",
                confirmLabel: "Create",
                text: $newFolderName
            ) { name in
                await createNewFolder(name: name)
            }
        }
        .sheet(item: $renamingItem) { item in
            FolderNameSheet(
                title: item.isDirectory ? "Rename Folder" : "Rename File",
                placeholder: "New name",
                confirmLabel: "Rename",
                text: $renameText
            ) { newName in
                await performRename(item: item, newName: newName)
            }
        }
        .alert("Delete Selected?", isPresented: $showDeleteConfirm) {
            Button("Cancel", role: .cancel) {
                pendingDeleteItems = []
            }
            Button("Delete", role: .destructive) {
                let targets = pendingDeleteItems
                pendingDeleteItems = []
                Task { await performDelete(items: targets) }
            }
        } message: {
            Text(
                pendingDeleteItems.count == 1
                ? "Are you sure you want to delete \"\(pendingDeleteItems[0].name)\" from your phone?"
                : "Are you sure you want to delete \(pendingDeleteItems.count) items from your phone?"
            )
        }
        .onAppear {
            if directoryItems.isEmpty && vm.selectedDevice?.isReady == true {
                Task { await loadCurrentDirectory() }
            }
        }
        .blur(radius: vm.isFilesLocked ? 18 : 0)
        .allowsHitTesting(!vm.isFilesLocked)
        .simultaneousGesture(
            TapGesture().onEnded { vm.touchFilesActivity() }
        )
        .onHover { _ in vm.touchFilesActivity() }
        .onChange(of: currentPath) { _, _ in vm.touchFilesActivity() }
        .onChange(of: searchQuery) { _, _ in vm.touchFilesActivity() }

            if vm.isFilesLocked {
                PrivacyTouchIDLockOverlay(
                    title: "Files Locked",
                    isAuthenticating: vm.isAuthenticatingPrivacyLock,
                    errorMessage: vm.privacyLockError,
                    onUnlock: { vm.unlockFilesWithTouchID() }
                )
            }
        }
    }

    // MARK: - Top Navigation Bar

    private var topNavigationBar: some View {
        HStack {
            if isSelecting {
                Button(selectedIDs.count == displayedItems.count && !displayedItems.isEmpty ? "Deselect All" : "Select All") {
                    if selectedIDs.count == displayedItems.count {
                        selectedIDs.removeAll()
                    } else {
                        selectedIDs = Set(displayedItems.map(\.id))
                    }
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .glassEffect(.regular.interactive(), in: Capsule())
            } else {
                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        Button {
                            goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.callout.weight(.semibold))
                                .frame(width: 30, height: 30)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(backStack.isEmpty || bottomTab == .recents)
                        .opacity(backStack.isEmpty || bottomTab == .recents ? 0.35 : 1.0)

                        Button {
                            goForward()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.callout.weight(.semibold))
                                .frame(width: 30, height: 30)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(forwardStack.isEmpty || bottomTab == .recents)
                        .opacity(forwardStack.isEmpty || bottomTab == .recents ? 0.35 : 1.0)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .glassEffect(.regular, in: Capsule())
                }
            }

            Spacer()

            Text(currentTitle)
                .font(.title3.weight(.bold))
                .lineLimit(1)

            Spacer()

            if isSelecting {
                Button {
                    isSelecting = false
                    selectedIDs.removeAll()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.accentColor, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Done Selecting")
            } else {
                Menu {
                    Button {
                        isSelecting = true
                        selectedIDs.removeAll()
                    } label: {
                        Label("Select", systemImage: "checkmark.circle")
                    }

                    if bottomTab == .browse {
                        Button {
                            newFolderName = ""
                            showNewFolderSheet = true
                        } label: {
                            Label("New Folder", systemImage: "folder.badge.plus")
                        }
                    }

                    Button {
                        Task {
                            if bottomTab == .browse {
                                await loadCurrentDirectory()
                            } else {
                                await vm.loadPhoneFiles()
                            }
                        }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }

                    Divider()

                    Button {
                        viewMode = .icons
                    } label: {
                        Label("Icons", systemImage: viewMode == .icons ? "checkmark" : "square.grid.2x2")
                    }

                    Button {
                        viewMode = .list
                    } label: {
                        Label("List", systemImage: viewMode == .list ? "checkmark" : "list.bullet")
                    }

                    Divider()

                    ForEach(FilesSortField.allCases) { field in
                        Button {
                            if sortField == field {
                                sortAscending.toggle()
                            } else {
                                sortField = field
                                sortAscending = (field == .name || field == .kind)
                            }
                        } label: {
                            HStack {
                                Text(field.rawValue)
                                if sortField == field {
                                    Text(sortAscending ? "↑" : "↓")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.callout.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 34, height: 34)
                .glassEffect(.regular.interactive(), in: Circle())
                .help("View, Sort & Folder Actions")
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $searchQuery)
                .textFieldStyle(.plain)
            if !searchQuery.isEmpty {
                Button { searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.7), in: Capsule())
        .overlay(Capsule().strokeBorder(.separator.opacity(0.45), lineWidth: 1))
    }

    // MARK: - Icons & List Views

    private var iconsGridView: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 150), spacing: 18)], spacing: 20) {
            ForEach(displayedItems) { item in
                let isSelected = selectedIDs.contains(item.id)
                FileIconGridCell(
                    item: item,
                    thumbnail: vm.fileThumbnails[item.path],
                    isSelecting: isSelecting,
                    isSelected: isSelected,
                    onSingleTap: { handleSingleTap(item) },
                    onDoubleTap: { handleDoubleTap(item) },
                    onRename: {
                        renameText = item.name
                        renamingItem = item
                    },
                    onSave: {
                        if !item.isDirectory {
                            vm.saveFileToMac(item.asPhoneFile)
                        }
                    },
                    onDelete: {
                        pendingDeleteItems = [item]
                        showDeleteConfirm = true
                    }
                )
                .onDrag {
                    if item.isDirectory {
                        return NSItemProvider()
                    }
                    return vm.makeDragItemProvider(for: item.asPhoneFile)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    private var listView: some View {
        LazyVStack(spacing: 0) {
            ForEach(displayedItems) { item in
                let isSelected = selectedIDs.contains(item.id)
                HStack(spacing: 12) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    }

                    if item.isDirectory {
                        Image(systemName: "folder.fill")
                            .font(.title2)
                            .foregroundStyle(Color(red: 0.25, green: 0.68, blue: 0.98))
                            .frame(width: 32)
                    } else if let thumb = vm.fileThumbnails[item.path] {
                        Image(nsImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 32, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        Image(systemName: "doc.fill")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                            .frame(width: 32)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        Text(item.formattedSize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text(item.modifiedAt, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if item.isDirectory && !isSelecting {
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .background(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    handleDoubleTap(item)
                }
                .onTapGesture {
                    handleSingleTap(item)
                }
                .onDrag {
                    if item.isDirectory { return NSItemProvider() }
                    return vm.makeDragItemProvider(for: item.asPhoneFile)
                }
                .contextMenu {
                    if item.isDirectory {
                        Button("Open Folder") { navigateTo(item.path) }
                    } else {
                        Button("Save to Mac Downloads") { vm.saveFileToMac(item.asPhoneFile) }
                    }
                    Button("Rename…") {
                        renameText = item.name
                        renamingItem = item
                    }
                    Divider()
                    Button("Delete", role: .destructive) {
                        pendingDeleteItems = [item]
                        showDeleteConfirm = true
                    }
                }

                Divider()
                    .padding(.leading, 64)
            }
        }
    }

    // MARK: - Bottom Floating Bars

    private var bottomNavigationPill: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(FilesBottomTab.allCases) { tab in
                    let isSelected = bottomTab == tab
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            bottomTab = tab
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 15, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 7)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                                .matchedGeometryEffect(id: "FilesBottomTab", in: bottomTabNS)
                        }
                    }
                }
            }
            .padding(4)
            .glassEffect(.regular, in: Capsule())
        }
    }

    private var selectActionDock: some View {
        HStack {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 14) {
                    Button {
                        let chosen = displayedItems.filter { selectedIDs.contains($0.id) && !$0.isDirectory }.map(\.asPhoneFile)
                        vm.saveSelectedFilesToMac(chosen)
                        isSelecting = false
                        selectedIDs.removeAll()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.title3)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedIDs.isEmpty)
                    .help("Save Selected to Mac Downloads")

                    Button {
                        newFolderName = ""
                        showNewFolderSheet = true
                    } label: {
                        Image(systemName: "folder")
                            .font(.title3)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("New Folder")

                    Button {
                        let chosen = displayedItems.filter { selectedIDs.contains($0.id) }
                        if !chosen.isEmpty {
                            pendingDeleteItems = chosen
                            showDeleteConfirm = true
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.title3)
                            .foregroundStyle(.red)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedIDs.isEmpty)
                    .help("Delete Selected")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: Capsule())
            }

            Spacer()

            Button {
                Task { await loadCurrentDirectory() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
        }
    }

    // MARK: - Actions

    private func handleSingleTap(_ item: PhoneDirectoryItem) {
        if isSelecting {
            if selectedIDs.contains(item.id) {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
        } else {
            selectedIDs = [item.id]
        }
    }

    private func handleDoubleTap(_ item: PhoneDirectoryItem) {
        if item.isDirectory {
            selectedIDs.removeAll()
            navigateTo(item.path)
            return
        }
        let file = item.asPhoneFile
        if file.isMedia, let onOpenMedia {
            onOpenMedia(file)
        } else {
            Task {
                do {
                    vm.statusMessage = "Opening \(file.name)…"
                    let localURL = try await vm.loadLocalMediaURL(for: file)
                    NSWorkspace.shared.open(localURL)
                } catch {
                    vm.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func navigateTo(_ path: String) {
        backStack.append(currentPath)
        forwardStack.removeAll()
        currentPath = path
        if let cached = directoryCache[path] {
            directoryItems = cached
        }
        Task { await loadCurrentDirectory() }
    }

    private func goBack() {
        guard let prev = backStack.popLast() else { return }
        forwardStack.append(currentPath)
        currentPath = prev
        if let cached = directoryCache[prev] {
            directoryItems = cached
        }
        Task { await loadCurrentDirectory() }
    }

    private func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(currentPath)
        currentPath = next
        if let cached = directoryCache[next] {
            directoryItems = cached
        }
        Task { await loadCurrentDirectory() }
    }

    private func loadCurrentDirectory() async {
        guard let dev = vm.selectedDevice, dev.isReady else { return }
        let targetPath = currentPath
        if directoryCache[targetPath] == nil {
            isLoadingDir = true
        }
        defer { isLoadingDir = false }
        do {
            let items = try await vm.service.listDirectory(serial: dev.serial, path: targetPath)
            directoryCache[targetPath] = items
            if currentPath == targetPath {
                self.directoryItems = items
            }
        } catch {
            vm.errorMessage = error.localizedDescription
        }
    }

    private func createNewFolder(name: String) async {
        guard let dev = vm.selectedDevice, dev.isReady else { return }
        do {
            try await vm.service.createFolder(serial: dev.serial, parentPath: currentPath, name: name)
            vm.statusMessage = "Created folder \"\(name)\""
            await loadCurrentDirectory()
        } catch {
            vm.errorMessage = error.localizedDescription
        }
    }

    private func performRename(item: PhoneDirectoryItem, newName: String) async {
        guard let dev = vm.selectedDevice, dev.isReady else { return }
        do {
            try await vm.service.renameItem(serial: dev.serial, path: item.path, newName: newName)
            vm.statusMessage = "Renamed to \"\(newName)\""
            await loadCurrentDirectory()
        } catch {
            vm.errorMessage = error.localizedDescription
        }
    }

    private func performDelete(items: [PhoneDirectoryItem]) async {
        guard let dev = vm.selectedDevice, dev.isReady else { return }
        do {
            try await vm.service.deleteItems(serial: dev.serial, paths: items.map(\.path))
            isSelecting = false
            selectedIDs.removeAll()
            vm.statusMessage = "Deleted \(items.count) item(s)"
            await loadCurrentDirectory()
        } catch {
            vm.errorMessage = error.localizedDescription
        }
    }

    private func uploadFileToCurrentFolder(_ localURL: URL) async {
        guard let dev = vm.selectedDevice, dev.isReady else { return }
        do {
            let msg = try await vm.service.pushFile(serial: dev.serial, localURL: localURL, toDirectory: currentPath)
            vm.statusMessage = msg
            await loadCurrentDirectory()
        } catch {
            vm.errorMessage = error.localizedDescription
        }
    }
}

private struct FileIconGridCell: View {
    let item: PhoneDirectoryItem
    let thumbnail: NSImage?
    let isSelecting: Bool
    let isSelected: Bool
    let onSingleTap: () -> Void
    let onDoubleTap: () -> Void
    let onRename: () -> Void
    let onSave: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected || isHovered ? Color.primary.opacity(0.08) : Color.clear)
                    .frame(width: 92, height: 84)

                if item.isDirectory {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 62, weight: .regular))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(red: 0.42, green: 0.80, blue: 1.0), Color(red: 0.16, green: 0.56, blue: 0.96)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 92, height: 84)
                } else if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(.bottom, 6)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .frame(width: 64, height: 74)
                        .overlay {
                            VStack(spacing: 4) {
                                Image(systemName: "doc.fill")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                if !item.fileExtension.isEmpty {
                                    Text(item.fileExtension.uppercased())
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(.separator.opacity(0.5), lineWidth: 1)
                        )
                        .padding(.bottom, 4)
                }

                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).opacity(isSelected ? 1 : 0))
                        .padding(.bottom, 8)
                }
            }

            VStack(spacing: 1) {
                Text(item.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(isSelected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                Text(item.formattedSize)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            onDoubleTap()
        }
        .onTapGesture {
            onSingleTap()
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            if item.isDirectory {
                Button("Open Folder", action: onDoubleTap)
            } else {
                Button("Open", action: onDoubleTap)
                Button("Save to Mac Downloads", action: onSave)
            }
            Button("Rename…", action: onRename)
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

private struct FolderNameSheet: View {
    let title: String
    let placeholder: String
    let confirmLabel: String
    @Binding var text: String
    let onConfirm: (String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)

            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    submit()
                }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Button(confirmLabel) { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 340)
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isWorking else { return }
        isWorking = true
        Task {
            await onConfirm(trimmed)
            isWorking = false
            dismiss()
        }
    }
}
