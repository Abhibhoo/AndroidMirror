import SwiftUI
import AppKit
import AVFoundation

@MainActor
final class ContinuityCameraWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var viewModel: PhoneViewModel?
    private var sessionManager: ScrcpySessionManager?
    private weak var displayView: CameraDisplayNSView?
    private var headlessDisplayLayer: AVSampleBufferDisplayLayer?
    private var restartTask: Task<Void, Never>?
    private var activityToken: NSObjectProtocol?

    private let headerTotalHeight: CGFloat = 53
    private var streamAspect: CGFloat = 16.0 / 9.0
    private var isStoppingIntentionally = false
    private var lastSerial: String?
    private var lastConfig: ScrcpyCameraConfig?
    private var lastMirrored: Bool = false
    private var lastAlwaysOnTop: Bool = false
    private var lastHeadless: Bool = false
    private var reconnectAttempts: Int = 0

    init(viewModel: PhoneViewModel) {
        self.viewModel = viewModel
    }

    func startOrRestartCamera(serial: String, config: ScrcpyCameraConfig, mirrored: Bool, alwaysOnTop: Bool, headless: Bool = false) {
        guard let vm = viewModel else { return }

        lastSerial = serial
        lastConfig = config
        lastMirrored = mirrored
        lastAlwaysOnTop = alwaysOnTop
        lastHeadless = headless
        isStoppingIntentionally = false
        CMIOSinkPublisher.shared.setTargetFacing(config.facing)

        if activityToken == nil {
            activityToken = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled],
                reason: "Continuity Camera Streaming"
            )
        }

        if headless {
            if window != nil {
                isStoppingIntentionally = true
                closeWindowOnly()
                isStoppingIntentionally = false
            }
            if headlessDisplayLayer == nil {
                headlessDisplayLayer = AVSampleBufferDisplayLayer()
            }
        } else {
            headlessDisplayLayer = nil
            if window == nil {
                createWindow(vm: vm, mirrored: mirrored, alwaysOnTop: alwaysOnTop)
            } else {
                window?.level = alwaysOnTop ? .floating : .normal
                window?.makeKeyAndOrderFront(nil)
                displayView?.setMirrored(mirrored)
            }
        }

        // Reuse existing window & displayLayer so switching front/rear camera never closes the window or hides controls
        restartTask?.cancel()
        let hadActiveSession = (sessionManager != nil)
        sessionManager?.onSessionEnded = nil
        sessionManager?.stop()
        sessionManager = nil

        restartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if hadActiveSession {
                // Give Android's Camera2 service ~320ms to finish releasing the previous camera session
                try? await Task.sleep(for: .milliseconds(320))
            }
            guard !Task.isCancelled else { return }

            let targetLayer: AVSampleBufferDisplayLayer?
            if headless {
                targetLayer = self.headlessDisplayLayer
            } else if let win = self.window, let contentView = win.contentView {
                contentView.layoutSubtreeIfNeeded()
                if self.displayView == nil {
                    self.displayView = self.findDisplayView(in: contentView)
                }
                if let dv = self.displayView {
                    dv.setMirrored(mirrored)
                    dv.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: false, completionHandler: nil)
                    targetLayer = dv.displayLayer
                } else {
                    targetLayer = nil
                }
            } else {
                targetLayer = nil
            }

            guard let layer = targetLayer else { return }

            let session = ScrcpySessionManager(adbService: vm.service)
            self.sessionManager = session

            session.onDimensionsChanged = { [weak self] w, h in
                Task { @MainActor in
                    self?.reconnectAttempts = 0
                    if !(self?.lastHeadless ?? true) {
                        self?.updateAspectRatio(width: w, height: h)
                    }
                }
            }
            session.onSessionEnded = { [weak self, weak session] in
                Task { @MainActor in
                    guard let self, self.sessionManager === session else { return }
                    self.handleUnexpectedSessionEnd()
                }
            }

            session.start(
                serial: serial,
                displayLayer: layer,
                turnScreenOff: false,
                stayAwake: true,
                windowTitle: "Continuity Camera (\(config.facing.title))",
                cameraConfig: config
            )
        }
    }

    func setMirrored(_ mirrored: Bool) {
        lastMirrored = mirrored
        displayView?.setMirrored(mirrored)
    }

    private func handleUnexpectedSessionEnd() {
        guard !isStoppingIntentionally,
              (window != nil || lastHeadless),
              let serial = lastSerial,
              let config = lastConfig,
              reconnectAttempts < 8 else {
            stopCamera()
            viewModel?.isCameraRunning = false
            viewModel?.isHeadlessCameraRunning = false
            return
        }
        reconnectAttempts += 1
        startOrRestartCamera(
            serial: serial,
            config: config,
            mirrored: lastMirrored,
            alwaysOnTop: lastAlwaysOnTop,
            headless: lastHeadless
        )
    }

    func stopCamera() {
        isStoppingIntentionally = true
        reconnectAttempts = 0
        restartTask?.cancel()
        restartTask = nil
        sessionManager?.onSessionEnded = nil
        sessionManager?.stop()
        sessionManager = nil
        headlessDisplayLayer = nil
        CMIOSinkPublisher.shared.stop()
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
        closeWindowOnly()
        isStoppingIntentionally = false
    }

    private func createWindow(vm: PhoneViewModel, mirrored: Bool, alwaysOnTop: Bool) {
        let initialWidth: CGFloat = 520
        let initialVideoH = round(initialWidth / streamAspect)
        let totalH = headerTotalHeight + initialVideoH

        let newWindow = NSWindow(
            contentRect: NSRect(x: 200, y: 180, width: initialWidth, height: totalH),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.titleVisibility = .hidden
        newWindow.titlebarAppearsTransparent = true
        newWindow.standardWindowButton(.closeButton)?.isHidden = true
        newWindow.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newWindow.standardWindowButton(.zoomButton)?.isHidden = true
        newWindow.isReleasedWhenClosed = false
        newWindow.isOpaque = false
        newWindow.backgroundColor = .clear
        newWindow.hasShadow = true
        newWindow.level = alwaysOnTop ? .floating : .normal
        newWindow.minSize = NSSize(width: 340, height: headerTotalHeight + 220)
        newWindow.delegate = self

        let rootView = ContinuityCameraContentView(vm: vm, initialMirrored: mirrored)
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = 14
        hosting.layer?.masksToBounds = true
        newWindow.contentView = hosting

        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        hosting.layoutSubtreeIfNeeded()
        self.window = newWindow
        self.displayView = findDisplayView(in: hosting)
    }

    private func closeWindowOnly() {
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        displayView = nil
    }

    private func updateAspectRatio(width: Int, height: Int) {
        guard width > 0, height > 0, let win = window else { return }
        let newAspect = CGFloat(width) / CGFloat(height)
        self.streamAspect = newAspect

        var frame = win.frame
        let targetW: CGFloat = newAspect < 1.0 ? min(frame.width, 380) : max(frame.width, 480)
        let clampedW = max(340, targetW)
        let targetContentH = headerTotalHeight + round(clampedW / newAspect)
        let deltaH = targetContentH - frame.height
        frame.size = NSSize(width: clampedW, height: targetContentH)
        frame.origin.y -= deltaH
        win.setFrame(frame, display: true, animate: true)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let clampedW = max(340, frameSize.width)
        let lockedH = headerTotalHeight + round(clampedW / streamAspect)
        return NSSize(width: clampedW, height: lockedH)
    }

    func windowWillClose(_ notification: Notification) {
        guard !isStoppingIntentionally else { return }
        isStoppingIntentionally = true
        restartTask?.cancel()
        restartTask = nil
        sessionManager?.onSessionEnded = nil
        sessionManager?.stop()
        sessionManager = nil
        CMIOSinkPublisher.shared.stop()
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
        window = nil
        displayView = nil
        viewModel?.isCameraRunning = false
    }

    private func findDisplayView(in view: NSView) -> CameraDisplayNSView? {
        if let v = view as? CameraDisplayNSView { return v }
        for sub in view.subviews {
            if let found = findDisplayView(in: sub) {
                return found
            }
        }
        return nil
    }
}

