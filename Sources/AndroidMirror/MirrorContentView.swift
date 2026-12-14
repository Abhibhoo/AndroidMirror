import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

struct MirrorContentView: View {
    @ObservedObject var vm: PhoneViewModel
    @ObservedObject var session: ScrcpySessionManager
    @Binding var isAlwaysOnTop: Bool
    @Binding var isPhoneScreenOff: Bool
    let onResize1to1: () -> Void
    let onStop: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var showManualUnlockSheet = false
    @State private var hideLockBanner = false
    @State private var didAutoPromptTouchID = false
    @State private var isDropTargeted = false
    @State private var hideInputRestrictedBanner = false

    var body: some View {
        VStack(spacing: 0) {
            // Unified Translucent Toolbar (draggable anywhere on background, zero traffic lights)
            ZStack {
                VisualEffectView(material: .headerView, blendingMode: .withinWindow)
                HeaderDragNSView()

                HStack(spacing: 6) {
                    // Left Group: Menu, Back, Notifications, Control Center
                    HStack(spacing: 4) {
                        Menu {
                            Button(isPhoneScreenOff ? "Turn Phone Screen On" : "Turn Phone Screen Off") {
                                isPhoneScreenOff.toggle()
                                session.setDisplayPower(on: !isPhoneScreenOff)
                            }
                            Button("Take Screenshot to Desktop") {
                                vm.takeScreenshot()
                            }
                            Button("Fit 1:1 Aspect Size") {
                                onResize1to1()
                            }
                            Divider()
                            if vm.isPasscodeEnrolled {
                                Button("Unlock with Touch ID") {
                                    vm.unlockSelectedDeviceWithTouchID()
                                }
                            } else {
                                Button("Register Passcode with Touch ID…") {
                                    vm.showPasscodeEnrollSheet = true
                                }
                            }
                            Button("Enter Passcode Manually…") {
                                showManualUnlockSheet = true
                            }
                            Divider()
                            Toggle("Always on Top", isOn: $isAlwaysOnTop)
                        } label: {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 26, height: 26)
                                .contentShape(Circle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .frame(width: 26, height: 26)
                        .help("Mirror Options")

                        Button {
                            session.sendKeyTap(4) // KEYCODE_BACK
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 26, height: 26)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.glass)
                        .help("Back")

                        Button {
                            if let dev = vm.selectedDevice {
                                Task {
                                    try? await vm.service.triggerService(serial: dev.serial, action: .expandNotifications)
                                }
                            }
                        } label: {
                            Image(systemName: "bell.badge")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 26, height: 26)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.glass)
                        .help("Notifications")

                        Button {
                            if let dev = vm.selectedDevice {
                                Task {
                                    try? await vm.service.triggerService(serial: dev.serial, action: .expandQuickSettings)
                                }
                            }
                        } label: {
                            Image(systemName: "switch.2")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 26, height: 26)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.glass)
                        .help("Control Center")
                    }

                    Spacer(minLength: 2)

                    // Center Segmented Pill (Home + Apps)
                    GlassEffectContainer(spacing: 2) {
                        HStack(spacing: 2) {
                            Button {
                                session.sendKeyTap(3) // KEYCODE_HOME
                            } label: {
                                Label("Home", systemImage: "house")
                                    .font(.system(size: 11, weight: .semibold))
                                    .fixedSize()
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: Capsule())

                            Button {
                                session.sendKeyTap(187) // KEYCODE_APP_SWITCH
                            } label: {
                                Label("Apps", systemImage: "square.stack")
                                    .font(.system(size: 11, weight: .semibold))
                                    .fixedSize()
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: Capsule())

                            Button {
                                session.isAudioMuted.toggle()
                            } label: {
                                Image(systemName: session.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .frame(width: 24, height: 22)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: Capsule())
                            .help(session.isAudioMuted ? "Unmute Phone Audio" : "Mute Phone Audio")
                        }
                        .padding(2)
                        .glassEffect(.regular, in: Capsule())
                    }

                    Spacer(minLength: 2)

                    // Soft-Coral/Red Stop Pill
                    Button(action: onStop) {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .fixedSize()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Color(red: 0.94, green: 0.32, blue: 0.30),
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Stop Mirroring")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .frame(height: 52)

            // 1px Hairline Divider
            Rectangle()
                .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                .frame(height: 1)

            // Lower Edge-to-Edge Interactive Video Viewport
            ZStack {
                Color.black
                VideoViewportRepresentable(session: session)
                if !session.isConnected {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.regular)
                        Text(session.errorMessage ?? "Connecting to \(vm.selectedDevice?.displayName ?? "phone")…")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.85))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                }

                // Touch ID / Manual Unlock Overlay centered when device is locked
                if (vm.isDeviceLocked && !hideLockBanner) || vm.touchIDAlertMessage != nil {
                    lockBannerOverlay
                        .frame(maxWidth: 280)
                        .padding(.horizontal, 20)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                if isDropTargeted {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Drop to Insert or Share into Active App")
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.accentColor, lineWidth: 2)
                    )
                }

                if session.isInputRestricted && !hideInputRestrictedBanner {
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "hand.raised.slash.fill")
                                .foregroundStyle(.orange)
                            Text("Touch & controls blocked — enable \"USB debugging (Security settings)\" in Developer options on your phone.")
                                .font(.caption)
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            Button("Recheck") {
                                Task { await session.checkInputInjectionPermission() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Button {
                                hideInputRestrictedBanner = true
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white.opacity(0.75))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(10)
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDrop(of: [.fileURL, .utf8PlainText, .url], isTargeted: $isDropTargeted) { providers in
            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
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
                            vm.handleMirrorDrop(urls: [resolvedURL])
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier) {
                    provider.loadItem(forTypeIdentifier: UTType.utf8PlainText.identifier, options: nil) { item, _ in
                        let text: String?
                        if let s = item as? String {
                            text = s
                        } else if let data = item as? Data {
                            text = String(data: data, encoding: .utf8)
                        } else {
                            text = nil
                        }
                        guard let text, !text.isEmpty else { return }
                        Task { @MainActor in
                            vm.handleMirrorDrop(droppedText: text)
                        }
                    }
                }
            }
            return true
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .sheet(isPresented: $showManualUnlockSheet) {
            ManualUnlockSheet(vm: vm)
        }
        .task {
            await vm.refreshDeviceLockState()
            if vm.isDeviceLocked && vm.isPasscodeEnrolled && !didAutoPromptTouchID {
                didAutoPromptTouchID = true
                vm.unlockSelectedDeviceWithTouchID()
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { break }
                await vm.refreshDeviceLockState()
                await vm.checkAndHandleInAppAuthPrompt()
            }
        }
        .onChange(of: vm.isDeviceLocked) { _, locked in
            if locked { hideLockBanner = false }
        }
    }

    @ViewBuilder
    private var lockBannerOverlay: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 16) {
                // Hero Touch ID + Lock Badge
                ZStack(alignment: .bottomTrailing) {
                    Circle()
                        .fill(Color.black.opacity(0.42))
                        .frame(width: 64, height: 64)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )
                        .overlay(
                            Image(systemName: "touchid")
                                .font(.system(size: 36, weight: .regular))
                                .foregroundStyle(.white.opacity(0.92))
                        )

                    Image(systemName: "lock.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(white: 0.96), Color(white: 0.68)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                        .offset(x: 4, y: 2)
                }
                .padding(.top, 4)

                Text("Device Locked")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)

