import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var keepRunningInBackground = UserDefaults.standard.object(forKey: "runInBackground") as? Bool ?? true
    var allowExplicitQuit = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !keepRunningInBackground
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if keepRunningInBackground && !allowExplicitQuit {
            for win in sender.windows where win.canBecomeMain {
                win.orderOut(nil)
            }
            sender.setActivationPolicy(.accessory)
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sender.setActivationPolicy(.regular)
        if !flag {
            for window in sender.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
                break
            }
            sender.activate(ignoringOtherApps: true)
        }
        return true
    }
}

@main
struct AndroidMirrorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var vm = PhoneViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Android Mirror", id: "main") {
            ContentView(vm: vm)
                .onAppear {
                    appDelegate.keepRunningInBackground = vm.runInBackground
                }
                .onChange(of: vm.runInBackground) { _, newValue in
                    appDelegate.keepRunningInBackground = newValue
                }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 980, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Mirror Phone Screen") {
                    vm.mirrorPhoneScreen()
                }
                .keyboardShortcut("m", modifiers: [.command])
                .disabled(vm.selectedDevice?.isReady != true)

                Button("Connect Phone…") {
                    vm.showConnectSheet = true
                }
                .keyboardShortcut("k", modifiers: [.command])

                Button("Refresh Devices") {
                    Task { await vm.refreshDevices(loadAppsIfReady: true) }
                }
                .keyboardShortcut("r", modifiers: [.command])

                Divider()

                Button("Take Screenshot to Desktop") {
                    vm.takeScreenshot()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(vm.selectedDevice?.isReady != true)
            }

            CommandGroup(replacing: .appSettings) {
                Button("Open Android Mirror…") {
                    if let mainWin = NSApp.windows.first(where: { $0.title == "Android Mirror" }) {
                        mainWin.makeKeyAndOrderFront(nil)
                    } else {
                        openWindow(id: "main")
                    }
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut(",", modifiers: [.command])
            }
        }

        Window("Continuity Camera Controls", id: "camera-controls") {
            CameraControlsHUD(vm: vm)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.bottom)

        MenuBarExtra {
            MenuBarPopoverView(
                vm: vm,
                onOpenMainWindow: {
                    NSApp.setActivationPolicy(.regular)
                    if let mainWin = NSApp.windows.first(where: { $0.title == "Android Mirror" }) {
                        mainWin.makeKeyAndOrderFront(nil)
                    } else {
                        openWindow(id: "main")
                    }
                    NSApp.activate(ignoringOtherApps: true)
                },
                onExplicitQuit: {
                    appDelegate.allowExplicitQuit = true
                    NSApplication.shared.terminate(nil)
                }
            )
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                if let device = vm.selectedDevice, device.isReady, let level = device.batteryLevel {
                    Text("\(level)%")
                        .monospacedDigit()
                    if device.isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9))
                    }
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarPopoverView: View {
    @ObservedObject var vm: PhoneViewModel
    let onOpenMainWindow: () -> Void
    let onExplicitQuit: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Top Status Pill Header
            HStack(spacing: 8) {
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)

                if let device = vm.selectedDevice {
                    let pct = device.batteryLevel.map { " • \($0)%" } ?? ""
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
                            HStack(spacing: 4) {
                                Text("\(device.displayName)\(pct)")
                                    .font(.system(size: 13, weight: .semibold))
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .menuStyle(.borderlessButton)
                    } else {
                        Text("\(device.displayName)\(pct)")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Circle()
                        .fill(device.isReady ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)

                    Image(systemName: batterySymbol(level: device.batteryLevel, charging: device.isCharging))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)

                    Image(systemName: device.isWireless ? "wifi" : "cable.connector")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Text("No Device Connected")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        Task { await vm.connectWireless() }
                    } label: {
                        Text("Reconnect")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.2), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Reconnect to \(vm.wirelessAddress)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.bottom, 4)

            if vm.selectedDevice?.isReady == true && !vm.pinnedApps.isEmpty {
                HStack(spacing: 8) {
                    ForEach(vm.pinnedApps.prefix(5)) { app in
                        Button {
                            dismiss()
                            NSApp.setActivationPolicy(.regular)
                            vm.openApp(app)
                        } label: {
                            Group {
                                if let icon = vm.appIcons[app.packageName] {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    Image(systemName: "app.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 30, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("Open \(app.name)")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.bottom, 4)
            }

            // Group 1: Core Actions
            menuRow(icon: "airplayvideo", title: "Mirror Screen", disabled: vm.selectedDevice?.isReady != true) {
                dismiss()
                NSApp.setActivationPolicy(.regular)
                vm.mirrorPhoneScreen()
            }
            menuRow(icon: "iphone.slash", title: "Mirror with Screen Off", disabled: vm.selectedDevice?.isReady != true) {
                dismiss()
                NSApp.setActivationPolicy(.regular)
                vm.mirrorPhoneScreen(forceScreenOff: true)
            }
            menuRow(
                icon: vm.isDeviceLocked ? "lock.open" : "lock.fill",
                title: vm.isDeviceLocked ? "Unlock Device" : "Lock Device",
                disabled: vm.selectedDevice?.isReady != true
            ) {
                dismiss()
                if vm.isDeviceLocked {
                    if vm.isPasscodeEnrolled {
                        vm.unlockSelectedDeviceWithTouchID()
                    } else {
                        NSApp.setActivationPolicy(.regular)
                        vm.mirrorPhoneScreen()
                    }
                } else {
                    vm.lockSelectedDevice()
                }
            }
            menuRow(icon: "camera.viewfinder", title: "Take Screenshot", disabled: vm.selectedDevice?.isReady != true) {
                dismiss()
                vm.takeScreenshot()
            }

            Divider().padding(.vertical, 4)

            // Group 2: Continuity Features (with Checkmarks)
            menuRow(
                icon: "video",
                title: "Continuity Camera",
                isChecked: vm.isCameraRunning || vm.isHeadlessCameraRunning,
                disabled: vm.selectedDevice?.isReady != true
            ) {
                if vm.isCameraRunning || vm.isHeadlessCameraRunning {
                    vm.stopContinuityCamera()
                } else {
                    vm.startContinuityCamera(headless: true)
                }
            }
            menuRow(
                icon: vm.cameraTorch ? "flashlight.on.fill" : "flashlight.off.fill",
                title: "Flashlight",
                isChecked: vm.cameraTorch,
                disabled: vm.selectedDevice?.isReady != true
            ) {
                vm.toggleCameraTorch()
            }
            menuRow(
                icon: "doc.on.clipboard",
                title: "Universal Clipboard",
                isChecked: vm.universalClipboardEnabled,
                disabled: vm.selectedDevice?.isReady != true
            ) {
                vm.universalClipboardEnabled.toggle()
            }

            Divider().padding(.vertical, 4)

            // Group 3: Utilities
            menuRow(icon: "arrow.triangle.2.circlepath", title: "Refresh Devices") {
                Task { await vm.refreshDevices(loadAppsIfReady: true) }
            }
            menuRow(icon: "gearshape", title: "Settings…") {
                dismiss()
                onOpenMainWindow()
            }

            Divider().padding(.vertical, 4)

            // Footer: Quit
            menuRow(icon: "rectangle.portrait.and.arrow.right", title: "Quit Android Mirror") {
                onExplicitQuit()
            }
        }
        .padding(10)
        .frame(width: 270)
        .task {
            await vm.refreshDeviceLockState()
        }
    }

    private func menuRow(
        icon: String,
        title: String,
        isChecked: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 18, alignment: .center)
                Text(title)
                    .font(.system(size: 13.5, weight: .regular))
                Spacer()
                if isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(MenuPopoverRowStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1.0)
    }

    private func batterySymbol(level: Int?, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        guard let level else { return "battery.50percent" }
        switch level {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

private struct MenuPopoverRowStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(configuration.isPressed ? Color.primary.opacity(0.14) : (isHovered ? Color.primary.opacity(0.08) : .clear))
            )
            .onHover { isHovered = $0 }
    }
}
