import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DeviceInfoView: View {
    @ObservedObject var vm: PhoneViewModel
    @State private var wallpaperImage: NSImage?
    @State private var isCapturingWallpaper = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let device = vm.selectedDevice {
                    deviceCard(device)
                        .task(id: "\(wallpaperKey(for: device))-\(device.lastSynced.timeIntervalSince1970)") {
                            loadCachedWallpaper(for: device)
                            if device.isReady {
                                await captureWallpaperFromPhone(device)
                            }
                        }
                } else {
                    emptyDeviceCard
                }
            }
            .padding(28)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Main Device Info Card (Native macOS Dark Mode HIG)

    private func deviceCard(_ device: AndroidDevice) -> some View {
        HStack(alignment: .center, spacing: 24) {
            // Left: Single Front-Facing Phone Graphic (grounded with shadow & metallic edge)
            SinglePhoneIllustration(
                isConnected: device.isReady,
                wallpaperImage: wallpaperImage,
                themeAccent: device.themeAccentHex.flatMap { Color(hex: $0) }
            )
            .frame(width: 126)
            .overlay(alignment: .bottom) {
                if isCapturingWallpaper {
                    ProgressView()
                        .controlSize(.small)
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(.bottom, 12)
                }
            }
            .contextMenu {
                Button {
                    Task { await captureWallpaperFromPhone(device, showFeedback: true) }
                } label: {
                    Label("Capture Phone Screen", systemImage: "camera.viewfinder")
                }
                .disabled(!device.isReady || isCapturingWallpaper)

                Button {
                    chooseWallpaperImage(for: device)
                } label: {
                    Label("Choose Image…", systemImage: "photo")
                }

                if wallpaperImage != nil {
                    Divider()
                    Button("Reset to Theme Wallpaper") {
                        clearCachedWallpaper(for: device)
                    }
                }
            }
            .help("Right-click to capture phone screen or choose wallpaper")

            // Right: Device Summary, Storage Bar, Battery & Metadata
            VStack(alignment: .leading, spacing: 12) {
                // Header Row: Device Title + Sync & Eject Actions
                HStack(alignment: .center, spacing: 10) {
                    Text(device.displayName)
                        .font(.title2.bold())
                        .lineLimit(1)

                    Spacer()

                    Button {
                        Task {
                            await vm.refreshDevices(loadAppsIfReady: true)
                            if let latest = vm.selectedDevice, latest.isReady {
                                await captureWallpaperFromPhone(latest, showFeedback: true)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if vm.isLoadingDevices {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            Text("Sync")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Refresh Device Info")

                    Button {
                        if device.isWireless {
                            Task { await vm.disconnectSelected() }
                        } else {
                            vm.showConnectSheet = true
                        }
                    } label: {
                        Image(systemName: "eject.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white.opacity(0.05))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(device.isWireless ? "Disconnect Device" : "Connection Options")
                }

                // Combined Status Pill (Connection state + link type)
                HStack(spacing: 6) {
                    Circle()
                        .fill(device.isReady ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Image(systemName: device.isWireless ? "wifi" : "cable.connector")
                        .font(.system(size: 11, weight: .semibold))
                    Text(statusPillText(device))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(device.isReady ? Color.green : Color.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill((device.isReady ? Color.green : Color.orange).opacity(0.14))
                )

                // Simplified Subtitle: Manufacturer • Android Version
                Text(subtitleLine(device))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                // Segmented Storage Bar & Legend
                storageSection(device)
                    .padding(.top, 2)

                // Battery Row (Native SF Symbol)
                HStack(spacing: 6) {
                    Image(systemName: batterySymbolName(level: device.batteryLevel, isCharging: device.isCharging))
                        .font(.system(size: 15, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(batteryTint(level: device.batteryLevel, isCharging: device.isCharging))

                    Text(batteryLine(device))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
                .padding(.top, 2)

                // Subtle 1pt Divider
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 1)
                    .padding(.vertical, 2)

                // Footer Metadata
                VStack(alignment: .leading, spacing: 3) {
                    let hwSerial = device.hardwareSerial.isEmpty ? device.serial : device.hardwareSerial
                    let endpoint = device.isWireless ? device.serial : (device.product.isEmpty ? "USB-C" : device.product)
                    Text("Serial: \(hwSerial) • \(device.isWireless ? "IP" : "Product"): \(endpoint)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    Text("Last Synced: \(formattedSyncDate(device.lastSynced))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.24), radius: 16, y: 6)
    }

    // MARK: - Storage Bar & Legend

    @ViewBuilder
    private func storageSection(_ device: AndroidDevice) -> some View {
        let total = max(device.storageTotalGB ?? 128.0, 1.0)
        let free = min(total, max(device.storageFreeGB ?? (total * 0.65), 0.0))
        let used = max(0, total - free)

        let appsFrac = (used * 0.34) / total
        let photosFrac = (used * 0.26) / total
        let systemFrac = (used * 0.25) / total
        let otherFrac = (used * 0.15) / total
        let freeFrac = free / total

        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { geo in
                let w = max(geo.size.width, 40)
                let gap: CGFloat = 1.5
                let totalGaps = gap * 4
                let availW = max(0, w - totalGaps)

                HStack(spacing: gap) {
                    Rectangle()
                        .fill(Color.blue)
                        .frame(width: max(4, availW * appsFrac))
                    Rectangle()
                        .fill(Color.green)
                        .frame(width: max(4, availW * photosFrac))
                    Rectangle()
                        .fill(Color.yellow)
                        .frame(width: max(4, availW * systemFrac))
                    Rectangle()
                        .fill(Color.orange)
                        .frame(width: max(4, availW * otherFrac))
                    Rectangle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: max(4, availW * freeFrac))
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)

            Text(String(format: "%.1f GB free of %.0f GB", free, total))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            HStack(spacing: 14) {
                storageDot(color: .blue, label: "Apps")
                storageDot(color: .green, label: "Media")
                storageDot(color: .yellow, label: "System")
                storageDot(color: .orange, label: "Other")
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func storageDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    // MARK: - Formatting Helpers

    private func statusPillText(_ device: AndroidDevice) -> String {
        if device.isReady {
            return device.isWireless ? "Connected via Wi-Fi" : "Connected via USB-C"
        }
        return device.state.capitalized
    }

    private func subtitleLine(_ device: AndroidDevice) -> String {
        let mfg = device.manufacturer.isEmpty ? "Android" : device.manufacturer
        let os = device.androidVersion.isEmpty ? "Android" : "Android \(device.androidVersion)"
        return "\(mfg) • \(os)"
    }

    private func batterySymbolName(level: Int?, isCharging: Bool) -> String {
        if isCharging {
            return "battery.100percent.bolt"
        }
        guard let level else { return "battery.50percent" }
        switch level {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private func batteryTint(level: Int?, isCharging: Bool) -> Color {
        if !isCharging, let level, level <= 20 {
            return .red
        }
        return .green
    }

    private func batteryLine(_ device: AndroidDevice) -> String {
        let pct = device.batteryLevel.map { "\($0)%" } ?? "—"
        let state = device.isCharging ? "Charging" : "On Battery"
        return "\(pct) • \(state)"
    }

    private func formattedSyncDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    // MARK: - Wallpaper Cache & Capture Helpers

    private func wallpaperKey(for device: AndroidDevice) -> String {
        let raw = device.hardwareSerial.isEmpty ? device.serial : device.hardwareSerial
        return raw.replacingOccurrences(of: ":", with: "_")
    }

    private func wallpaperFileURL(for device: AndroidDevice) -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("AndroidMirror/Wallpapers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(wallpaperKey(for: device)).png")
    }

    private func loadCachedWallpaper(for device: AndroidDevice) {
        guard let url = wallpaperFileURL(for: device),
              let img = NSImage(contentsOf: url) else {
            wallpaperImage = nil
            return
        }
        wallpaperImage = img
    }

    private func saveWallpaperData(_ data: Data, for device: AndroidDevice) {
        guard let img = NSImage(data: data), let url = wallpaperFileURL(for: device) else { return }
        try? data.write(to: url)
        wallpaperImage = img
    }

    private func clearCachedWallpaper(for device: AndroidDevice) {
        if let url = wallpaperFileURL(for: device) {
            try? FileManager.default.removeItem(at: url)
        }
        wallpaperImage = nil
    }

    private func captureWallpaperFromPhone(_ device: AndroidDevice, showFeedback: Bool = false) async {
        guard device.isReady, !isCapturingWallpaper else { return }
        isCapturingWallpaper = true
        defer { isCapturingWallpaper = false }

        do {
            let pngData = try await vm.service.captureScreenPNGData(serial: device.serial)
            if let img = NSImage(data: pngData) {
                if !isMostlyBlackImage(img) {
                    saveWallpaperData(pngData, for: device)
                } else if showFeedback {
                    vm.statusMessage = "Phone screen is off — wake your phone and click Sync to capture its wallpaper."
                }
            }
        } catch {
            if showFeedback {
                vm.errorMessage = error.localizedDescription
            }
        }
    }

    private func chooseWallpaperImage(for device: AndroidDevice) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            saveWallpaperData(data, for: device)
        }
    }

    private func isMostlyBlackImage(_ image: NSImage) -> Bool {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let sampleW = 16
        let sampleH = 16
        var pixels = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
        var maxLum = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let lum = Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])
            if lum > maxLum { maxLum = lum }
        }
        return maxLum < 24
    }

    // MARK: - Empty State

    private var emptyDeviceCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "iphone.slash")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Android Device Connected")
                .font(.title3.weight(.semibold))
            Text("Connect your phone via USB-C or Wireless Debugging to view live device info, storage, and battery status.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            Button {
                vm.showConnectSheet = true
            } label: {
                Label("Connect Phone", systemImage: "wifi")
            }
            .buttonStyle(.glassProminent)
        }
        .padding(44)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Single Front-Facing Smartphone Illustration

private struct SinglePhoneIllustration: View {
    let isConnected: Bool
    let wallpaperImage: NSImage?
    let themeAccent: Color?

    var body: some View {
        ZStack(alignment: .trailing) {
            // Subtle side hardware buttons (Volume rocker + Power)
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 2.5, height: 28)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 2.5, height: 16)
            }
            .offset(x: 2, y: -24)

            // Front Phone Body
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.24), Color(white: 0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1.4)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 6)

                // Inner Black Bezel
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(Color.black)
                    .padding(2.5)

                // Organic Glassmorphic Wallpaper or Captured Device Screen
                ZStack {
                    if let wallpaperImage {
                        Image(nsImage: wallpaperImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 102, height: 212)
                            .clipped()
                    } else {
                        let baseTint = themeAccent ?? Color(red: 0.40, green: 0.48, blue: 0.42)
                        LinearGradient(
                            colors: isConnected
                                ? [baseTint.opacity(0.45), baseTint.opacity(0.75), baseTint]
                                : [Color(white: 0.25), Color(white: 0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color(red: 0.90, green: 0.46, blue: 0.18).opacity(0.72), .clear],
                                    center: .center,
                                    startRadius: 4,
                                    endRadius: 56
                                )
                            )
                            .offset(x: -18, y: -44)

                        Ellipse()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.55), Color(red: 0.72, green: 0.64, blue: 0.50).opacity(0.5)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 82, height: 128)
                            .rotationEffect(.degrees(-14))
                            .offset(x: 14, y: 18)
                    }

                    // Punch-hole front camera
                    VStack {
                        Circle()
                            .fill(Color.black)
                            .frame(width: 7, height: 7)
                            .padding(.top, 8)
                        Spacer()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .padding(5)
            }
            .frame(width: 112, height: 222)
        }
        .frame(width: 116, height: 222)
    }
}

private extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