                if let alert = vm.touchIDAlertMessage {
                    Text(alert)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Primary Apple-Blue Pill Button
                if vm.isPasscodeEnrolled {
                    Button {
                        vm.unlockSelectedDeviceWithTouchID()
                    } label: {
                        HStack(spacing: 8) {
                            if vm.isUnlockingWithTouchID {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "touchid")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            Text("Touch ID to Unlock")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(Color(red: 0.04, green: 0.52, blue: 1.0), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isUnlockingWithTouchID)
                } else {
                    Button {
                        vm.showPasscodeEnrollSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "touchid")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Set Up Touch ID")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(Color(red: 0.04, green: 0.52, blue: 1.0), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                // Secondary Text Action
                Button("Enter Manually") {
                    showManualUnlockSheet = true
                }
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
                .buttonStyle(.plain)
                .padding(.bottom, 2)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)

            // Subtle Dismiss Button
            Button {
                hideLockBanner = true
                vm.touchIDAlertMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(10)
        }
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black.opacity(0.28))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
    }
}

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

private struct HeaderDragNSView: NSViewRepresentable {
    func makeNSView(context: Context) -> DraggableBackgroundView {
        DraggableBackgroundView()
    }

    func updateNSView(_ nsView: DraggableBackgroundView, context: Context) {}

    final class DraggableBackgroundView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

struct VideoViewportRepresentable: NSViewRepresentable {
    let session: ScrcpySessionManager

    func makeNSView(context: Context) -> VideoCanvasNSView {
        let view = VideoCanvasNSView()
        view.session = session
        return view
    }

    func updateNSView(_ nsView: VideoCanvasNSView, context: Context) {
        nsView.session = session
    }
}

final class VideoCanvasNSView: NSView {
    let displayLayer = AVSampleBufferDisplayLayer()
    weak var session: ScrcpySessionManager?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayer()
    }

