import SwiftUI
import AppKit

struct IPadAppsGridView: View {
    @ObservedObject var vm: PhoneViewModel
    @State private var currentPage: Int = 0
    @State private var keyMonitor: Any?

    private let appsPerPage = 20 // 5 x 4 per page

    private var pages: [[PhoneApp]] {
        let all = vm.filteredApps
        guard !all.isEmpty else { return [] }
        return stride(from: 0, to: all.count, by: appsPerPage).map { start in
            Array(all[start..<min(start + appsPerPage, all.count)])
        }
    }

    var body: some View {
        let pageList = pages
        let pinnedSet = Set(vm.pinnedPackages)

        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                // Top Search & Launch Mode Bar
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search apps on your phone", text: $vm.searchText)
                            .textFieldStyle(.plain)
                        if !vm.searchText.isEmpty {
                            Button { vm.searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.75), in: Capsule())
                    .overlay(Capsule().strokeBorder(.separator.opacity(0.5), lineWidth: 1))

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
                .padding(.horizontal, 22)
                .padding(.vertical, 12)

                if vm.isLoadingApps && vm.apps.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Loading apps from your phone…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if pageList.isEmpty {
                    ContentUnavailableView(
                        vm.apps.isEmpty ? "No Apps Loaded" : "No Matching Apps",
                        systemImage: "square.grid.2x2",
                        description: Text(vm.apps.isEmpty ? "Connect your phone and click Reload." : "Try a different search term.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ZStack {
                        VStack(spacing: 10) {
                            NativePagedAppsScrollView(
                                pages: pageList,
                                appIcons: vm.appIcons,
                                pinnedSet: pinnedSet,
                                currentPage: $currentPage,
                                onLaunch: { vm.openApp($0) },
                                onLaunchWindow: { vm.openApp($0, forceOwnWindow: true) },
                                onLaunchPhone: { vm.openApp($0, forceOwnWindow: false) },
                                onTogglePin: { vm.togglePin($0) }
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                            // iPad Page Indicator Dots
                            if pageList.count > 1 {
                                HStack(spacing: 7) {
                                    ForEach(0..<pageList.count, id: \.self) { idx in
                                        Button {
                                            currentPage = idx
                                        } label: {
                                            Circle()
                                                .fill(idx == currentPage ? Color.white : Color.white.opacity(0.35))
                                                .frame(width: idx == currentPage ? 8 : 6.5, height: idx == currentPage ? 8 : 6.5)
                                                .contentShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .glassEffect(.regular, in: Capsule())
                                .padding(.bottom, vm.pinnedApps.isEmpty ? 16 : 92)
                            } else {
                                Spacer().frame(height: vm.pinnedApps.isEmpty ? 16 : 92)
                            }
                        }

                        // Subtle Left / Right Page Arrows for mouse users
                        if pageList.count > 1 {
                            HStack {
                                if currentPage > 0 {
                                    Button {
                                        currentPage = max(0, currentPage - 1)
                                    } label: {
                                        Image(systemName: "chevron.left")
                                            .font(.callout.weight(.semibold))
                                            .frame(width: 28, height: 28)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .glassEffect(.regular.interactive(), in: Circle())
                                }

                                Spacer()

                                if currentPage + 1 < pageList.count {
                                    Button {
                                        currentPage = min(pageList.count - 1, currentPage + 1)
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.callout.weight(.semibold))
                                            .frame(width: 28, height: 28)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .glassEffect(.regular.interactive(), in: Circle())
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.bottom, vm.pinnedApps.isEmpty ? 20 : 88)
                        }
                    }
                    .onAppear {
                        installPageKeyMonitor(pageCount: { pages.count })
                    }
                    .onDisappear {
                        removePageKeyMonitor()
                    }
                }
            }

            // Floating Centered iPadOS Liquid Glass Dock
            if !vm.pinnedApps.isEmpty {
                iPadFloatingDock
                    .padding(.bottom, 14)
            }
        }
        .onChange(of: vm.searchText) { _, _ in
            currentPage = 0
        }
    }

    private func installPageKeyMonitor(pageCount: @escaping () -> Int) {
        removePageKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView || responder is NSTextField {
                return event
            }
            let total = pageCount()
            guard total > 1 else { return event }
            if event.keyCode == 123 && currentPage > 0 {
                currentPage -= 1
                return nil
            } else if event.keyCode == 124 && currentPage + 1 < total {
                currentPage += 1
                return nil
            }
            return event
        }
    }

    private func removePageKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private var iPadFloatingDock: some View {
        HStack {
            Spacer(minLength: 0)
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        ForEach(vm.pinnedApps) { app in
                            IPadDockIcon(
                                app: app,
                                icon: vm.appIcons[app.packageName],
                                onLaunch: { vm.openApp(app) },
                                onLaunchWindow: { vm.openApp(app, forceOwnWindow: true) },
                                onLaunchPhone: { vm.openApp(app, forceOwnWindow: false) },
                                onUnpin: { vm.togglePin(app) }
                            )
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .scrollBounceBehavior(.basedOnSize)
            .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
    }
}

// MARK: - Native AppKit GPU-Accelerated Paged NSScrollView

private struct NativePagedAppsScrollView: NSViewRepresentable {
    let pages: [[PhoneApp]]
    let appIcons: [String: NSImage]
    let pinnedSet: Set<String>
    @Binding var currentPage: Int
    let onLaunch: (PhoneApp) -> Void
    let onLaunchWindow: (PhoneApp) -> Void
    let onLaunchPhone: (PhoneApp) -> Void
    let onTogglePin: (PhoneApp) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> PagedNSScrollView {
        let scrollView = PagedNSScrollView()
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.contentView.postsBoundsChangedNotifications = true

        let docView = NSView()
        docView.wantsLayer = true
        scrollView.documentView = docView
        scrollView.coordinator = context.coordinator

        context.coordinator.scrollView = scrollView
        context.coordinator.rebuildPages(pages: pages, appIcons: appIcons, pinnedSet: pinnedSet)
        return scrollView
    }

    func updateNSView(_ nsView: PagedNSScrollView, context: Context) {
        context.coordinator.parent = self
        let needsRebuild = context.coordinator.lastPages != pages ||
            context.coordinator.lastIconCount != appIcons.count ||
            context.coordinator.lastPinnedSet != pinnedSet

        if needsRebuild {
            context.coordinator.rebuildPages(pages: pages, appIcons: appIcons, pinnedSet: pinnedSet)
        }
        context.coordinator.layoutPagesIfNeeded()
        context.coordinator.scrollToPageIfNeeded(currentPage)
    }

    final class PagedNSScrollView: NSScrollView {
        weak var coordinator: Coordinator?

        override func layout() {
            super.layout()
            coordinator?.layoutPagesIfNeeded()
        }

        override func scrollWheel(with event: NSEvent) {
            // Pass vertical scroll to parent/subview if not horizontal
            if event.phase == .began {
                coordinator?.beginFingerDrag()
            } else if event.phase == .changed {
                coordinator?.trackFingerDelta(event.scrollingDeltaX, timestamp: event.timestamp)
            } else if event.phase == .ended || event.phase == .cancelled {
                coordinator?.endFingerDragWithMomentum()
            } else if event.momentumPhase != [] {
                // Ignore macOS synthetic momentum events; our critically damped spring owns post-lift motion
                return
            } else if event.phase == [] && event.momentumPhase == [] {
                // Discrete mouse wheel
                if event.scrollingDeltaX < -1.5 {
                    coordinator?.stepPage(by: 1, velocity: 900)
                } else if event.scrollingDeltaX > 1.5 {
                    coordinator?.stepPage(by: -1, velocity: 900)
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: NativePagedAppsScrollView
        weak var scrollView: PagedNSScrollView?
        var pageControllers: [NSHostingController<IPadGridPageView>] = []
        var lastPages: [[PhoneApp]] = []
        var lastIconCount: Int = -1
        var lastPinnedSet: Set<String> = []
        private var lastSize: CGSize = .zero
        private var lastProgrammaticPage: Int = 0

        // 1:1 finger tracking & velocity state
        private var dragStartPage: Int = 0
        private var currentOffsetX: CGFloat = 0
        private var lastTrackTime: TimeInterval = 0
        private var velocityX: CGFloat = 0 // pt/sec (positive = scrolling right / next page)
        private var springTimer: Timer?
        private var springPos: Double = 0
        private var springVel: Double = 0
        private var springGoal: Double = 0
        private var springOmega: Double = 0
        private var springLastTick: TimeInterval = 0

        init(parent: NativePagedAppsScrollView) {
            self.parent = parent
        }

        func beginFingerDrag() {
            stopSpring()
            dragStartPage = parent.currentPage
            if let sv = scrollView {
                currentOffsetX = sv.contentView.bounds.origin.x
            }
            velocityX = 0
            lastTrackTime = ProcessInfo.processInfo.systemUptime
        }

        func trackFingerDelta(_ scrollingDeltaX: CGFloat, timestamp: TimeInterval) {
            guard let sv = scrollView, !pageControllers.isEmpty else { return }
            let pageW = sv.contentView.bounds.width
            guard pageW > 10 else { return }

            let dx = -scrollingDeltaX
            let maxOffset = CGFloat(max(0, pageControllers.count - 1)) * pageW
            var nextX = currentOffsetX + dx

            // Rubber-band past first / last page like UIScrollView
            if nextX < 0 {
                nextX = nextX * 0.35
            } else if nextX > maxOffset {
                nextX = maxOffset + (nextX - maxOffset) * 0.35
            }

            let dt = max(0.004, timestamp - lastTrackTime)
            let instantV = dx / CGFloat(dt)
            velocityX = velocityX * 0.35 + instantV * 0.65
            lastTrackTime = timestamp

            currentOffsetX = nextX
            sv.contentView.setBoundsOrigin(NSPoint(x: nextX, y: 0))
            sv.reflectScrolledClipView(sv.contentView)
        }

        func endFingerDragWithMomentum() {
            guard let sv = scrollView, !pageControllers.isEmpty else { return }
            let pageW = sv.contentView.bounds.width
            guard pageW > 10 else { return }

            // UIScrollView.DecelerationRate.fast = 0.99 per millisecond
            let decayPerMs: CGFloat = 0.99
            let projectedTravel = velocityX / (1000.0 * -log(decayPerMs))
            let projectedX = currentOffsetX + projectedTravel

            let startX = CGFloat(dragStartPage) * pageW
            let rawDelta = currentOffsetX - startX
            let projectedDelta = projectedX - startX

            let target: Int
            if projectedDelta > pageW * 0.14 || rawDelta > pageW * 0.18 || velocityX > 240 {
                target = min(pageControllers.count - 1, dragStartPage + 1)
            } else if projectedDelta < -pageW * 0.14 || rawDelta < -pageW * 0.18 || velocityX < -240 {
                target = max(0, dragStartPage - 1)
            } else {
                target = dragStartPage
            }

            springToPage(target, initialVelocity: velocityX)
        }

        func stepPage(by delta: Int, velocity: CGFloat = 0) {
            guard !pageControllers.isEmpty else { return }
            let target = max(0, min(pageControllers.count - 1, parent.currentPage + delta))
            springToPage(target, initialVelocity: velocity)
        }

        private func stopSpring() {
            springTimer?.invalidate()
            springTimer = nil
        }

        private func springToPage(_ target: Int, initialVelocity: CGFloat) {
            guard let sv = scrollView else { return }
            let pageW = sv.contentView.bounds.width
            guard pageW > 10 else { return }
            let targetX = CGFloat(target) * pageW

            stopSpring()
            lastProgrammaticPage = target
            dragStartPage = target
            if parent.currentPage != target {
                parent.currentPage = target
            }

            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                currentOffsetX = targetX
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.32
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    sv.contentView.animator().setBoundsOrigin(NSPoint(x: targetX, y: 0))
                }
                sv.reflectScrolledClipView(sv.contentView)
                return
            }

            // Relaxed critically damped spring (zeta = 1.0) on cursor/finger release
            let speedFactor = min(1.0, abs(initialVelocity) / 2200.0)
            let response: Double = 0.85 - (0.20 * Double(speedFactor)) // ~0.85s gentle, ~0.65s fast flick
            springOmega = (2.0 * Double.pi) / response
            springPos = Double(currentOffsetX)
            springVel = min(900.0, max(-900.0, Double(initialVelocity) * 0.45))
            springGoal = Double(targetX)
            springLastTick = ProcessInfo.processInfo.systemUptime

            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.stepSpringTick()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.springTimer = timer
        }

        private func stepSpringTick() {
            guard let sv = scrollView else {
                stopSpring()
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            let dt = min(0.02, max(0.002, now - springLastTick))
            springLastTick = now

            // Critically damped spring ODE: x'' = -w^2*(x - goal) - 2*w*x'
            let displacement = springPos - springGoal
            let accel = -(springOmega * springOmega) * displacement - (2.0 * springOmega) * springVel
            springVel += accel * dt
            springPos += springVel * dt

            currentOffsetX = CGFloat(springPos)
            sv.contentView.setBoundsOrigin(NSPoint(x: currentOffsetX, y: 0))
            sv.reflectScrolledClipView(sv.contentView)

            if abs(springPos - springGoal) < 0.4 && abs(springVel) < 8.0 {
                currentOffsetX = CGFloat(springGoal)
                sv.contentView.setBoundsOrigin(NSPoint(x: currentOffsetX, y: 0))
                sv.reflectScrolledClipView(sv.contentView)
                stopSpring()
            }
        }

        func rebuildPages(pages: [[PhoneApp]], appIcons: [String: NSImage], pinnedSet: Set<String>) {
            guard let docView = scrollView?.documentView else { return }
            lastPages = pages
            lastIconCount = appIcons.count
            lastPinnedSet = pinnedSet

            for vc in pageControllers {
                vc.view.removeFromSuperview()
            }
            pageControllers.removeAll()

            for pageApps in pages {
                let pageView = IPadGridPageView(
                    pageApps: pageApps,
                    appIcons: appIcons,
                    pinnedSet: pinnedSet,
                    onLaunch: parent.onLaunch,
                    onLaunchWindow: parent.onLaunchWindow,
                    onLaunchPhone: parent.onLaunchPhone,
                    onTogglePin: parent.onTogglePin
                )
                let hc = NSHostingController(rootView: pageView)
                hc.view.wantsLayer = true
                docView.addSubview(hc.view)
                pageControllers.append(hc)
            }
            lastSize = .zero
            layoutPagesIfNeeded()
        }

        func layoutPagesIfNeeded() {
            guard let sv = scrollView, let docView = sv.documentView else { return }
            let size = sv.contentView.bounds.size
            guard size.width > 10, size.height > 10 else { return }
            if size == lastSize && docView.frame.width == size.width * CGFloat(pageControllers.count) {
                return
            }
            lastSize = size
            docView.frame = NSRect(x: 0, y: 0, width: size.width * CGFloat(pageControllers.count), height: size.height)
            for (idx, hc) in pageControllers.enumerated() {
                hc.view.frame = NSRect(x: CGFloat(idx) * size.width, y: 0, width: size.width, height: size.height)
            }
        }

        func scrollToPageIfNeeded(_ page: Int) {
            guard springTimer == nil, scrollView != nil else { return }
            let clamped = max(0, min(page, max(0, pageControllers.count - 1)))
            if clamped == lastProgrammaticPage { return }
            springToPage(clamped, initialVelocity: 0)
        }
    }
}

private struct IPadGridPageView: View {
    let pageApps: [PhoneApp]
    let appIcons: [String: NSImage]
    let pinnedSet: Set<String>
    let onLaunch: (PhoneApp) -> Void
    let onLaunchWindow: (PhoneApp) -> Void
    let onLaunchPhone: (PhoneApp) -> Void
    let onTogglePin: (PhoneApp) -> Void

    private let columns = Array(repeating: GridItem(.flexible(minimum: 84, maximum: 132), spacing: 20), count: 5)

    var body: some View {
        VStack {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(pageApps) { app in
                    IPadAppIconTile(
                        app: app,
                        icon: appIcons[app.packageName],
                        isPinned: pinnedSet.contains(app.packageName),
                        onLaunch: { onLaunch(app) },
                        onLaunchWindow: { onLaunchWindow(app) },
                        onLaunchPhone: { onLaunchPhone(app) },
                        onTogglePin: { onTogglePin(app) }
                    )
                }
            }
            .padding(.horizontal, 42)
            .padding(.top, 12)

            Spacer(minLength: 0)
        }
    }
}

private struct IPadSpringPressStyle: ButtonStyle {
    let isHovered: Bool
    let hoverScale: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : (isHovered ? hoverScale : 1.0))
            .brightness(configuration.isPressed ? -0.06 : 0.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.65), value: configuration.isPressed)
            .animation(.snappy(duration: 0.16), value: isHovered)
    }
}

private struct IPadAppIconTile: View {
    let app: PhoneApp
    let icon: NSImage?
    let isPinned: Bool
    let onLaunch: () -> Void
    let onLaunchWindow: () -> Void
    let onLaunchPhone: () -> Void
    let onTogglePin: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 7) {
            ZStack(alignment: .topTrailing) {
                Button(action: onLaunch) {
                    AppAvatar(app: app, icon: icon, size: 62)
                        .drawingGroup()
                }
                .buttonStyle(IPadSpringPressStyle(isHovered: isHovered, hoverScale: 1.07))

                if isHovered || isPinned {
                    Button(action: onTogglePin) {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(isPinned ? .white : .primary)
                            .frame(width: 18, height: 18)
                            .background(
                                isPinned ? Color.accentColor : Color(nsColor: .controlBackgroundColor).opacity(0.9),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .offset(x: 6, y: -5)
                }
            }

            Text(app.name)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(height: 28, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Open in Mac Window", action: onLaunchWindow)
            Button("Open on Phone", action: onLaunchPhone)
            Divider()
            Button(isPinned ? "Unpin from Dock" : "Pin to Dock", action: onTogglePin)
        }
    }
}

private struct IPadDockIcon: View {
    let app: PhoneApp
    let icon: NSImage?
    let onLaunch: () -> Void
    let onLaunchWindow: () -> Void
    let onLaunchPhone: () -> Void
    let onUnpin: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onLaunch) {
            AppAvatar(app: app, icon: icon, size: 46)
                .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
        }
        .buttonStyle(IPadSpringPressStyle(isHovered: isHovered, hoverScale: 1.14))
        .onHover { isHovered = $0 }
        .help(app.name)
        .contextMenu {
            Button("Open in Mac Window", action: onLaunchWindow)
            Button("Open on Phone", action: onLaunchPhone)
            Divider()
            Button("Unpin from Dock", action: onUnpin)
        }
    }
}
