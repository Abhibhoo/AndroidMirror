import SwiftUI
import UniformTypeIdentifiers
import AVKit
import CoreImage.CIFilterBuiltins

enum SidebarSection: String, CaseIterable, Identifiable {
    case apps = "Apps"
    case photos = "Photos"
    case files = "Files"
    case notifications = "Notifications"
    case phone = "Calls & Contacts"
    case continuity = "Continuity"
    case services = "Services"
    case deviceInfo = "Device Info"
    case settings = "Options"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .apps: return "square.grid.2x2"
        case .photos: return "photo.on.rectangle.angled"
        case .files: return "folder"
        case .notifications: return "bell.badge"
        case .phone: return "phone"
        case .continuity: return "camera.viewfinder"
        case .services: return "slider.horizontal.3"
        case .deviceInfo: return "iphone.gen3"
        case .settings: return "gearshape"
        }
    }
}

enum PhoneSubTab: String, CaseIterable, Identifiable {
    case recents = "Recents"
    case contacts = "Contacts"
    case keypad = "Keypad"
    var id: String { rawValue }
}

enum FileFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case photos = "Photos & Videos"
    case docs = "Downloads & Docs"
    var id: String { rawValue }
}

struct ContentView: View {
    @ObservedObject var vm: PhoneViewModel
    @State private var selectedSection: SidebarSection? = .apps
    @State private var isSidebarCollapsed = false
    @State private var phoneSubTab: PhoneSubTab = .recents
    @State private var isSelectingPhotos = false
    @State private var selectedPhotoIDs = Set<String>()
    @State private var viewingMedia: PhoneFile?
    @State private var isDropTargeted = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            collapsibleSidebar
                .frame(width: isSidebarCollapsed ? 66 : 228)
                .background(.ultraThinMaterial)