    private func setupLayer() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        displayLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(displayLayer)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }

    private var isTouchDown = false
    private var isDragging = false
    private var downLocalPoint: NSPoint = .zero
    private var downMappedPoint: (x: Int32, y: Int32, w: UInt16, h: UInt16)?
    private var lastMappedPoint: (x: Int32, y: Int32, w: UInt16, h: UInt16)?
    private var longPressTimer: Timer?
    private var isTrackpadSwiping = false
    private var swipePoint: (x: Int32, y: Int32, w: UInt16, h: UInt16)?
    private var swipeCurrentX: CGFloat = 0

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resignFirstResponder() -> Bool {
        cancelOrReleaseActiveTouch()
        return super.resignFirstResponder()
    }

    private func mappedPoint(for event: NSEvent) -> (x: Int32, y: Int32, w: UInt16, h: UInt16)? {
        guard let session else { return nil }
        let devW = max(1, session.streamWidth)
        let devH = max(1, session.streamHeight)
        let local = convert(event.locationInWindow, from: nil)
        let boundsW = max(1.0, bounds.width)
        let boundsH = max(1.0, bounds.height)

        let normX = max(0.0, min(1.0, local.x / boundsW))
        let normY = max(0.0, min(1.0, 1.0 - (local.y / boundsH)))

        let devX = Int32(normX * CGFloat(devW - 1))
        let devY = Int32(normY * CGFloat(devH - 1))
        return (devX, devY, UInt16(devW), UInt16(devH))
    }

    private func sendDown(_ pt: (x: Int32, y: Int32, w: UInt16, h: UInt16)) {
        isTouchDown = true
        lastMappedPoint = pt
        session?.sendControl(
            ScrcpyControlEncoder.touchEvent(
                action: ScrcpyControlEncoder.actionDown,
                x: pt.x, y: pt.y,
                screenWidth: pt.w, screenHeight: pt.h,
                pressure: 1.0,
                actionButton: ScrcpyControlEncoder.buttonPrimary,
                buttons: ScrcpyControlEncoder.buttonPrimary
            )
        )
    }

    private func sendUp(_ pt: (x: Int32, y: Int32, w: UInt16, h: UInt16)) {
        isTouchDown = false
        session?.sendControl(
            ScrcpyControlEncoder.touchEvent(
                action: ScrcpyControlEncoder.actionUp,
                x: pt.x, y: pt.y,
                screenWidth: pt.w, screenHeight: pt.h,
                pressure: 0.0,
                actionButton: ScrcpyControlEncoder.buttonPrimary,
                buttons: 0
            )
        )
    }

    private func cancelOrReleaseActiveTouch() {
        longPressTimer?.invalidate()
        longPressTimer = nil
        if isDragging {
            NSCursor.pop()
            isDragging = false
        }
        if isTouchDown, let pt = lastMappedPoint ?? downMappedPoint {
            sendUp(pt)
        }
        downMappedPoint = nil
        lastMappedPoint = nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        cancelOrReleaseActiveTouch()
        guard let pt = mappedPoint(for: event) else { return }

        downLocalPoint = convert(event.locationInWindow, from: nil)
        downMappedPoint = pt
        lastMappedPoint = pt
        isTouchDown = false
        isDragging = false

        // Only engage continuous finger-down if held stationary >= 420ms (long press)
        longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, let startPt = self.downMappedPoint, !self.isTouchDown else { return }
                self.sendDown(startPt)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pt = mappedPoint(for: event) else { return }
        let local = convert(event.locationInWindow, from: nil)
        let dist = hypot(local.x - downLocalPoint.x, local.y - downLocalPoint.y)

        if !isDragging {
            // Suppress micro-jitter < 5pt so normal clicks stay crisp
            guard dist >= 5.0 else { return }
            longPressTimer?.invalidate()
            longPressTimer = nil
            isDragging = true
            NSCursor.closedHand.push()
            if !isTouchDown, let startPt = downMappedPoint {
                sendDown(startPt)
            }
        }

        lastMappedPoint = pt
        session?.sendControl(
            ScrcpyControlEncoder.touchEvent(
                action: ScrcpyControlEncoder.actionMove,
                x: pt.x, y: pt.y,
                screenWidth: pt.w, screenHeight: pt.h,
                pressure: 1.0,
                actionButton: 0,
                buttons: ScrcpyControlEncoder.buttonPrimary
            )
        )
    }