// MARK: - Unified Continuity Camera Window View

private struct ContinuityCameraContentView: View {
    @ObservedObject var vm: PhoneViewModel
    let initialMirrored: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Unified Translucent Header Toolbar (draggable anywhere on background)
            ZStack {
                VisualEffectView(material: .headerView, blendingMode: .withinWindow)
                CameraHeaderDragNSView()

                HStack(spacing: 6) {
                    // Front / Rear Camera Switch
                    Button {
                        vm.switchCameraFacing()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                            Text(vm.cameraFacing == .back ? "Rear" : "Front")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(.glass)
                    .help("Switch Front / Rear Camera")

                    // Torch Toggle (Rear camera)
                    Button {
                        vm.toggleCameraTorch()
                    } label: {
                        Image(systemName: vm.cameraTorch ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(vm.cameraTorch ? .yellow : .primary)
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.glass)
                    .disabled(vm.cameraFacing != .back)
                    .help("Toggle Flashlight")

                    // Horizontal Mirror Toggle
                    Button {
                        vm.toggleCameraMirror()
                    } label: {
                        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(vm.cameraMirrored ? .cyan : .primary)
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.glass)
                    .help("Mirror Camera Horizontally")

                    // Rotate 90°
                    Button {
                        vm.rotateCamera90()
                    } label: {
                        Image(systemName: "rotate.right.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.glass)
                    .help("Rotate Camera 90°")

                    // Resolution Menu
                    Menu {
                        Button("1080p (1920×1080)") {
                            vm.cameraResolution = "1920x1080"
                            if vm.isCameraRunning { vm.startContinuityCamera() }
                        }
                        Button("720p (1280×720)") {
                            vm.cameraResolution = "1280x720"
                            if vm.isCameraRunning { vm.startContinuityCamera() }
                        }
                        Button("Auto") {
                            vm.cameraResolution = ""
                            if vm.isCameraRunning { vm.startContinuityCamera() }
                        }
                    } label: {
                        Text(vm.cameraResolution == "1280x720" ? "720p" : (vm.cameraResolution.isEmpty ? "Auto" : "1080p"))
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(height: 26)
                    .help("Camera Resolution")

                    Spacer(minLength: 6)

                    // Stop Camera Pill
                    Button {
                        vm.stopContinuityCamera()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("Stop")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color(red: 0.96, green: 0.28, blue: 0.26), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Stop Continuity Camera")
                }
                .padding(.horizontal, 10)
            }
            .frame(height: 52)

            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.65))
                .frame(height: 1)

            // Video Canvas
            CameraDisplayHostView(initialMirrored: initialMirrored)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - AppKit Video Layer & Header Drag Helpers

private struct CameraDisplayHostView: NSViewRepresentable {
    let initialMirrored: Bool

    func makeNSView(context: Context) -> CameraDisplayNSView {
        let view = CameraDisplayNSView()
        view.setMirrored(initialMirrored)
        return view
    }

    func updateNSView(_ nsView: CameraDisplayNSView, context: Context) {}
}

final class CameraDisplayNSView: NSView {
    let displayLayer = AVSampleBufferDisplayLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }

    func setMirrored(_ mirrored: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.transform = mirrored ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        CATransaction.commit()
    }
}

private struct CameraHeaderDragNSView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DraggableCameraBarView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DraggableCameraBarView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}