            Divider()

            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        isSidebarCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(isSidebarCollapsed ? "Expand Sidebar" : "Collapse Sidebar")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                let readyDevices = vm.devices.filter(\.isReady)
                if readyDevices.count > 1 {
                    Menu {
                        ForEach(readyDevices) { dev in
                            Button {
                                Task { await vm.selectDevice(serial: dev.serial) }
                            } label: {
                                HStack {
                                    Text(dev.displayName)
                                    if dev.serial == vm.selectedSerial {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label(vm.selectedDevice?.displayName ?? "Devices", systemImage: "iphone.gen3")
                    }
                    .help("Switch Connected Phone")
                }

                Button {
                    vm.showConnectSheet = true
                } label: {
                    Label("Connect", systemImage: "wifi")
                }
                .help("Connect or Pair Phone (⌘K)")

                Button {
                    Task { await vm.refreshDevices(loadAppsIfReady: true) }
                } label: {
                    if vm.isLoadingDevices {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .help("Refresh Devices (⌘R)")

                Button {
                    vm.mirrorPhoneScreen()
                } label: {
                    Label("Mirror Phone", systemImage: "play.display")
                }
                .buttonStyle(.glassProminent)
                .disabled(vm.selectedDevice?.isReady != true)
                .help("Mirror Phone Screen (⌘M)")
            }
        }
        .frame(minWidth: 900, minHeight: 640)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(Color.accentColor)
                            Text("Drop to Send to \(vm.selectedDevice?.displayName ?? "Phone")")
                                .font(.title3.weight(.semibold))
                        }
                    }
                    .padding(16)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            for provider in providers {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else if let str = item as? String {
                        resolvedURL = URL(string: str)
                    } else {
                        resolvedURL = nil
                    }
                    guard let resolvedURL else { return }
                    Task { @MainActor in
                        vm.handleDroppedLocalFiles([resolvedURL])
                    }
                }
            }
            return true
        }
        .overlay {
            if let viewing = viewingMedia {
                QuickLookMediaOverlay(
                    vm: vm,
                    initialFile: viewing,
                    allMedia: vm.phoneFiles.filter { $0.isMedia },
                    onDismiss: {
                        withAnimation(.snappy(duration: 0.2)) {
                            viewingMedia = nil
                        }
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .sheet(isPresented: $vm.showConnectSheet) {
            ConnectSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showPasscodeEnrollSheet) {
            PasscodeEnrollmentSheet(vm: vm)
        }
        .onAppear {
            if !vm.hasCompletedInitialSetup {
                selectedSection = .settings
            }
        }
        .onChange(of: vm.hasCompletedInitialSetup) { _, completed in
            if completed && selectedSection == .settings {
                selectedSection = .apps
            }
        }
    }

    // MARK: - Sidebar (Functional Layer — Collapses to Icon Rail)

    private var collapsibleSidebar: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: isSidebarCollapsed ? .center : .leading, spacing: 6) {
                deviceSummaryRow
                    .padding(.horizontal, isSidebarCollapsed ? 0 : 8)
                    .padding(.top, 8)
                    .padding(.bottom, 8)

                sidebarGroup(title: "Phone", sections: [.apps, .photos, .files, .notifications, .phone])

                sidebarGroup(title: "Continuity", sections: [.continuity, .services])

                sidebarGroup(title: nil, sections: [.deviceInfo, .settings])

                if !isSidebarCollapsed && !vm.activeSessions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Active Windows")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 10)

                        ForEach(vm.activeSessions) { session in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(.green)
                                    .frame(width: 7, height: 7)
                                Text(session.title)
                                    .font(.callout)
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    vm.closeSession(session)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .padding(.horizontal, isSidebarCollapsed ? 8 : 10)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func sidebarGroup(title: String?, sections: [SidebarSection]) -> some View {
        VStack(alignment: isSidebarCollapsed ? .center : .leading, spacing: 3) {
            if let title, !isSidebarCollapsed {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
            } else if isSidebarCollapsed && title != nil {
                Divider()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }

            ForEach(sections) { section in
                let isSelected = (selectedSection ?? .apps) == section
                Button {
                    selectedSection = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.symbol)
                            .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.accentColor : .primary)
                            .frame(width: 22, height: 22)

                        if !isSidebarCollapsed {
                            Text(section.rawValue)
                                .font(.callout.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                    .padding(.horizontal, isSidebarCollapsed ? 10 : 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: isSidebarCollapsed ? 44 : .infinity, alignment: isSidebarCollapsed ? .center : .leading)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(section.rawValue)
            }
        }
    }

    private var deviceSummaryRow: some View {
        Button {
            selectedSection = .deviceInfo
        } label: {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "iphone.gen3")
                        .font(.title2)
                        .foregroundStyle(vm.selectedDevice?.isReady == true ? Color.accentColor : .secondary)
                        .frame(width: 34, height: 34)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    if isSidebarCollapsed {
                        Circle()
                            .fill(vm.selectedDevice?.isReady == true ? .green : .orange)
                            .frame(width: 8, height: 8)
                            .offset(x: 2, y: 2)
                    }
                }

                if !isSidebarCollapsed {
                    VStack(alignment: .leading, spacing: 2) {
                        if let device = vm.selectedDevice {
                            Text(device.displayName)
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(device.isReady ? .green : .orange)
                                    .frame(width: 6, height: 6)
                                if !device.androidVersion.isEmpty {
                                    Text("Android \(device.androidVersion)")
                                }
                                if let battery = device.batteryLevel {
                                    Text("• \(battery)%")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        } else {
                            Text("No Device")
                                .font(.callout.weight(.semibold))
                            Text("Not connected")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, isSidebarCollapsed ? 0 : 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selectedSection == .deviceInfo ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(vm.selectedDevice?.displayName ?? "No Device")
    }

    // MARK: - Detail Content (Content Layer — clean standard surfaces, zero glass on content)

    private var detailContent: some View {
        VStack(spacing: 0) {
            Group {
                switch selectedSection ?? .apps {
                case .apps:
                    IPadAppsGridView(vm: vm)
                case .photos:
                    ZStack {
                        photosView
                            .blur(radius: vm.isPhotosLocked ? 18 : 0)
                            .allowsHitTesting(!vm.isPhotosLocked)
                            .simultaneousGesture(
                                TapGesture().onEnded { vm.touchPhotosActivity() }
                            )
                            .onHover { _ in vm.touchPhotosActivity() }
                            .onChange(of: viewingMedia) { _, _ in vm.touchPhotosActivity() }
                            .onChange(of: selectedPhotoIDs) { _, _ in vm.touchPhotosActivity() }

                        if vm.isPhotosLocked {
                            PrivacyTouchIDLockOverlay(
                                title: "Photos Locked",
                                isAuthenticating: vm.isAuthenticatingPrivacyLock,
                                errorMessage: vm.privacyLockError,
                                onUnlock: { vm.unlockPhotosWithTouchID() }
                            )
                        }
                    }
                case .files:
                    FilesBrowserView(vm: vm) { mediaFile in
                        withAnimation(.snappy(duration: 0.2)) {
                            viewingMedia = mediaFile
                        }
                    }
                case .notifications:
                    notificationsView
                case .phone:
                    RefinedPhoneDialerView(vm: vm)
                case .continuity:
                    continuityView
                case .services:
                    servicesView
                case .deviceInfo:
                    DeviceInfoView(vm: vm)
                case .settings:
                    OptionsView(vm: vm)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(selectedSection?.rawValue ?? "Android Mirror")
    }

    private func statusStrip(text: String, isError: Bool, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text)
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background((isError ? Color.red : Color.green).opacity(0.09))
    }

    // MARK: - Apps

    private var appsView: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search apps on your phone", text: $vm.searchText)
                            .textFieldStyle(.plain)
                        if !vm.searchText.isEmpty {
                            Button { vm.searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 1))

                    Toggle("Open in Mac Window", isOn: $vm.mirrorOptions.openAppsInOwnWindow)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.callout)

                    Button {
                        Task { await vm.loadApps() }
                    } label: {
                        if vm.isLoadingApps {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Reload", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(vm.selectedDevice?.isReady != true || vm.isLoadingApps)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

                Divider()

                if vm.isLoadingApps && vm.apps.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Loading apps from your phone…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if vm.filteredApps.isEmpty {
                    ContentUnavailableView(
                        vm.apps.isEmpty ? "No Apps Loaded" : "No Matching Apps",
                        systemImage: "square.grid.2x2",
                        description: Text(vm.apps.isEmpty ? "Connect your phone and click Reload." : "Try a different search term.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 142, maximum: 180), spacing: 14)], spacing: 14) {
                            ForEach(vm.filteredApps) { app in
                                AppTile(
                                    app: app,
                                    icon: vm.appIcons[app.packageName],
                                    isPinned: vm.isPinned(app),
                                    onLaunch: { vm.openApp(app) },
                                    onLaunchWindow: { vm.openApp(app, forceOwnWindow: true) },
                                    onLaunchPhone: { vm.openApp(app, forceOwnWindow: false) },
                                    onTogglePin: { vm.togglePin(app) }
                                )
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                        .padding(.bottom, vm.pinnedApps.isEmpty ? 20 : 88)
                    }
                }
            }

            if !vm.pinnedApps.isEmpty {
                floatingPinnedDock
                    .padding(.bottom, 14)
            }
        }
    }

    private var floatingPinnedDock: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(vm.pinnedApps) { app in
                        Button {
                            vm.openApp(app)
                        } label: {
                            HStack(spacing: 7) {
                                AppAvatar(app: app, icon: vm.appIcons[app.packageName], size: 24)
                                Text(app.name)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: Capsule())
                        .contextMenu {
                            Button("Open in Mac Window") { vm.openApp(app, forceOwnWindow: true) }
                            Button("Open on Phone") { vm.openApp(app, forceOwnWindow: false) }
                            Divider()
                            Button("Unpin") { vm.togglePin(app) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .glassEffect(.regular, in: Capsule())
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Photos (Apple Photos "All Photos" Square Grid)

    private var photosView: some View {
        let mediaItems = vm.phoneFiles.filter { $0.isMedia }

        return VStack(spacing: 0) {
            HStack {
                Button {
                    Task { await vm.loadPhoneFiles() }
                } label: {
                    if vm.isLoadingFiles {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(vm.selectedDevice?.isReady != true || vm.isLoadingFiles)
                .help("Refresh Photos")

                Spacer()

                Text("All Photos")
                    .font(.headline.weight(.semibold))

                Spacer()

                HStack(spacing: 12) {
                    if isSelectingPhotos && !selectedPhotoIDs.isEmpty {
                        Button("Save (\(selectedPhotoIDs.count))") {
                            let chosen = mediaItems.filter { selectedPhotoIDs.contains($0.id) }
                            vm.saveSelectedFilesToMac(chosen)
                            isSelectingPhotos = false
                            selectedPhotoIDs.removeAll()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Button(isSelectingPhotos ? "Cancel" : "Select") {
                        isSelectingPhotos.toggle()
                        if !isSelectingPhotos {
                            selectedPhotoIDs.removeAll()
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .font(.callout.weight(.medium))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            if vm.isLoadingFiles && mediaItems.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading photos from your phone…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if mediaItems.isEmpty {
                ContentUnavailableView(
                    "No Photos",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text("Click refresh to load photos and videos from your phone.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 128, maximum: 170), spacing: 2)],
                        spacing: 2
                    ) {
                        ForEach(mediaItems) { photo in
                            let isSelected = selectedPhotoIDs.contains(photo.id)
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    if let thumb = vm.fileThumbnails[photo.remotePath] {
                                        Image(nsImage: thumb)
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        Rectangle()
                                            .fill(.quaternary.opacity(0.4))
                                            .overlay {
                                                Image(systemName: photo.isVideo ? "video.fill" : "photo")
                                                    .font(.title2)
                                                    .foregroundStyle(.secondary)
                                            }
                                    }
                                }
                                .clipped()
                                .overlay(alignment: .bottomTrailing) {
                                    if isSelectingPhotos {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(isSelected ? Color.accentColor : .white)
                                            .shadow(radius: 2)
                                            .padding(6)
                                    } else if photo.isVideo {
                                        Image(systemName: "video.fill")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(5)
                                            .background(.black.opacity(0.5), in: Capsule())
                                            .padding(6)
                                    }
                                }
                                .overlay {
                                    if isSelected {
                                        Rectangle()
                                            .strokeBorder(Color.accentColor, lineWidth: 3)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if isSelectingPhotos {
                                        if isSelected {
                                            selectedPhotoIDs.remove(photo.id)
                                        } else {
                                            selectedPhotoIDs.insert(photo.id)
                                        }
                                    } else {
                                        withAnimation(.snappy(duration: 0.2)) {
                                            viewingMedia = photo
                                        }
                                    }
                                }
                                .onDrag {
                                    vm.makeDragItemProvider(for: photo)
                                }
                                .contextMenu {
                                    Button("Save to Mac Downloads") {
                                        vm.saveFileToMac(photo)
                                    }
                                }
                        }
                    }
                }
            }
        }
        .onAppear {
            if vm.phoneFiles.isEmpty && vm.selectedDevice?.isReady == true {
                Task { await vm.loadPhoneFiles() }
            }
        }
    }

    // MARK: - Files (Downloads & Documents)

    private var filesView: some View {
        let docItems = vm.phoneFiles.filter { !$0.isMedia }.filter { file in
            let q = vm.fileSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            return q.isEmpty || file.name.localizedCaseInsensitiveContains(q)
        }

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search downloads & documents", text: $vm.fileSearchText)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 1))

                Button {
                    Task { await vm.loadPhoneFiles() }
                } label: {
                    if vm.isLoadingFiles {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(vm.selectedDevice?.isReady != true || vm.isLoadingFiles)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right")
                    .foregroundStyle(.secondary)
                Text("Drag any file to your Mac Desktop or Finder — or drop Mac files anywhere onto this window to send to your phone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.25))

            if vm.isLoadingFiles && docItems.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading files…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if docItems.isEmpty {
                ContentUnavailableView(
                    "No Files",
                    systemImage: "folder",
                    description: Text("Click Refresh to browse Downloads and Documents on your phone.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(docItems) { file in
                    HStack(spacing: 12) {
                        Image(systemName: "doc.fill")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(file.formattedSize)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text(file.modifiedAt, style: .date)
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        Button {
                            vm.saveFileToMac(file)
                        } label: {
                            Image(systemName: "arrow.down.circle")
                                .font(.body)
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                        .help("Save to Mac Downloads")
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onDrag {
                        vm.makeDragItemProvider(for: file)
                    }
                }
                .listStyle(.inset)
            }
        }
        .onAppear {
            if vm.phoneFiles.isEmpty && vm.selectedDevice?.isReady == true {
                Task { await vm.loadPhoneFiles() }
            }
        }
    }

    // MARK: - Notifications

    private var notificationsView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Toggle("macOS Alert Banners", isOn: $vm.macOSAlertsEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                Toggle("Show Ongoing", isOn: $vm.showOngoingNotifications)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                Spacer()

                Button {
                    Task { await vm.refreshNotifications() }
                } label: {
                    if vm.isLoadingNotifications {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(vm.selectedDevice?.isReady != true || vm.isLoadingNotifications)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            if vm.visibleNotifications.isEmpty {
                ContentUnavailableView(
                    "No Notifications",
                    systemImage: "bell.slash",
                    description: Text("Click Refresh to pull live notifications from your phone.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(vm.visibleNotifications) { item in
                    Button {
                        vm.openNotification(item)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            if let icon = vm.appIcons[item.packageName] {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 32, height: 32)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            } else {
                                Image(systemName: "app.badge.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 32, height: 32)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    let appName = vm.apps.first(where: { $0.packageName == item.packageName })?.name
                                        ?? item.packageName.split(separator: ".").last.map(String.init)?.capitalized
                                        ?? item.packageName
                                    Text(item.title.isEmpty ? appName : item.title)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(appName)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if !item.isOngoing {
                                        Button {
                                            vm.dismissNotification(key: item.id)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("Dismiss on Phone")
                                    }
                                }
                                if !item.text.isEmpty {
                                    Text(item.text)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.inset)
            }
        }
        .onAppear {
            if vm.notifications.isEmpty && vm.selectedDevice?.isReady == true {
                Task { await vm.refreshNotifications() }
            }
        }
    }

    // MARK: - Calls & Contacts

    private var phoneCallView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Phone Section", selection: $phoneSubTab) {
                    ForEach(PhoneSubTab.allCases) { sub in
                        Text(sub.rawValue).tag(sub)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 250)

                if phoneSubTab != .keypad {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search contacts or recent calls", text: $vm.phoneSearchText)
                            .textFieldStyle(.plain)
                        if !vm.phoneSearchText.isEmpty {
                            Button { vm.phoneSearchText = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 1))
                } else {
                    Spacer()
                }

                Button {
                    Task { await vm.loadPhoneData() }
                } label: {
                    if vm.isLoadingPhoneData {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Sync", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(vm.selectedDevice?.isReady != true || vm.isLoadingPhoneData)

                Button {
                    vm.showTestCallPopup()
                } label: {
                    Label("Call Banner", systemImage: "macwindow.on.rectangle")
                }
                .help("Preview the top-right incoming call banner")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            switch phoneSubTab {
            case .recents:
                if vm.filteredRecentCalls.isEmpty {
                    ContentUnavailableView(
                        vm.recentCalls.isEmpty ? "No Recent Calls" : "No Matching Calls",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Click Sync to fetch recent calls from your phone.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(vm.filteredRecentCalls) { call in
                        HStack(spacing: 12) {
                            Image(systemName: call.type.symbol)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(call.type == .missed || call.type == .rejected ? .red : (call.type == .outgoing ? Color.accentColor : .green))
                                .frame(width: 28, height: 28)
                                .background(.quaternary.opacity(0.4), in: Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                Text(call.displayName)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(call.type.label)
                                    Text("•")
                                    Text(call.number)
                                    if call.durationSeconds > 0 {
                                        Text("• \(call.formattedDuration)")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }

                            Spacer()

                            Text(call.date, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            Button {
                                vm.placeCall(to: call.number)
                            } label: {
                                Label("Call", systemImage: "phone.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(vm.selectedDevice?.isReady != true)
                        }
                        .padding(.vertical, 4)
                    }
                    .listStyle(.inset)
                }

            case .contacts:
                if vm.filteredContacts.isEmpty {
                    ContentUnavailableView(
                        vm.contacts.isEmpty ? "No Contacts" : "No Matching Contacts",
                        systemImage: "person.crop.circle",
                        description: Text("Click Sync to fetch contacts from your phone.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(vm.filteredContacts) { contact in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Color.accentColor.opacity(0.18))
                                .frame(width: 32, height: 32)
                                .overlay {
                                    Text(contact.initials)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(contact.name)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                Text(contact.number)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Button {
                                vm.placeCall(to: contact.number)
                            } label: {
                                Label("Call", systemImage: "phone.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(vm.selectedDevice?.isReady != true)
                        }
                        .padding(.vertical, 4)
                    }
                    .listStyle(.inset)
                }

            case .keypad:
                ScrollView {
                    VStack(spacing: 20) {
                        HStack(spacing: 10) {
                            Image(systemName: "phone.fill")
                                .foregroundStyle(.secondary)
                            TextField("Enter phone number", text: $vm.dialNumber)
                                .textFieldStyle(.plain)
                                .font(.title3.monospacedDigit())
                                .onSubmit { vm.placeCall() }
                            if !vm.dialNumber.isEmpty {
                                Button { vm.dialNumber.removeLast() } label: {
                                    Image(systemName: "delete.left.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            Button("Call") { vm.placeCall() }
                                .buttonStyle(.borderedProminent)
                                .disabled(vm.dialNumber.trimmingCharacters(in: .whitespaces).isEmpty || vm.selectedDevice?.isReady != true)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .frame(maxWidth: 340)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 1))

                        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: 12), count: 3), spacing: 12) {
                            ForEach(keys, id: \.self) { key in
                                Button {
                                    vm.dialNumber.append(key)
                                } label: {
                                    Text(key)
                                        .font(.title2.weight(.medium))
                                        .frame(width: 68, height: 52)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(ContentCardButtonStyle(shape: Circle()))
                            }
                        }

                        HStack(spacing: 10) {
                            Button { vm.answerCall() } label: { Label("Answer", systemImage: "phone.fill") }
                            Button { vm.toggleSpeaker() } label: { Label("Speaker", systemImage: vm.isSpeakerOn ? "speaker.wave.3.fill" : "speaker.wave.1.fill") }
                            Button { vm.toggleMuteCall() } label: { Label(vm.isCallMuted ? "Unmute" : "Mute", systemImage: vm.isCallMuted ? "mic.slash.fill" : "mic.fill") }
                            Button { vm.toggleHold() } label: { Label(vm.isCallOnHold ? "Resume" : "Hold", systemImage: vm.isCallOnHold ? "play.fill" : "pause.fill") }
                            Button(role: .destructive) { vm.endCall() } label: { Label("End", systemImage: "phone.down.fill") }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(24)
                }
            }
        }
        .onAppear {
            if vm.contacts.isEmpty && vm.recentCalls.isEmpty && vm.selectedDevice?.isReady == true {
                Task { await vm.loadPhoneData() }
            }
        }
    }

    // MARK: - Continuity

    private var continuityView: some View {
        Form {
            Section("Continuity Camera") {
                Picker("Camera", selection: $vm.cameraFacing) {
                    ForEach(CameraFacing.allCases) { facing in
                        Text(facing.title).tag(facing)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Resolution", selection: $vm.cameraResolution) {
                    Text("1080p").tag("1920x1080")
                    Text("720p").tag("1280x720")
                    Text("Auto").tag("")
                }

                Toggle("Follow Phone Orientation (Portrait / Landscape)", isOn: $vm.cameraAutoOrientation)
                Toggle("Mirror Camera Horizontally", isOn: $vm.cameraMirrored)
                Toggle("Torch (Back Camera)", isOn: $vm.cameraTorch)
                    .disabled(vm.cameraFacing != .back)
                Toggle("Microphone Audio", isOn: $vm.cameraMic)

                HStack(spacing: 10) {
                    Spacer()

                    Button {
                        vm.startContinuityCamera(headless: false)
                    } label: {
                        Label("Preview", systemImage: "eye")
                    }
                    .buttonStyle(.glass)
                    .disabled(vm.selectedDevice?.isReady != true)

                    if vm.isHeadlessCameraRunning {
                        Button(role: .destructive) {
                            vm.stopContinuityCamera()
                        } label: {
                            Label("Stop Continuity Camera", systemImage: "stop.circle.fill")
                        }
                        .buttonStyle(.glassProminent)
                    } else {
                        Button {
                            vm.startContinuityCamera(headless: true)
                        } label: {
                            Label("Start Continuity Camera", systemImage: "camera.aperture")
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(vm.selectedDevice?.isReady != true)
                    }
                }
            }

            Section("Universal Clipboard") {
                Toggle("Auto-Sync Phone ↔ Mac", isOn: $vm.universalClipboardEnabled)

                Text("Copies from your phone sync automatically to Mac. Press ⌘V in any mirrored window to paste from Mac, or use Type Mac → Phone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button("Push Mac → Phone") { vm.pushClipboardToPhone() }
                        .disabled(vm.selectedDevice?.isReady != true)
                    Button("Type Mac → Phone") { vm.typeClipboardToPhone() }
                        .disabled(vm.selectedDevice?.isReady != true)
                    Button("Pull Phone → Mac") { vm.pullClipboardFromPhone() }
                        .disabled(vm.selectedDevice?.isReady != true)
                }

                if !vm.phoneClipboardPreview.isEmpty {
                    Text("Last synced: \(vm.phoneClipboardPreview)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Services

    private var servicesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Hardware & Quick Actions")
                        .font(.headline)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 10)], spacing: 10) {
                        QuickControlButton(title: "Back", symbol: "chevron.backward") { vm.sendKeyEvent(4, label: "Sent Back") }
                        QuickControlButton(title: "Home", symbol: "house") { vm.sendKeyEvent(3, label: "Sent Home") }
                        QuickControlButton(title: "Recents", symbol: "square.stack") { vm.sendKeyEvent(187, label: "Opened Recents") }
                        QuickControlButton(title: "Lock", symbol: "lock") { vm.sendKeyEvent(26, label: "Toggled Power") }
                        QuickControlButton(title: "Vol Down", symbol: "speaker.minus") { vm.sendKeyEvent(25, label: "Volume Down") }
                        QuickControlButton(title: "Vol Up", symbol: "speaker.plus") { vm.sendKeyEvent(24, label: "Volume Up") }
                        QuickControlButton(title: "Play/Pause", symbol: "playpause") { vm.sendKeyEvent(85, label: "Toggled Media") }
                        QuickControlButton(title: "Screenshot", symbol: "camera.viewfinder") { vm.takeScreenshot() }
                        QuickControlButton(title: "Send File", symbol: "arrow.up.doc") { vm.sendFileToPhone() }
                    }
                }

                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "safari")
                            .foregroundStyle(.secondary)
                        TextField("Open URL on phone", text: $vm.urlToOpen)
                            .textFieldStyle(.plain)
                            .onSubmit { vm.openURLOnPhone() }
                        Button("Open") { vm.openURLOnPhone() }
                            .disabled(vm.urlToOpen.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 1))

                    HStack(spacing: 8) {
                        Image(systemName: "keyboard")
                            .foregroundStyle(.secondary)
                        TextField("Type text onto phone", text: $vm.textToSend)
                            .textFieldStyle(.plain)
                            .onSubmit { vm.sendTextToPhone() }
                        Button("Send") { vm.sendTextToPhone() }
                            .disabled(vm.textToSend.isEmpty)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("System Services & Settings")
                        .font(.headline)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 250), spacing: 12)], spacing: 12) {
                        ForEach(vm.systemServices) { svc in
                            let cardShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                            Button {
                                vm.triggerService(svc)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: svc.symbol)
                                        .font(.title3)
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 34, height: 34)
                                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(svc.title)
                                            .font(.callout.weight(.semibold))
                                        Text(svc.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .contentShape(cardShape)
                            }
                            .buttonStyle(ContentCardButtonStyle(shape: cardShape))
                        }
                    }
                }
            }
            .padding(20)
        }
    }
}

// MARK: - Options View (Shared by Sidebar & Native macOS Settings ⌘,)

struct OptionsView: View {
    @ObservedObject var vm: PhoneViewModel
    @State private var showUnlinkConfirmation = false
    @State private var showUninstallConfirmation = false

    var body: some View {
        Form {
            if !vm.hasCompletedInitialSetup {
                Section("First-Time Setup") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Connect your Android phone via USB-C or Wireless Debugging, then finish setup to automatically mirror your phone on future launches.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button("Connect / Pair Phone…") {
                                vm.showConnectSheet = true
                            }
                            .buttonStyle(.borderedProminent)

                            Button("Complete Setup & Fetch Device") {
                                vm.completeInitialSetupAndFetchDevice()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Background & Startup") {
                Toggle("Keep running in background when window is closed", isOn: $vm.runInBackground)
                Toggle("Launch at Login", isOn: Binding(
                    get: { vm.launchAtLogin },
                    set: { vm.setLaunchAtLogin($0) }
                ))
            }

            Section("App Window Mode") {
                Toggle("Open phone apps in their own Mac window (Virtual Display)", isOn: $vm.mirrorOptions.openAppsInOwnWindow)
                Picker("Virtual Display Size", selection: $vm.mirrorOptions.virtualDisplaySize) {
                    Text("Phone Portrait (1080×2340 @ 420 dpi)").tag("1080x2340/420")
                    Text("Compact Portrait (900×1950 @ 360 dpi)").tag("900x1950/360")
                    Text("Tablet / Desktop (1280×800 @ 240 dpi)").tag("1280x800/240")
                    Text("Match Phone Native Display").tag("")
                }
            }

            Section("Mirroring Behavior") {
                Toggle("Turn phone screen off while mirroring", isOn: $vm.mirrorOptions.turnScreenOff)
                Toggle("Keep phone awake while mirroring", isOn: $vm.mirrorOptions.stayAwake)
                Toggle("Forward phone audio to Mac", isOn: $vm.mirrorOptions.forwardAudio)
                Toggle("Keep mirror window always on top", isOn: $vm.mirrorOptions.alwaysOnTop)
                Toggle("Borderless mirror window", isOn: $vm.mirrorOptions.borderless)
            }

            Section("Touch ID Unlock") {
                if let dev = vm.selectedDevice {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dev.displayName)
                                .font(.callout.weight(.semibold))
                            Text(vm.isPasscodeEnrolled ? "Passcode saved in Keychain (Touch ID gated)" : "No passcode enrolled")
                                .font(.caption)
                                .foregroundStyle(vm.isPasscodeEnrolled ? .green : .secondary)
                        }
                        Spacer()
                        Button(vm.isPasscodeEnrolled ? "Update Passcode…" : "Register Passcode with Touch ID…") {
                            vm.showPasscodeEnrollSheet = true
                        }
                    }

                    if vm.isPasscodeEnrolled {
                        Button("Remove Saved Passcode", role: .destructive) {
                            vm.removeEnrolledPasscode()
                        }
                    }

                    Toggle("Auto-prompt Touch ID for in-app fingerprint & passcode dialogs", isOn: $vm.autoTouchIDForAppPrompts)
                        .disabled(!vm.isPasscodeEnrolled)
                } else {
                    Text("Connect an Android device to enroll its passcode with Touch ID.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Connection") {
                HStack {
                    Text("ADB Path")
                    Spacer()
                    Text(vm.service.adbPath ?? "Not found")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("scrcpy Path")
                    Spacer()
                    Text(vm.service.scrcpyPath ?? "Not found")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                if let dev = vm.selectedDevice, dev.isWireless {
                    Button("Disconnect \(dev.serial)", role: .destructive) {
                        Task { await vm.disconnectSelected() }
                    }
                }
                Button(vm.selectedDevice != nil ? "Unlink \(vm.selectedDevice!.displayName)…" : "Unlink Saved Device…", role: .destructive) {
                    showUnlinkConfirmation = true
                }
                Button("Uninstall Android Mirror & Delete All Data…", role: .destructive) {
                    showUninstallConfirmation = true
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Unlink Device?",
            isPresented: $showUnlinkConfirmation,
            titleVisibility: .visible
        ) {
            Button("Unlink Device", role: .destructive) {
                Task { await vm.unlinkSelectedDevice() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This disconnects the device, removes its saved Touch ID passcode and wireless address, and resets setup.")
        }
        .confirmationDialog(
            "Uninstall Android Mirror?",
            isPresented: $showUninstallConfirmation,
            titleVisibility: .visible
        ) {
            Button("Uninstall & Delete All Data", role: .destructive) {
                Task { await vm.uninstallAndRemoveAllData() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all saved Keychain passcodes, caches, preferences, and App Group data, moves Android Mirror.app to the Trash, and quits.")
        }
    }
}

// MARK: - Supporting Components

struct AppAvatar: View {
    let app: PhoneApp
    var icon: NSImage? = nil
    var size: CGFloat = 38

    private var badgeColor: Color {
        let palette: [Color] = [.blue, .indigo, .purple, .pink, .orange, .teal, .green, .cyan]
        let hash = abs(app.packageName.hashValue)
        return palette[hash % palette.count]
    }

    var body: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(badgeColor.gradient)
                    .frame(width: size, height: size)
                Text(app.initials)
                    .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }
}

struct ContentCardButtonStyle<S: InsettableShape>: ButtonStyle {
    let shape: S

    func makeBody(configuration: Configuration) -> some View {
        ContentCardBody(configuration: configuration, shape: shape)
    }

    private struct ContentCardBody: View {
        let configuration: Configuration
        let shape: S
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .contentShape(shape)
                .background(
                    Color(nsColor: .controlBackgroundColor)
                        .opacity(isHovered ? 0.95 : 0.75),
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.22),
                        lineWidth: 1
                    )
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

struct TactileGlassButtonStyle<S: Shape>: ButtonStyle {
    let shape: S

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(shape)
            .glassEffect(.regular.interactive(), in: shape)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct AppTile: View {
    let app: PhoneApp
    var icon: NSImage? = nil
    let isPinned: Bool
    let onLaunch: () -> Void
    let onLaunchWindow: () -> Void
    let onLaunchPhone: () -> Void
    let onTogglePin: () -> Void

    @State private var isHovered = false
    private let tileShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        Button(action: onLaunch) {
            VStack(spacing: 10) {
                Spacer(minLength: 6)

                AppAvatar(app: app, icon: icon, size: 48)

                VStack(spacing: 2) {
                    Text(app.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(app.packageName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(tileShape)
        }
        .buttonStyle(ContentCardButtonStyle(shape: tileShape))
        .overlay(alignment: .topTrailing) {
            Button(action: onTogglePin) {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.caption2)
                    .foregroundStyle(isPinned ? Color.accentColor : .secondary.opacity(isHovered ? 0.9 : 0.25))
                    .padding(8)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(4)
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Open in Mac Window", action: onLaunchWindow)
            Button("Open on Phone", action: onLaunchPhone)
            Divider()
            Button(isPinned ? "Unpin from Dock" : "Pin to Dock", action: onTogglePin)
        }
    }
}

struct QuickControlButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    private let buttonShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title3)
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 12)
            .contentShape(buttonShape)
        }
        .buttonStyle(ContentCardButtonStyle(shape: buttonShape))
    }
}

struct CameraControlsHUD: View {
    @ObservedObject var vm: PhoneViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    vm.switchCameraFacing()
                } label: {
                    Label(
                        vm.cameraFacing == .back ? "Rear" : "Front",
                        systemImage: "arrow.triangle.2.circlepath.camera.fill"
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .help("Switch Front / Rear Camera")

                Button {
                    vm.toggleCameraTorch()
                } label: {
                    Label(
                        "Torch",
                        systemImage: vm.cameraTorch ? "flashlight.on.fill" : "flashlight.off.fill"
                    )
                    .foregroundStyle(vm.cameraTorch ? .yellow : .primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .disabled(vm.cameraFacing != .back)
                .help("Toggle Rear Camera Flashlight")

                Button {
                    vm.toggleCameraMic()
                } label: {
                    Label(
                        vm.cameraMic ? "Mic On" : "Mic Off",
                        systemImage: vm.cameraMic ? "mic.fill" : "mic.slash.fill"
                    )
                    .foregroundStyle(vm.cameraMic ? .green : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glass)

                Button {
                    vm.toggleCameraMirror()
                } label: {
                    Label(
                        "Mirror",
                        systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill"
                    )
                    .foregroundStyle(vm.cameraMirrored ? .cyan : .primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .help("Mirror Front or Rear Camera Horizontally")

                Button {
                    vm.rotateCamera90()
                } label: {
                    Image(systemName: "rotate.right.fill")
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .help("Rotate Camera 90°")

                Picker("", selection: $vm.cameraResolution) {
                    Text("1080p").tag("1920x1080")
                    Text("720p").tag("1280x720")
                    Text("Auto").tag("")
                }
                .frame(width: 90)
                .onChange(of: vm.cameraResolution) { _, _ in
                    if vm.isCameraRunning {
                        vm.startContinuityCamera()
                    }
                }

                Button {
                    vm.stopContinuityCamera()
                    dismiss()
                } label: {
                    Label("Stop", systemImage: "xmark.circle.fill")
                        .foregroundStyle(.red)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
            }
            .padding(12)
        }
        .glassEffect(.regular, in: Capsule())
        .padding(10)
        .background(WindowLevelConfigurator())
        .onChange(of: vm.isCameraRunning) { _, running in
            if !running {
                dismiss()
            }
        }
    }
}

private struct WindowLevelConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.level = .floating
                window.isOpaque = false
                window.backgroundColor = .clear
                window.isMovableByWindowBackground = true
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct AVPlayerViewRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player = nil
    }
}

struct QuickLookMediaOverlay: View {
    @ObservedObject var vm: PhoneViewModel
    let initialFile: PhoneFile
    let allMedia: [PhoneFile]
    let onDismiss: () -> Void

    @State private var currentFile: PhoneFile?
    @State private var loadedImage: NSImage?
    @State private var player: AVPlayer?
    @State private var isLoadingFull = false
    @State private var errorText: String?
    @State private var zoomScale: CGFloat = 1.0
    @GestureState private var pinchScale: CGFloat = 1.0
    @State private var keyMonitor: Any?

    private var activeFile: PhoneFile {
        currentFile ?? initialFile
    }

    private var currentIndex: Int? {
        allMedia.firstIndex(where: { $0.id == activeFile.id })
    }

    var body: some View {
        ZStack {
            // Pure dark backdrop for media legibility
            Color.black.opacity(0.92)
                .ignoresSafeArea()
                .onTapGesture {
                    if zoomScale <= 1.05 {
                        dismissViewer()
                    }
                }

            // Media canvas
            Group {
                if let errorText {
                    Text(errorText)
                        .foregroundStyle(.red)
                        .padding()
                } else if activeFile.isVideo, let player {
                    AVPlayerViewRepresentable(player: player)
                        .ignoresSafeArea(edges: .bottom)
                } else if let img = loadedImage ?? vm.fileThumbnails[activeFile.remotePath] {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(zoomScale * pinchScale)
                        .gesture(
                            MagnifyGesture()
                                .updating($pinchScale) { value, state, _ in
                                    state = value.magnification
                                }
                                .onEnded { value in
                                    withAnimation(.snappy(duration: 0.2)) {
                                        zoomScale = max(1.0, min(4.0, zoomScale * value.magnification))
                                    }
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.snappy(duration: 0.22)) {
                                zoomScale = zoomScale > 1.2 ? 1.0 : 2.2
                            }
                        }
                        .padding(24)
                } else {
                    ProgressView()
                        .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating Liquid Glass Functional Layer (Top Bar)
            VStack {
                HStack(spacing: 10) {
                    Button(action: dismissViewer) {
                        Image(systemName: "xmark")
                            .font(.callout.weight(.semibold))
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .help("Close (Esc)")

                    VStack(alignment: .leading, spacing: 1) {
                        Text(activeFile.name)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(activeFile.formattedSize)
                            if isLoadingFull {
                                Text("• Loading full quality…")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: Capsule())

                    Spacer()

                    Button {
                        vm.saveFileToMac(activeFile)
                    } label: {
                        Label("Save", systemImage: "arrow.down.circle")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .help("Save to Mac Downloads")
                }
                .padding(16)

                Spacer()
            }

            // Floating Left / Right Quick Look Arrows
            if let idx = currentIndex {
                HStack {
                    if idx > 0 {
                        Button {
                            selectFile(allMedia[idx - 1])
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.title3.weight(.semibold))
                                .frame(width: 38, height: 38)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: Circle())
                    }

                    Spacer()

                    if idx + 1 < allMedia.count {
                        Button {
                            selectFile(allMedia[idx + 1])
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.title3.weight(.semibold))
                                .frame(width: 38, height: 38)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: Circle())
                    }
                }
                .padding(.horizontal, 18)
            }
        }
        .onAppear {
            selectFile(initialFile)
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
            player?.pause()
            player = nil
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 123: // Left arrow
                if let idx = currentIndex, idx > 0 {
                    selectFile(allMedia[idx - 1])
                }
                return nil
            case 124: // Right arrow
                if let idx = currentIndex, idx + 1 < allMedia.count {
                    selectFile(allMedia[idx + 1])
                }
                return nil
            case 125, 126: // Down / Up arrow — keep focus inside viewer, never switch sidebar
                return nil
            case 53, 49: // Esc / Space
                dismissViewer()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func dismissViewer() {
        removeKeyMonitor()
        player?.pause()
        player = nil
        onDismiss()
    }

    private func selectFile(_ file: PhoneFile) {
        player?.pause()
        player = nil
        loadedImage = vm.fileThumbnails[file.remotePath]
        errorText = nil
        zoomScale = 1.0
        currentFile = file
        isLoadingFull = file.isVideo || loadedImage == nil

        // Prefetch previous & next items so navigation is instant
        if let idx = allMedia.firstIndex(where: { $0.id == file.id }) {
            var neighbors: [PhoneFile] = []
            if idx > 0 { neighbors.append(allMedia[idx - 1]) }
            if idx + 1 < allMedia.count { neighbors.append(allMedia[idx + 1]) }
            vm.prefetchMedia(neighbors)
        }

        Task {
            do {
                let url = try await vm.loadLocalMediaURL(for: file)
                guard currentFile?.id == file.id else { return }
                if file.isVideo {
                    let avPlayer = AVPlayer(url: url)
                    self.player = avPlayer
                    avPlayer.play()
                } else {
                    if let img = NSImage(contentsOf: url) {
                        self.loadedImage = img
                        vm.fileThumbnails[file.remotePath] = img
                    }
                }
                self.isLoadingFull = false
            } catch {
                guard currentFile?.id == file.id else { return }
                self.errorText = error.localizedDescription
                self.isLoadingFull = false
            }
        }
    }
}

struct ConnectSheet: View {
    @ObservedObject var vm: PhoneViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var pairingMode: PairingMode = .qrCode

    private enum PairingMode: String, CaseIterable {
        case qrCode = "QR Code"
        case code = "Pairing Code"
    }

    private let ciContext = CIContext()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Connect Android Phone")
                .font(.title2.weight(.semibold))

            VStack(alignment: .leading, spacing: 8) {
                Text("Wireless Debugging (Already Paired)")
                    .font(.headline)
                Text("Enter the IP address & port shown in Settings → Developer options → Wireless debugging.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("192.168.1.68:38325", text: $vm.wirelessAddress)
                        .textFieldStyle(.roundedBorder)
                    Button("Connect") {
                        Task { await vm.connectWireless() }
                    }
                    .buttonStyle(.glassProminent)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("First-Time Wireless Pairing")
                        .font(.headline)
                    Spacer()
                    Picker("", selection: $pairingMode) {
                        ForEach(PairingMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }

                if pairingMode == .qrCode {
                    Text("On your phone, go to Settings → Developer options → Wireless debugging → Pair device with QR code.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 16) {
                        Group {
                            if let qrImage = generateQRCode(from: vm.qrPairingPayload) {
                                Image(nsImage: qrImage)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 148, height: 148)
                                    .padding(10)
                                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            } else {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                                    .frame(width: 168, height: 168)
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                if vm.isQRPairingActive {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(vm.qrPairingStatus.isEmpty ? "Ready to pair" : vm.qrPairingStatus)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }

                            if let err = vm.errorMessage, !err.isEmpty {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .lineLimit(3)
                            }

                            Button {
                                vm.startQRPairing()
                            } label: {
                                Label("New QR Code", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.glass)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 2)
                } else {
                    Text("Tap 'Pair device with pairing code' on your phone and enter the pairing IP:port and 6-digit code.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        TextField("Pairing IP:Port", text: $vm.pairingAddress)
                            .textFieldStyle(.roundedBorder)
                        TextField("6-digit code", text: $vm.pairingCode)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                        Button("Pair & Connect") {
                            Task { await vm.pairAndConnect() }
                        }
                        .buttonStyle(.glass)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Close") {
                    vm.stopQRPairing()
                    dismiss()
                }
                .buttonStyle(.glass)
            }
        }
        .padding(24)
        .frame(width: 500)
        .onAppear {
            if pairingMode == .qrCode {
                vm.startQRPairing()
            }
        }
        .onDisappear {
            vm.stopQRPairing()
        }
        .onChange(of: pairingMode) { _, newMode in
            if newMode == .qrCode {
                vm.startQRPairing()
            } else {
                vm.stopQRPairing()
            }
        }
    }

    private func generateQRCode(from string: String) -> NSImage? {
        guard !string.isEmpty, let data = string.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = ciContext.createCGImage(transformed, from: transformed.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: transformed.extent.width, height: transformed.extent.height))
    }
}