    override func mouseUp(with event: NSEvent) {
        longPressTimer?.invalidate()
        longPressTimer = nil
        let pt = mappedPoint(for: event) ?? lastMappedPoint ?? downMappedPoint

        if isDragging {
            NSCursor.pop()
            isDragging = false
        }

        if isTouchDown {
            if let pt { sendUp(pt) }
        } else if let tapPt = pt {
            // Clean click (< 5pt, < 420ms): send atomic down + up tap so cursor never sticks
            sendDown(tapPt)
            sendUp(tapPt)
        }

        downMappedPoint = nil
        lastMappedPoint = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        session?.sendKeyTap(4) // Right click = Back
    }

    private func finishTrackpadSwipe() {
        guard isTrackpadSwiping, let sp = swipePoint else { return }
        let releasePt = (x: Int32(swipeCurrentX), y: sp.y, w: sp.w, h: sp.h)
        isTrackpadSwiping = false
        swipePoint = nil
        // Hold briefly before ACTION_UP so Android's VelocityTracker decays to zero
        // and snaps to the dragged page without flinging 2+ pages ahead.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
            self?.sendUp(releasePt)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let pt = mappedPoint(for: event) else { return }

        if event.hasPreciseScrollingDeltas {
            if event.momentumPhase != [] {
                finishTrackpadSwipe()
                return
            }

            if event.phase == .ended || event.phase == .cancelled {
                finishTrackpadSwipe()
                return
            }

            // Convert horizontal two-finger trackpad swipes into 1:1 touch drags so Android Home Screen & ViewPagers page smoothly
            if isTrackpadSwiping || (abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.15 && abs(event.scrollingDeltaX) > 1.0) {
                if !isTrackpadSwiping {
                    cancelOrReleaseActiveTouch()
                    let startX = Int32(pt.w / 2)
                    let startPt = (x: startX, y: pt.y, w: pt.w, h: pt.h)
                    isTrackpadSwiping = true
                    swipePoint = startPt
                    swipeCurrentX = CGFloat(startX)
                    sendDown(startPt)
                }

                guard let sp = swipePoint else { return }
                let scaleX = CGFloat(sp.w) / max(1.0, bounds.width)
                let maxTravel = CGFloat(sp.w) * 0.49
                let center = CGFloat(sp.w / 2)
                swipeCurrentX = max(center - maxTravel, min(center + maxTravel, swipeCurrentX + event.scrollingDeltaX * scaleX))
                let moveX = Int32(swipeCurrentX)
                lastMappedPoint = (x: moveX, y: sp.y, w: sp.w, h: sp.h)
                session?.sendControl(
                    ScrcpyControlEncoder.touchEvent(
                        action: ScrcpyControlEncoder.actionMove,
                        x: moveX, y: sp.y,
                        screenWidth: sp.w, screenHeight: sp.h,
                        pressure: 1.0,
                        actionButton: 0,
                        buttons: ScrcpyControlEncoder.buttonPrimary
                    )
                )
                return
            }
        }

        let divisor: CGFloat = event.hasPreciseScrollingDeltas ? 1200.0 : 28.0
        let rawH = -event.scrollingDeltaX / divisor
        let rawV = event.scrollingDeltaY / divisor
        let maxStep: Float = event.hasPreciseScrollingDeltas ? 0.08 : 0.25
        let hScroll = Float(max(CGFloat(-maxStep), min(CGFloat(maxStep), rawH)))
        let vScroll = Float(max(CGFloat(-maxStep), min(CGFloat(maxStep), rawV)))
        guard abs(hScroll) > 0.0004 || abs(vScroll) > 0.0004 else { return }
        session?.sendControl(
            ScrcpyControlEncoder.scrollEvent(
                x: pt.x, y: pt.y,
                screenWidth: pt.w, screenHeight: pt.h,
                hScroll: hScroll,
                vScroll: vScroll
            )
        )
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command),
           let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "v":
                if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
                    session?.sendControl(ScrcpyControlEncoder.setClipboard(text: text, paste: true))
                } else {
                    session?.sendKeyTap(279) // KEYCODE_PASTE
                }
                return
            case "c":
                session?.sendKeyTap(278) // KEYCODE_COPY
                return
            case "x":
                session?.sendKeyTap(277) // KEYCODE_CUT
                return
            default:
                break
            }
        }
        switch event.keyCode {
        case 53: // Escape -> Back
            session?.sendKeyTap(4)
        case 36, 76: // Return / Enter
            session?.sendKeyTap(66)
        case 51: // Backspace
            session?.sendKeyTap(67)
        case 123: // Left
            session?.sendKeyTap(21)
        case 124: // Right
            session?.sendKeyTap(22)
        case 125: // Down
            session?.sendKeyTap(20)
        case 126: // Up
            session?.sendKeyTap(19)
        default:
            super.keyDown(with: event)
        }
    }
}
