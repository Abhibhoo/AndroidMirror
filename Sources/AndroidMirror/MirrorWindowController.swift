import SwiftUI
import AppKit
import AVFoundation

@MainActor
final class MirrorWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var viewModel: PhoneViewModel?
    private var sessionManager: ScrcpySessionManager?

    private let headerTotalHeight: CGFloat = 53 // 52pt compact toolbar + 1px divider
    private var streamAspect: CGFloat = 484.0 / 1080.0
    private var isAlwaysOnTop = false {
        didSet {
            window?.level = isAlwaysOnTop ? .floating : .normal
        }
    }
    private var isPhoneScreenOff = false
    private var onClosed: (() -> Void)?

    init(viewModel: PhoneViewModel) {
        self.viewModel = viewModel
    }

    func startMirroring(
        serial: String,
        turnScreenOff: Bool,
        stayAwake: Bool,
        alwaysOnTop: Bool,
        title: String? = nil,
        appPackage: String? = nil,
        useVirtualDisplay: Bool = false,
        virtualDisplaySize: String = "",
        onClosed: (() -> Void)? = nil
    ) {
        guard let vm = viewModel else { return }
        stopMirroring()

        self.onClosed = onClosed
        self.isAlwaysOnTop = alwaysOnTop
        self.isPhoneScreenOff = turnScreenOff

        let session = ScrcpySessionManager(adbService: vm.service)
        self.sessionManager = session

        let contentWidth: CGFloat = 360
        let videoHeight = round(contentWidth / streamAspect)
        let totalHeight = headerTotalHeight + videoHeight

        let newWindow = NSWindow(
            contentRect: NSRect(x: 160, y: 120, width: contentWidth, height: totalHeight),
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
        newWindow.minSize = NSSize(width: 280, height: headerTotalHeight + 480)
        newWindow.delegate = self

        let rootView = MirrorContentView(
            vm: vm,
            session: session,
            isAlwaysOnTop: Binding(
                get: { [weak self] in self?.isAlwaysOnTop ?? false },
                set: { [weak self] in self?.isAlwaysOnTop = $0 }
            ),
            isPhoneScreenOff: Binding(
                get: { [weak self] in self?.isPhoneScreenOff ?? false },
                set: { [weak self] in self?.isPhoneScreenOff = $0 }
            ),
            onResize1to1: { [weak self] in self?.resizeToDefaultFit() },
            onStop: { [weak self] in self?.stopMirroring() }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = 14
        hosting.layer?.masksToBounds = true
        newWindow.contentView = hosting

        session.onDimensionsChanged = { [weak self] w, h in
            Task { @MainActor in
                self?.updateAspectRatio(width: w, height: h)
            }
        }
        session.onSessionEnded = { [weak self] in
            Task { @MainActor in
                self?.closeWindowOnly()
            }
        }

        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        hosting.layoutSubtreeIfNeeded()
        self.window = newWindow

        // Locate the VideoCanvasNSView's displayLayer after hosting lays out
        DispatchQueue.main.async { [weak self] in
            guard let self, let contentView = newWindow.contentView else { return }
            contentView.layoutSubtreeIfNeeded()
            if let videoView = self.findVideoCanvas(in: contentView) {
                session.start(
                    serial: serial,
                    displayLayer: videoView.displayLayer,
                    turnScreenOff: turnScreenOff,
                    stayAwake: stayAwake,
                    windowTitle: title,
                    appPackage: appPackage,
                    useVirtualDisplay: useVirtualDisplay,
                    virtualDisplaySize: virtualDisplaySize
                )
            }
        }
    }

    func stopMirroring() {
        sessionManager?.stop()
        sessionManager = nil
        closeWindowOnly()
        let closed = onClosed
        onClosed = nil
        closed?()
    }

    private func closeWindowOnly() {
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
    }

    private func updateAspectRatio(width: Int, height: Int) {
        guard width > 0, height > 0, let win = window else { return }
        let newAspect = CGFloat(width) / CGFloat(height)
        self.streamAspect = newAspect

        var frame = win.frame
        let currentW = max(280, frame.width)
        let targetContentH = headerTotalHeight + round(currentW / newAspect)
        let deltaH = targetContentH - frame.height
        frame.size.height = targetContentH
        frame.origin.y -= deltaH
        win.setFrame(frame, display: true, animate: true)
    }

    private func resizeToDefaultFit() {
        guard let win = window else { return }
        let targetW: CGFloat = streamAspect > 1.0 ? 720 : 360
        let targetH = headerTotalHeight + round(targetW / streamAspect)
        var frame = win.frame
        let deltaH = targetH - frame.height
        frame.size = NSSize(width: targetW, height: targetH)
        frame.origin.y -= deltaH
        win.setFrame(frame, display: true, animate: true)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let clampedW = max(280, frameSize.width)
        let lockedH = headerTotalHeight + round(clampedW / streamAspect)
        return NSSize(width: clampedW, height: lockedH)
    }

    func windowWillClose(_ notification: Notification) {
        sessionManager?.stop()
        sessionManager = nil
        window = nil
        let closed = onClosed
        onClosed = nil
        closed?()
    }

    private func findVideoCanvas(in view: NSView) -> VideoCanvasNSView? {
        if let v = view as? VideoCanvasNSView { return v }
        for sub in view.subviews {
            if let found = findVideoCanvas(in: sub) {
                return found
            }
        }
        return nil
    }
}
