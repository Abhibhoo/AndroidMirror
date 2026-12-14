import SwiftUI

struct ContactsTabView: View {
    @ObservedObject var vm: PhoneViewModel
    @Binding var selectedContact: PhoneContact?
    @State private var showNewContactHint = false

    private let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)

    private var groupedSections: [(letter: String, contacts: [PhoneContact])] {
        let grouped = Dictionary(grouping: vm.filteredContacts) { contact -> String in
            let first = contact.name.trimmingCharacters(in: .whitespaces).prefix(1).uppercased()
            if let scalar = first.unicodeScalars.first, CharacterSet.letters.contains(scalar) {
                return first
            }
            return "#"
        }
        return grouped.keys.sorted { lhs, rhs in
            if lhs == "#" { return false }
            if rhs == "#" { return true }
            return lhs < rhs
        }.map { ($0, grouped[$0] ?? []) }
    }

    private var myCardSubtitle: String {
        vm.selectedDevice?.displayName ?? "My Card"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search & Add (+) Action Row
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.5))
                    TextField("Search contacts", text: $vm.phoneSearchText)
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
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))

                Button {
                    openAddContactOnPhone()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .background(Color.white.opacity(0.08), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                .disabled(vm.selectedDevice?.isReady != true)
                .help("Add New Contact on Phone")
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if vm.filteredContacts.isEmpty {
                ContentUnavailableView(
                    vm.contacts.isEmpty ? "No Contacts" : "No Matching Contacts",
                    systemImage: "person.crop.circle",
                    description: Text("Click Sync to fetch contacts from your phone.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .trailing) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                // My Card Profile Row
                                if vm.phoneSearchText.trimmingCharacters(in: .whitespaces).isEmpty {
                                    myCardRow
                                        .padding(.horizontal, 20)
                                        .padding(.vertical, 10)
                                }

                                ForEach(groupedSections, id: \.letter) { section in
                                    Section {
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(section.letter)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.48))
                                                .padding(.horizontal, 20)
                                                .padding(.top, 10)
                                                .padding(.bottom, 4)

                                            Divider()
                                                .overlay(Color.white.opacity(0.08))
                                                .padding(.horizontal, 20)

                                            ForEach(section.contacts) { contact in
                                                ContactRowView(
                                                    contact: contact,
                                                    onSelect: { selectedContact = contact },
                                                    onCall: { vm.placeCall(to: contact.number) }
                                                )
                                                Divider()
                                                    .overlay(Color.white.opacity(0.08))
                                                    .padding(.leading, 70)
                                                    .padding(.trailing, 24)
                                            }
                                        }
                                        .id(section.letter)
                                    }
                                }
                            }
                            .padding(.bottom, vm.callInfo.state != .idle ? 96 : 16)
                        }

                        // Right-edge A–Z Scrubber
                        VStack(spacing: 1) {
                            ForEach(alphabet, id: \.self) { letter in
                                let hasSection = groupedSections.contains { $0.letter == letter }
                                Button {
                                    if hasSection {
                                        withAnimation(.easeOut(duration: 0.15)) {
                                            proxy.scrollTo(letter, anchor: .top)
                                        }
                                    }
                                } label: {
                                    Text(letter)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(hasSection ? .white.opacity(0.75) : .white.opacity(0.25))
                                        .frame(width: 16, height: 12)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.trailing, 6)
                    }
                }
            }
        }
    }

    private var myCardRow: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 38, height: 38)
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                    }

                Text("ME")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Color.black.opacity(0.75), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 0.75))
                    .offset(x: 3, y: 2)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("My Card: \(myCardSubtitle)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("Mobile • My Card")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer()
        }
    }

    private func openAddContactOnPhone() {
        guard let dev = vm.selectedDevice, dev.isReady else { return }
        Task {
            _ = try? await vm.service.runADB(
                ["shell", "am", "start", "-a", "android.intent.action.INSERT", "-t", "vnd.android.cursor.dir/raw_contact"],
                serial: dev.serial
            )
            vm.statusMessage = "Opened Add Contact on \(dev.displayName)"
        }
    }
}

private struct ContactRowView: View {
    let contact: PhoneContact
    let onSelect: () -> Void
    let onCall: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onSelect) {
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 38, height: 38)
                        .overlay {
                            Text(contact.initials)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                        }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(contact.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("Mobile • \(contact.number)")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered {
                Button(action: onCall) {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color(red: 0.19, green: 0.82, blue: 0.35), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Call \(contact.name)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.trailing, 18)
        .padding(.vertical, 9)
        .background(isHovered ? Color.white.opacity(0.05) : Color.clear)
        .onHover { isHovered = $0 }
    }
}
