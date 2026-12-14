import SwiftUI
import AppKit

@MainActor
final class TopRightCallPanelController {
    private var window: NSWindow?
    private weak var viewModel: PhoneViewModel?

    init(viewModel: PhoneViewModel) {
        self.viewModel = viewModel
    }

    func show() {
        guard let vm = viewModel else { return }
        if let existing = window {
            positionTopRight(existing)
            existing.orderFrontRegardless()
            return
        }

        let content = TopRightCallPopupView(vm: vm) { [weak self] in
            self?.hide()
        }
        let hostingView = NSHostingView(rootView: content)
        let width: CGFloat = 390
        let height: CGFloat = 136
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        newWindow.contentView = hostingView
        newWindow.isReleasedWhenClosed = false
        newWindow.level = .statusBar
        newWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        newWindow.isOpaque = false
        newWindow.backgroundColor = .clear
        newWindow.hasShadow = true
        newWindow.isMovableByWindowBackground = true

        positionTopRight(newWindow)
        newWindow.orderFrontRegardless()
        self.window = newWindow
    }

    func hide() {
        window?.orderOut(nil)
        window = nil
    }

    private func positionTopRight(_ window: NSWindow) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = window.frame.size
        let origin = NSPoint(
            x: screenFrame.maxX - size.width - 16,
            y: screenFrame.maxY - size.height - 12
        )
        window.setFrameOrigin(origin)
    }
}

struct TopRightCallPopupView: View {
    @ObservedObject var vm: PhoneViewModel
    let onClose: () -> Void

    private var isRinging: Bool {
        vm.callInfo.state == .ringing || (vm.isPreviewCallActive && vm.callInfo.state == .idle)
    }

    private var callerName: String {
        if vm.isPreviewCallActive && vm.callInfo.state == .idle {
            return "Incoming Call"
        }
        let number = vm.callInfo.number
        if number.isEmpty { return "Unknown Caller" }
        let digits = String(number.filter(\.isNumber).suffix(9))
        if !digits.isEmpty, let match = vm.contacts.first(where: { String($0.number.filter(\.isNumber).suffix(9)) == digits }) {
            return match.name
        }
        return number
    }

    private var callerInitials: String {
        let words = callerName.split(separator: " ")
        if words.count >= 2 {
            return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
        }
        return String(callerName.prefix(1)).uppercased()
    }

    private var subtitleText: String {
        let deviceName = vm.selectedDevice?.displayName ?? "your phone"
        if vm.isCallOnHold {
            return "on hold • \(deviceName)"
        }
        if vm.callInfo.state == .offhook {
            return "in call • from \(deviceName)"
        }
        return "from \(deviceName)"
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                // Contact Avatar with tiny phone badge
                ZStack(alignment: .bottomTrailing) {
                    Circle()
                        .fill(Color.secondary.opacity(0.45))
                        .frame(width: 44, height: 44)
                        .overlay {
                            Text(callerInitials)
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.white)
                        }

                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Color.black.opacity(0.85), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
                        .offset(x: 2, y: 2)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(callerName)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                    Text(subtitleText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                // Stacked green Answer / red Decline pills (Apple Continuity style)
                VStack(spacing: 6) {
                    if isRinging {
                        Button {
                            vm.answerCall()
                        } label: {
                            Image(systemName: "phone.fill")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 72, height: 26)
                                .background(Color.green, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        vm.endCall()
                        onClose()
                    } label: {
                        Image(systemName: "phone.down.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 26)
                            .background(Color.red, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Quick In-Call Controls row
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    CallPopupMiniButton(
                        title: "Speaker",
                        symbol: vm.isSpeakerOn ? "speaker.wave.3.fill" : "speaker.wave.1.fill",
                        isActive: vm.isSpeakerOn,
                        activeColor: .blue
                    ) {
                        vm.toggleSpeaker()
                    }

                    CallPopupMiniButton(
                        title: vm.isCallMuted ? "Unmute" : "Mute",
                        symbol: vm.isCallMuted ? "mic.slash.fill" : "mic.fill",
                        isActive: vm.isCallMuted,
                        activeColor: .orange
                    ) {
                        vm.toggleMuteCall()
                    }

                    CallPopupMiniButton(
                        title: vm.isCallOnHold ? "Resume" : "Hold",
                        symbol: vm.isCallOnHold ? "play.fill" : "pause.fill",
                        isActive: vm.isCallOnHold,
                        activeColor: .purple
                    ) {
                        vm.toggleHold()
                    }

                    CallPopupMiniButton(
                        title: "Screen",
                        symbol: "iphone.gen3",
                        isActive: false,
                        activeColor: .accentColor
                    ) {
                        vm.mirrorPhoneScreen()
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 378)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(6)
    }
}

private struct CallPopupMiniButton: View {
    let title: String
    let symbol: String
    let isActive: Bool
    let activeColor: Color
    let action: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isActive ? activeColor : .primary)
                Text(title)
                    .font(.caption2.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(shape)
        }
        .buttonStyle(TactileGlassButtonStyle(shape: shape))
    }
}
