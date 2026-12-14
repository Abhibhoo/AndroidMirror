import SwiftUI
import AppKit
import UserNotifications

struct WelcomeSetupView: View {
    enum Step: Int, CaseIterable {
        case welcome = 1
        case permissions = 2
        case features = 3
        case summary = 4

        var title: String {
            switch self {
            case .welcome: return "Welcome"
            case .permissions: return "Permissions & Tools"
            case .features: return "Features & Security"
            case .summary: return "All Set"
            }
        }
    }

    @ObservedObject var vm: PhoneViewModel
    @State private var step: Step = .welcome

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    switch step {
                    case .welcome: welcomeStep
                    case .permissions: permissionsStep
                    case .features: featuresStep
                    case .summary: summaryStep
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 26)
                .frame(maxWidth: .infinity)
            }

            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            vm.refreshSetupDiagnostics()
        }
        .onChange(of: step) { _, newStep in
            if newStep == .permissions || newStep == .features || newStep == .summary {
                vm.refreshSetupDiagnostics()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if step == .permissions {
                vm.refreshSetupDiagnostics()
            }
        }
    }

    // MARK: - Header & Footer

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Android Mirror Setup")
                    .font(.headline)
                Spacer()
                Text("Step \(step.rawValue) of \(Step.allCases.count) · \(step.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(step.rawValue), total: Double(Step.allCases.count))
                .progressViewStyle(.linear)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        HStack {
            if step != .welcome {
                Button("Back") {
                    if let prev = Step(rawValue: step.rawValue - 1) {
                        withAnimation(.snappy(duration: 0.2)) { step = prev }
                    }
                }
                .buttonStyle(.glass)
            }

            Spacer()

            if step == .features {
                Button("Skip") {
                    withAnimation(.snappy(duration: 0.2)) { step = .summary }
                }
                .buttonStyle(.glass)
            }

            Button(primaryCTA) {
                if step == .summary {
                    vm.completeInitialSetupAndOpenDevices()
                } else if let next = Step(rawValue: step.rawValue + 1) {
                    withAnimation(.snappy(duration: 0.2)) { step = next }
                }
            }
            .buttonStyle(.glassProminent)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
    }

    private var primaryCTA: String {
        switch step {
        case .welcome: return "Get Started"
        case .permissions, .features: return "Continue"
        case .summary: return "Finish & Open Devices"
        }
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                        .font(.system(size: 42))
                        .foregroundStyle(.tint)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to Android Mirror")
                        .font(.title2.bold())
                    Text("Use your Android phone seamlessly from your Mac—mirror apps, transfer files, answer calls, reply to notifications, and stream Continuity Camera.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                featureRow(icon: "play.display", title: "Screen Mirroring & Audio", detail: "Low-latency mirroring with trackpad gestures, keyboard input, and Mac speaker audio.")
                featureRow(icon: "square.grid.2x2", title: "Apps, Photos & Files", detail: "Launch Android apps, drag-and-drop files into active apps, and browse photos.")
                featureRow(icon: "bell.badge", title: "Notifications & Quick Reply", detail: "Receive macOS banners with inline reply and dismiss sync.")
                featureRow(icon: "touchid", title: "Touch ID Unlock & Continuity Camera", detail: "Unlock your phone with Mac Touch ID and use your phone camera in FaceTime or Zoom.")
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - Step 2: Mac Permissions & Tools

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Mac Permissions & Tools")
                    .font(.title3.bold())
                Text("Grant macOS permissions so notifications, wireless discovery, and camera streaming work smoothly.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                let isNotifReady = vm.notificationAuthStatus == .authorized || vm.notificationAuthStatus == .provisional
                permissionCard(
                    icon: "bell.badge.fill",
                    title: "macOS Notifications",
                    subtitle: "Required for Android notification banners and inline Quick Reply.",
                    isReady: isNotifReady,
                    statusText: notificationStatusText
                ) {
                    if !isNotifReady {
                        if vm.notificationAuthStatus == .denied {
                            Button("Open Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        } else {
                            Button("Allow Notifications") {
                                vm.requestNotificationsFromSetup()
                            }
                            .buttonStyle(.glassProminent)
                            .controlSize(.small)
                        }
                    }
                }

                permissionCard(
                    icon: "wifi",
                    title: "Local Network Access",
                    subtitle: "macOS may prompt for Local Network permission when discovering Wireless Debugging devices—click Allow.",
                    isReady: true,
                    statusText: "System Prompted"
                ) { EmptyView() }

                permissionCard(
                    icon: "terminal.fill",
                    title: "ADB & scrcpy-server",
                    subtitle: "Powers screen mirroring, file transfer, and device control.",
                    isReady: vm.hasADBInstalled && vm.hasScrcpyServerAvailable,
                    statusText: (vm.hasADBInstalled && vm.hasScrcpyServerAvailable) ? "Ready" : "Missing"
                ) { EmptyView() }

                permissionCard(
                    icon: "video.fill",
                    title: "Continuity Virtual Camera",
                    subtitle: "Exposes Android Mirror (Rear / Front) to Photo Booth, Zoom, and FaceTime.",
                    isReady: vm.isVirtualCameraActive,
                    statusText: vm.isVirtualCameraActive ? "Active" : "Optional"
                ) {
                    Button("Refresh") {
                        vm.refreshSetupDiagnostics()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Step 3: Features & Phone Permissions

    private var featuresStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Features & Phone Permissions")
                    .font(.title3.bold())
                Text("Configure Touch ID unlocking, clipboard sync, and verify remote touch permissions.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                permissionCard(
                    icon: "touchid",
                    title: "Touch ID Device Unlock",
                    subtitle: "Store your Android PIN/passcode encrypted in macOS Keychain to unlock with Touch ID.",
                    isReady: vm.isPasscodeEnrolled,
                    statusText: vm.isPasscodeEnrolled ? "Enrolled" : "Not Set"
                ) {
                    if vm.selectedDevice?.isReady == true && !vm.isPasscodeEnrolled {
                        Button("Enroll Passcode…") {
                            vm.showPasscodeEnrollSheet = true
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Universal Clipboard")
                            .font(.headline)
                        Text("Sync copied text and images between your Mac and Android phone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $vm.universalClipboardEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .padding(14)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if let restricted = vm.isRemoteControlRestricted {
                    permissionCard(
                        icon: restricted ? "hand.raised.slash.fill" : "hand.tap.fill",
                        title: "Remote Touch & Key Control",
                        subtitle: restricted
                            ? "Blocked by your phone's OEM security. Enable 'USB debugging (Security settings)' in Developer options."
                            : "Your phone allows remote touch, swipe, and keyboard input.",
                        isReady: !restricted,
                        statusText: restricted ? "Action Needed" : "Allowed"
                    ) {
                        Button("Recheck") {
                            Task { await vm.checkRemoteControlPermission() }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Step 5: Summary

    private var summaryStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 4) {
                    Text("You're All Set")
                        .font(.title3.bold())
                    Text("Android Mirror is configured. Future launches will open directly into mirroring.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 10) {
                summaryRow("Connected Device", vm.selectedDevice?.displayName ?? "None (Connect anytime)")
                summaryRow("Notifications", notificationStatusText)
                summaryRow("Touch ID Unlock", vm.isPasscodeEnrolled ? "Enrolled" : "Manual")
                summaryRow("Universal Clipboard", vm.universalClipboardEnabled ? "Enabled" : "Off")
                summaryRow("Continuity Camera", vm.isVirtualCameraActive ? "Active" : "Not Detected")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - Helpers

    private var notificationStatusText: String {
        switch vm.notificationAuthStatus {
        case .authorized: return "Allowed"
        case .provisional: return "Provisional"
        case .denied: return "Denied"
        default: return "Not Requested"
        }
    }

    private func featureRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func permissionCard<Action: View>(
        icon: String,
        title: String,
        subtitle: String,
        isReady: Bool,
        statusText: String,
        @ViewBuilder action: () -> Action
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(isReady ? .green : .orange)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.headline)
                    Text(statusText)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((isReady ? Color.green : Color.orange).opacity(0.18), in: Capsule())
                        .foregroundStyle(isReady ? .green : .orange)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            action()
        }
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func summaryRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.callout.weight(.medium))
        }
    }
}
