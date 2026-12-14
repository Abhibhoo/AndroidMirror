import SwiftUI
import AppKit

enum RefinedPhoneTab: String, CaseIterable, Identifiable {
    case recents = "Recents"
    case contacts = "Contacts"
    case keypad = "Keypad"
    var id: String { rawValue }
}

private struct DialKeyItem: Identifiable {
    let digit: String
    let letters: String
    let isVoicemail: Bool
    var id: String { digit }

    init(_ digit: String, _ letters: String = "", voicemail: Bool = false) {
        self.digit = digit
        self.letters = letters
        self.isVoicemail = voicemail
    }
}

struct RefinedPhoneDialerView: View {
    @ObservedObject var vm: PhoneViewModel
    @State private var activeTab: RefinedPhoneTab = .keypad
    @State private var selectedContact: PhoneContact?
    @State private var keypadMonitor: Any?
    @Namespace private var tabNamespace

    private let keypadRows: [[DialKeyItem]] = [
        [DialKeyItem("1", "", voicemail: true), DialKeyItem("2", "ABC"), DialKeyItem("3", "DEF")],
        [DialKeyItem("4", "GHI"), DialKeyItem("5", "JKL"), DialKeyItem("6", "MNO")],
        [DialKeyItem("7", "PQRS"), DialKeyItem("8", "TUV"), DialKeyItem("9", "WXYZ")],
        [DialKeyItem("*"), DialKeyItem("0", "+"), DialKeyItem("#")]
    ]

