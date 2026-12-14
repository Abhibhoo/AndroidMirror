import SwiftUI

enum RecentsFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case missed = "Missed"
    var id: String { rawValue }
}

struct RecentsTabView: View {
    @ObservedObject var vm: PhoneViewModel
    @State private var filter: RecentsFilter = .all
    @State private var inspectedCall: RecentCall?
    @Namespace private var filterNamespace

    private var displayedCalls: [RecentCall] {
        let base = vm.filteredRecentCalls
        if filter == .missed {
            return base.filter { $0.type == .missed || $0.type == .rejected }
        }
        return base
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search & All/Missed Filter Header
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.5))
                    TextField("Search recents", text: $vm.phoneSearchText)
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

                HStack(spacing: 2) {
                    ForEach(RecentsFilter.allCases) { option in
                        let isSelected = filter == option
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                filter = option
                            }
                        } label: {
                            Text(option.rawValue)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .white : .white.opacity(0.65))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color.white.opacity(0.16))
                                    .matchedGeometryEffect(id: "RecentsFilterThumb", in: filterNamespace)
                            }
                        }
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if displayedCalls.isEmpty {
                ContentUnavailableView(
                    vm.recentCalls.isEmpty ? "No Recent Calls" : "No Matching Calls",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Click Sync to fetch recent calls from your phone.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(displayedCalls) { call in
                            RecentCallRowView(
                                call: call,
                                onCall: { vm.placeCall(to: call.number) },
                                onInfo: { inspectedCall = call }
                            )
                            Divider()
                                .overlay(Color.white.opacity(0.08))
                                .padding(.leading, 70)
                        }
                    }
                    .padding(.bottom, vm.callInfo.state != .idle ? 96 : 16)
                }
            }
        }
        .sheet(item: $inspectedCall) { call in
            RecentCallDetailSheet(vm: vm, call: call)
        }
    }
}

private struct RecentCallRowView: View {
    let call: RecentCall
    let onCall: () -> Void
    let onInfo: () -> Void

    @State private var isHovered = false

    private var isMissed: Bool {
        call.type == .missed || call.type == .rejected
    }

    private var initials: String {
        let words = call.name.split(separator: " ")
        if words.count >= 2 {
            return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
        }
        if !call.name.isEmpty {
            return String(call.name.prefix(2)).uppercased()
        }
        return ""
    }

    private var sublineText: String {
        let arrow: String
        switch call.type {
        case .incoming: arrow = "↙ Mobile"
        case .outgoing: arrow = "↗ Mobile"
        case .missed: arrow = "Missed"
        case .rejected: arrow = "Declined"
        case .blocked: arrow = "Blocked"
        case .voicemail: arrow = "Voicemail"
        }
        if call.durationSeconds > 0 {
            return "\(arrow) • \(call.formattedDuration)"
        }
        return call.name.isEmpty ? arrow : "\(arrow) • \(call.number)"
    }

    private var formattedTimestamp: String {
        let cal = Calendar.current
        if cal.isDateInToday(call.date) {
            return call.date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(call.date) {
            return "Yesterday"
        }
        if let weekAgo = cal.date(byAdding: .day, value: -6, to: Date()), call.date > weekAgo {
            return call.date.formatted(.dateTime.weekday(.wide))
        }
        return call.date.formatted(.dateTime.month(.wide).day())
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onCall) {
                HStack(spacing: 12) {
                    avatarView

                    VStack(alignment: .leading, spacing: 2) {
                        Text(call.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isMissed ? Color(red: 1.0, green: 0.27, blue: 0.23) : .white)
                            .lineLimit(1)

                        Text(sublineText)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }

                    Spacer()

                    Text(formattedTimestamp)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.50))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onInfo) {
                Image(systemName: "info.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Call Details")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(isHovered ? Color.white.opacity(0.05) : Color.clear)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var avatarView: some View {
        if isMissed {
            Circle()
                .fill(Color(red: 1.0, green: 0.27, blue: 0.23).opacity(0.22))
                .frame(width: 38, height: 38)
                .overlay {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.27, blue: 0.23))
                }
        } else if !initials.isEmpty {
            Circle()
                .fill(Color.white.opacity(0.16))
                .frame(width: 38, height: 38)
                .overlay {
                    Text(initials)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
        } else {
            Circle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 38, height: 38)
                .overlay {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
        }
    }
}

private struct RecentCallDetailSheet: View {
    @ObservedObject var vm: PhoneViewModel
    let call: RecentCall
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
            }

            Circle()
                .fill(Color.accentColor.gradient)
                .frame(width: 64, height: 64)
                .overlay {
                    Image(systemName: call.type.symbol)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                }

            VStack(spacing: 4) {
                Text(call.displayName)
                    .font(.title3.weight(.semibold))
                Text(call.number)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("\(call.type.label) • \(call.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button {
                    vm.placeCall(to: call.number)
                    dismiss()
                } label: {
                    Label("Call", systemImage: "phone.fill")
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.19, green: 0.82, blue: 0.35))

                Button {
                    vm.dialNumber = call.number
                    dismiss()
                } label: {
                    Label("Load in Keypad", systemImage: "circle.grid.3x3.fill")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .frame(width: 360)
    }
}