    var body: some View {
        ZStack {
            atmosphericBackdrop

            VStack(spacing: 0) {
                topBar
                    .padding(.top, 14)
                    .padding(.horizontal, 18)

                Group {
                    switch activeTab {
                    case .recents:
                        RecentsTabView(vm: vm)
                    case .contacts:
                        ContactsTabView(vm: vm, selectedContact: $selectedContact)
                    case .keypad:
                        keypadDialerView
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if vm.callInfo.state != .idle {
                VStack {
                    Spacer()
                    floatingCallControlDock
                        .padding(.bottom, 18)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .sheet(item: $selectedContact) { contact in
            ContactDetailEditSheet(vm: vm, contact: contact)
        }
        .onAppear {
            if vm.contacts.isEmpty && vm.recentCalls.isEmpty && vm.selectedDevice?.isReady == true {
                Task { await vm.loadPhoneData() }
            }
        }
    }

    // MARK: - Atmospheric Dark Translucent Backdrop

    private var atmosphericBackdrop: some View {
        ZStack {
            HudVisualEffectBackdrop()

            Color(red: 0.08, green: 0.10, blue: 0.14)
                .opacity(0.72)

            RadialGradient(
                colors: [Color(red: 0.16, green: 0.24, blue: 0.34).opacity(0.45), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 480
            )

            RadialGradient(
                colors: [Color(red: 0.28, green: 0.20, blue: 0.15).opacity(0.32), .clear],
                center: .trailing,
                startRadius: 30,
                endRadius: 460
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - Top Header Bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 80)

            // Centered Segmented Control
            HStack(spacing: 2) {
                ForEach(RefinedPhoneTab.allCases) { tab in
                    let isSelected = activeTab == tab
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            activeTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.65))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.white.opacity(0.14))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                                )
                                .matchedGeometryEffect(id: "RefinedPhoneTabThumb", in: tabNamespace)
                        }
                    }
                }
            }
            .padding(3)
            .background(Color.white.opacity(0.06), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
            )

            Spacer()

            // Top-Right Compact Pills
            HStack(spacing: 8) {
                Button {
                    Task { await vm.loadPhoneData() }
                } label: {
                    Group {
                        if vm.isLoadingPhoneData {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .background(Color.white.opacity(0.07), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                .disabled(vm.selectedDevice?.isReady != true || vm.isLoadingPhoneData)
                .help("Sync Recents & Contacts")

                Button {
                    vm.showTestCallPopup()
                } label: {
                    Label("Call Banner", systemImage: "rectangle.inset.filled.and.person.filled")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .background(Color.white.opacity(0.07), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                .help("Preview Top-Right Call Banner")
            }
        }
    }

    // MARK: - Keypad Dialer View

    private var dialerSubtitle: String {
        if vm.callInfo.state != .idle {
            return "\(vm.callInfo.state.label) • \(vm.selectedDevice?.displayName ?? "Phone")"
        }
        let cleaned = vm.dialNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty {
            let digits = String(cleaned.filter(\.isNumber).suffix(9))
            if !digits.isEmpty,
               let contact = vm.contacts.first(where: { String($0.number.filter(\.isNumber).suffix(9)) == digits }) {
                return "\(contact.name) • Mobile"
            }
            return "Mobile • \(vm.selectedDevice?.displayName ?? "Phone")"
        }
        return vm.selectedDevice?.isReady == true
            ? "Mobile • \(vm.selectedDevice?.displayName ?? "Connected")"
            : "No Phone Connected"
    }

    private var keypadDialerView: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            // Number Readout & Subtitle
            VStack(spacing: 4) {
                ZStack {
                    Text(vm.dialNumber.isEmpty ? "Enter Number" : vm.dialNumber)
                        .font(.system(size: 32, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(vm.dialNumber.isEmpty ? Color.white.opacity(0.32) : Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 44)

                    if !vm.dialNumber.isEmpty {
                        HStack {
                            Spacer()
                            Button {
                                vm.dialNumber.removeLast()
                            } label: {
                                Image(systemName: "delete.left.fill")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .padding(6)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .simultaneousGesture(
                                LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                                    vm.dialNumber = ""
                                }
                            )
                            .help("Delete (Hold to Clear)")
                        }
                        .padding(.trailing, 24)
                    }
                }
                .frame(maxWidth: 340)

                Text(dialerSubtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.bottom, 22)

            // 3 x 4 Glassmorphic Keypad Grid
            VStack(spacing: 14) {
                ForEach(0..<keypadRows.count, id: \.self) { rowIndex in
                    HStack(spacing: 16) {
                        ForEach(keypadRows[rowIndex]) { item in
                            DialPadDiscButton(item: item) {
                                appendDigit(item.digit)
                            } onLongPress: {
                                if item.digit == "0" {
                                    appendDigit("+")
                                }
                            }
                        }
                    }
                }
            }

            // Primary Green Call Button
            Button {
                vm.placeCall()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.19, green: 0.82, blue: 0.35))
                        .frame(width: 68, height: 68)
                        .shadow(color: Color(red: 0.19, green: 0.82, blue: 0.35).opacity(0.45), radius: 14, y: 4)
                    Image(systemName: "phone.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .contentShape(Circle())
            }
            .buttonStyle(ScalePressButtonStyle())
            .disabled(vm.dialNumber.trimmingCharacters(in: .whitespaces).isEmpty || vm.selectedDevice?.isReady != true)
            .opacity(vm.dialNumber.trimmingCharacters(in: .whitespaces).isEmpty ? 0.6 : 1.0)
            .padding(.top, 20)

            Spacer(minLength: vm.callInfo.state != .idle ? 104 : 24)
        }
        .onAppear {
            installKeypadMonitor()
        }
        .onDisappear {
            removeKeypadMonitor()
        }
    }

    private var floatingCallControlDock: some View {
        HStack(spacing: 22) {
            DockCallButton(
                title: "Speaker",
                symbol: "speaker.wave.2.fill",
                tint: vm.isSpeakerOn ? Color.blue.opacity(0.85) : Color.white.opacity(0.14),
                action: { vm.toggleSpeaker() }
            )

            DockCallButton(
                title: vm.isCallMuted ? "Unmute" : "Mute",
                symbol: vm.isCallMuted ? "mic.slash.fill" : "mic.fill",
                tint: vm.isCallMuted ? Color.orange.opacity(0.85) : Color.white.opacity(0.14),
                action: { vm.toggleMuteCall() }
            )

            DockCallButton(
                title: vm.isCallOnHold ? "Resume" : "Hold",
                symbol: vm.isCallOnHold ? "play.fill" : "pause.fill",
                tint: vm.isCallOnHold ? Color.purple.opacity(0.85) : Color.white.opacity(0.14),
                action: { vm.toggleHold() }
            )

            DockCallButton(
                title: "End Call",
                symbol: "phone.down.fill",
                tint: Color(red: 1.0, green: 0.27, blue: 0.23), // #FF453A
                action: { vm.endCall() }
            )
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
        )
    }

    // MARK: - Recents & Contacts Lists (Unified Atmospheric Style)

    private var searchFieldBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.white.opacity(0.5))
            TextField("Search contacts or recent calls", text: $vm.phoneSearchText)
                .textFieldStyle(.plain)
                .foregroundStyle(.white)
            if !vm.phoneSearchText.isEmpty {
                Button { vm.phoneSearchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var recentsListView: some View {
        VStack(spacing: 0) {
            searchFieldBar

            if vm.filteredRecentCalls.isEmpty {
                ContentUnavailableView(
                    vm.recentCalls.isEmpty ? "No Recent Calls" : "No Matching Calls",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Click Sync to fetch recent calls from your phone.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.filteredRecentCalls) { call in
                            HStack(spacing: 12) {
                                Image(systemName: call.type.symbol)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(call.type == .missed || call.type == .rejected ? Color(red: 1.0, green: 0.27, blue: 0.23) : (call.type == .outgoing ? .cyan : Color(red: 0.19, green: 0.82, blue: 0.35)))
                                    .frame(width: 32, height: 32)
                                    .background(Color.white.opacity(0.08), in: Circle())

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(call.displayName)
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.white)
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
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                                }

                                Spacer()

                                Text(call.date, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.45))

                                Button {
                                    vm.placeCall(to: call.number)
                                } label: {
                                    Image(systemName: "phone.fill")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                        .background(Color(red: 0.19, green: 0.82, blue: 0.35), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .disabled(vm.selectedDevice?.isReady != true)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                            )
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private var contactsListView: some View {
        VStack(spacing: 0) {
            searchFieldBar

            if vm.filteredContacts.isEmpty {
                ContentUnavailableView(
                    vm.contacts.isEmpty ? "No Contacts" : "No Matching Contacts",
                    systemImage: "person.crop.circle",
                    description: Text("Click Sync to fetch contacts from your phone.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.filteredContacts) { contact in
                            HStack(spacing: 12) {
                                Button {
                                    selectedContact = contact
                                } label: {
                                    HStack(spacing: 12) {
                                        Circle()
                                            .fill(Color.white.opacity(0.14))
                                            .frame(width: 34, height: 34)
                                            .overlay {
                                                Text(contact.initials)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.white)
                                            }

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(contact.name)
                                                .font(.callout.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text(contact.number)
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.55))
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    vm.placeCall(to: contact.number)
                                } label: {
                                    Image(systemName: "phone.fill")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                        .background(Color(red: 0.19, green: 0.82, blue: 0.35), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .disabled(vm.selectedDevice?.isReady != true)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                            )
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    // MARK: - Helpers

    private func installKeypadMonitor() {
        removeKeypadMonitor()
        keypadMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard activeTab == .keypad, selectedContact == nil else { return event }
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView || responder is NSTextField {
                return event
            }
            if event.modifierFlags.intersection([.command, .control, .option]).contains(.command) {
                return event
            }
            switch event.keyCode {
            case 51, 117: // Backspace / Delete
                if !vm.dialNumber.isEmpty {
                    if event.modifierFlags.contains(.option) {
                        vm.dialNumber = ""
                    } else {
                        vm.dialNumber.removeLast()
                    }
                }
                return nil
            case 36, 76: // Return / Numpad Enter
                if !vm.dialNumber.trimmingCharacters(in: .whitespaces).isEmpty {
                    vm.placeCall()
                }
                return nil
            default:
                if let chars = event.characters, chars.count == 1,
                   let c = chars.first, "0123456789*#+".contains(c) {
                    appendDigit(String(c))
                    return nil
                }
                return event
            }
        }
    }

    private func removeKeypadMonitor() {
        if let monitor = keypadMonitor {
            NSEvent.removeMonitor(monitor)
            keypadMonitor = nil
        }
    }

    private func appendDigit(_ ch: String) {
        vm.dialNumber.append(ch)
        NSSound(named: "Tink")?.play()
    }
}

// MARK: - Subcomponents

private struct DialPadDiscButton: View {
    let item: DialKeyItem
    let onTap: () -> Void
    let onLongPress: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(isHovered ? 0.13 : 0.08))
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                    )

                VStack(spacing: 1) {
                    Text(item.digit)
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(.white)

                    if item.isVoicemail {
                        Image(systemName: "recordingtape")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    } else if !item.letters.isEmpty {
                        Text(item.letters)
                            .font(.system(size: 9.5, weight: .medium))
                            .tracking(1.1)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            .frame(width: 70, height: 70)
            .contentShape(Circle())
        }
        .buttonStyle(ScalePressButtonStyle())
        .onHover { isHovered = $0 }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                onLongPress()
            }
        )
    }
}

private struct DockCallButton: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(tint)
                        .frame(width: 50, height: 50)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                        )
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressButtonStyle())
    }
}

private struct ScalePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .brightness(configuration.isPressed ? 0.08 : 0.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct HudVisualEffectBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct ContactDetailEditSheet: View {
    @ObservedObject var vm: PhoneViewModel
    let contact: PhoneContact
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var number: String = ""
    @State private var isEditing = false
    @State private var isSaving = false
    @State private var saveError: String?

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Button(isEditing ? "Cancel" : "Edit") {
                    if isEditing {
                        name = contact.name
                        number = contact.number
                    }
                    isEditing.toggle()
                }
                .buttonStyle(.bordered)
            }

            Circle()
                .fill(Color.accentColor.gradient)
                .frame(width: 72, height: 72)
                .overlay {
                    Text(contact.initials)
                        .font(.title.weight(.semibold))
                        .foregroundStyle(.white)
                }

            if isEditing {
                VStack(spacing: 10) {
                    TextField("Name", text: $name)
                        .textFieldStyle(.roundedBorder)
                    TextField("Phone Number", text: $number)
                        .textFieldStyle(.roundedBorder)
                }
                .frame(maxWidth: 320)

                if let saveError {
                    Text(saveError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Button {
                    saveChanges()
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Save Changes")
                            .frame(minWidth: 140)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty || number.trimmingCharacters(in: .whitespaces).isEmpty)
            } else {
                VStack(spacing: 4) {
                    Text(name)
                        .font(.title2.weight(.semibold))
                    Text(number)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 14) {
                    Button {
                        vm.placeCall(to: number)
                        dismiss()
                    } label: {
                        Label("Call", systemImage: "phone.fill")
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.19, green: 0.82, blue: 0.35))

                    Button {
                        vm.dialNumber = number
                        dismiss()
                    } label: {
                        Label("Load in Keypad", systemImage: "circle.grid.3x3.fill")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear {
            name = contact.name
            number = contact.number
        }
    }

    private func saveChanges() {
        isSaving = true
        saveError = nil
        Task {
            do {
                try await vm.updateContact(contact, newName: name, newNumber: number)
                isSaving = false
                isEditing = false
                dismiss()
            } catch {
                saveError = error.localizedDescription
                isSaving = false
            }
        }
    }
}
