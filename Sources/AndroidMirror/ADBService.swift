import Foundation
import CoreGraphics
import ImageIO
import Network
import os
import UniformTypeIdentifiers

struct CommandResult: Sendable {
    let exitCode: Int32
    let output: String
}

enum ToolError: LocalizedError {
    case binaryNotFound(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let name):
            return "\(name) could not be found on this Mac."
        case .commandFailed(let message):
            return message
        }
    }
}

final class ADBService: Sendable {
    private struct ToolConfig: Sendable {
        var adbPath: String?
        var scrcpyPath: String?
        var searchEnvironment: [String: String]
    }

    private let configLock: OSAllocatedUnfairLock<ToolConfig>

    var adbPath: String? {
        configLock.withLock { $0.adbPath }
    }

    var scrcpyPath: String? {
        configLock.withLock { $0.scrcpyPath }
    }

    private var searchEnvironment: [String: String] {
        configLock.withLock { $0.searchEnvironment }
    }

    init() {
        let initial = Self.resolveToolConfig()
        self.configLock = OSAllocatedUnfairLock(initialState: initial)
    }

    func reloadToolPaths() {
        let updated = Self.resolveToolConfig()
        configLock.withLock { $0 = updated }
    }

    private static func resolveToolConfig() -> ToolConfig {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/Library/Android/sdk/platform-tools",
            "/usr/bin",
            "/bin"
        ]
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? ""
        let combinedPath = (extraPaths + [existingPath]).filter { !$0.isEmpty }.joined(separator: ":")
        env["PATH"] = combinedPath

        let resolvedADB = Self.findBinary(named: "adb", in: extraPaths)
        let resolvedScrcpy = Self.findBinary(named: "scrcpy", in: extraPaths)
        if let resolvedADB {
            env["ADB"] = resolvedADB
        }

        return ToolConfig(adbPath: resolvedADB, scrcpyPath: resolvedScrcpy, searchEnvironment: env)
    }

    @discardableResult
    func installADB() async throws -> String {
        reloadToolPaths()
        if let existing = adbPath {
            return existing
        }

        guard let url = URL(string: "https://dl.google.com/android/repository/platform-tools-latest-darwin.zip") else {
            throw ToolError.commandFailed("Invalid platform-tools download URL.")
        }

        let (downloadedURL, response) = try await URLSession.shared.download(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ToolError.commandFailed("Failed to download Android Platform Tools (HTTP \(http.statusCode)).")
        }

        let sdkRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Android/sdk", isDirectory: true)
        try FileManager.default.createDirectory(at: sdkRoot, withIntermediateDirectories: true)

        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("platform-tools-\(UUID().uuidString).zip")
        try? FileManager.default.removeItem(at: tempZip)
        try FileManager.default.moveItem(at: downloadedURL, to: tempZip)
        defer { try? FileManager.default.removeItem(at: tempZip) }

        let extract = try await runCommand(executable: "/usr/bin/ditto", arguments: ["-xk", tempZip.path, sdkRoot.path])
        guard extract.exitCode == 0 else {
            let msg = extract.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ToolError.commandFailed(msg.isEmpty ? "Could not extract Android Platform Tools." : msg)
        }

        reloadToolPaths()
        guard let installedPath = adbPath else {
            throw ToolError.commandFailed("ADB was extracted but could not be found in \(sdkRoot.path)/platform-tools.")
        }
        return installedPath
    }

    private static func findBinary(named name: String, in directories: [String]) -> String? {
        let fm = FileManager.default
        for dir in directories {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    func runCommand(executable: String, arguments: [String]) async throws -> CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.environment = self.searchEnvironment

                let pipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = pipe
                process.standardError = pipe

                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let output = String(data: data, encoding: .utf8) ?? ""
                    continuation.resume(returning: CommandResult(exitCode: process.terminationStatus, output: output))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func runADB(_ arguments: [String], serial: String? = nil) async throws -> CommandResult {
        guard let adbPath else {
            throw ToolError.binaryNotFound("adb")
        }
        var args: [String] = []
        if let serial {
            args.append(contentsOf: ["-s", serial])
        }
        args.append(contentsOf: arguments)
        return try await runCommand(executable: adbPath, arguments: args)
    }

    func listDevices() async throws -> [AndroidDevice] {
        let result = try await runADB(["devices", "-l"])
        var devices: [AndroidDevice] = []
        for rawLine in result.output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") {
                continue
            }
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 2 else { continue }
            let serial = parts[0]
            let state = parts[1]
            var model = ""
            var product = ""
            for token in parts.dropFirst(2) {
                if token.hasPrefix("model:") {
                    model = String(token.dropFirst("model:".count))
                } else if token.hasPrefix("product:") {
                    product = String(token.dropFirst("product:".count))
                }
            }
            var device = AndroidDevice(serial: serial, state: state, model: model, product: product)
            if device.isReady {
                let probeCmd = "getprop ro.build.version.release; echo '---SEP---'; getprop ro.product.manufacturer; echo '---SEP---'; getprop ro.serialno; echo '---SEP---'; dumpsys battery; echo '---SEP---'; df -k /data | tail -n 1; echo '---SEP---'; settings get secure theme_customization_overlay_packages; echo '---SEP---'; settings get global device_name; echo '---SEP---'; getprop ro.product.marketname; echo '---SEP---'; getprop ro.product.model"
                if let probeOut = try? await runADB(["shell", probeCmd], serial: serial).output {
                    let sections = probeOut.components(separatedBy: "---SEP---")
                    if sections.count >= 1 {
                        let ver = sections[0].trimmingCharacters(in: .whitespacesAndNewlines)
                        if !ver.isEmpty { device.androidVersion = ver }
                    }
                    if sections.count >= 2 {
                        let mfg = sections[1].trimmingCharacters(in: .whitespacesAndNewlines)
                        if !mfg.isEmpty { device.manufacturer = mfg.capitalized }
                    }
                    if sections.count >= 3 {
                        let hw = sections[2].trimmingCharacters(in: .whitespacesAndNewlines)
                        if !hw.isEmpty { device.hardwareSerial = hw }
                    }
                    if sections.count >= 4 {
                        for bLine in sections[3].components(separatedBy: .newlines) {
                            let trimmed = bLine.trimmingCharacters(in: .whitespaces)
                            if trimmed.hasPrefix("level:"), let val = Int(trimmed.dropFirst("level:".count).trimmingCharacters(in: .whitespaces)) {
                                device.batteryLevel = val
                            } else if trimmed.contains("powered: true") {
                                device.isCharging = true
                            }
                        }
                    }
                    if sections.count >= 5 {
                        let dfParts = sections[4].trimmingCharacters(in: .whitespacesAndNewlines)
                            .split(whereSeparator: { $0.isWhitespace })
                            .map(String.init)
                        // df -k columns: Filesystem 1K-blocks Used Available Use% Mounted
                        if dfParts.count >= 4,
                           let totalKB = Double(dfParts[1]),
                           let availKB = Double(dfParts[3]),
                           totalKB > 0 {
                            device.storageTotalGB = totalKB / 1_048_576.0
                            device.storageFreeGB = availKB / 1_048_576.0
                        }
                    }
                    if sections.count >= 6 {
                        let jsonStr = sections[5].trimmingCharacters(in: .whitespacesAndNewlines)
                        if let jsonData = jsonStr.data(using: .utf8),
                           let dict = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                            let hex = (dict["android.theme.customization.system_palette"] as? String)
                                ?? (dict["android.theme.customization.accent_color"] as? String)
                            if let hex, !hex.isEmpty {
                                device.themeAccentHex = hex
                            }
                        }
                    }
                    let candidates = [6, 7, 8].compactMap { idx -> String? in
                        guard sections.count > idx else { return nil }
                        let val = sections[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                        if val.isEmpty || val == "null" { return nil }
                        return val
                    }
                    if let resolvedName = candidates.first {
                        device.model = resolvedName
                    }
                    device.lastSynced = Date()
                }
            }
            devices.append(device)
        }
        // Deduplicate same physical phone when connected via both IP:port and mDNS
        var seenHardware = Set<String>()
        return devices.filter { dev in
            guard !dev.hardwareSerial.isEmpty else { return true }
            return seenHardware.insert(dev.hardwareSerial).inserted
        }
    }

    func autoDiscoverAndConnect(fallbackAddress: String?) async {
        // 0. Clean up any stale offline wireless entries
        if let current = try? await runADB(["devices"]) {
            for line in current.output.components(separatedBy: .newlines) {
                let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                if parts.count >= 2 && parts[1] == "offline" && parts[0].contains(":") {
                    _ = try? await runADB(["disconnect", parts[0]])
                }
            }
        }

        // 1. Check mDNS for already-paired wireless debugging devices
        if let mdnsRes = try? await runADB(["mdns", "services"]), mdnsRes.exitCode == 0 {
            for rawLine in mdnsRes.output.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard line.contains("_adb-tls-connect._tcp") else { continue }
                let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                if let ipPort = parts.last, ipPort.contains(":") {
                    _ = try? await runADB(["connect", ipPort])
                } else if let instance = parts.first {
                    _ = try? await runADB(["connect", "\(instance)._adb-tls-connect._tcp"])
                }
            }
        }

        // 2. Fallback to last known wireless IP:port and fixed port 5555
        if let fallback = fallbackAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fallback.isEmpty {
            _ = try? await runADB(["connect", fallback])
            if let host = fallback.split(separator: ":").first {
                let fixed5555 = "\(host):5555"
                if fixed5555 != fallback {
                    _ = try? await runADB(["connect", fixed5555])
                }
            }
        }
    }

    func connectWireless(address: String) async throws -> String {
        let cleaned = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw ToolError.commandFailed("Enter an IP address and port (e.g. 192.168.1.68:38325).")
        }
        let res = try await runADB(["connect", cleaned])
        let out = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.lowercased().contains("connected to") || out.lowercased().contains("already connected") {
            return out
        }
        throw ToolError.commandFailed(out.isEmpty ? "Failed to connect to \(cleaned)" : out)
    }

    private enum LocalNetworkProbeResult: Sendable {
        case reachable
        case denied
        case unreachable
    }

    private func probeLocalNetwork(host: String, port: UInt16) async -> LocalNetworkProbeResult {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return .unreachable }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        final class ResumeState: @unchecked Sendable {
            let lock = NSLock()
            var resumed = false
        }
        let state = ResumeState()

        return await withCheckedContinuation { continuation in
            let finish: @Sendable (LocalNetworkProbeResult) -> Void = { result in
                state.lock.lock()
                let shouldResume = !state.resumed
                state.resumed = true
                state.lock.unlock()
                guard shouldResume else { return }
                connection.cancel()
                continuation.resume(returning: result)
            }

            connection.stateUpdateHandler = { connState in
                switch connState {
                case .ready:
                    finish(.reachable)
                case .waiting(let error):
                    if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                        finish(.denied)
                    } else if case .posix(let code) = error, code == .EHOSTUNREACH || code == .EPERM {
                        // On macOS, EHOSTUNREACH from NWConnection on a LAN IP can indicate Local Network denial.
                        if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                            finish(.denied)
                        }
                    }
                case .failed:
                    if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                        finish(.denied)
                    } else {
                        finish(.unreachable)
                    }
                default:
                    break
                }
            }

            connection.start(queue: DispatchQueue(label: "com.abhibhoo.AndroidMirror.localNetProbe"))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                    finish(.denied)
                } else {
                    finish(.unreachable)
                }
            }
        }
    }

    private static func parseHostPort(_ address: String) -> (String, UInt16)? {
        let parts = address.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let port = UInt16(parts[1]), !parts[0].isEmpty else { return nil }
        return (parts[0], port)
    }

    func pairWireless(address: String, code: String) async throws -> String {
        let cleanedAddr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedAddr.isEmpty, !cleanedCode.isEmpty else {
            throw ToolError.commandFailed("Enter both the pairing IP:port and the 6-digit pairing code.")
        }

        let hostPort = Self.parseHostPort(cleanedAddr)
        if let (host, port) = hostPort {
            if await probeLocalNetwork(host: host, port: port) == .denied {
                throw ToolError.commandFailed(
                    "Local Network access is blocked for Android Mirror. Enable it in System Settings → Privacy & Security → Local Network, then try again."
                )
            }
        }

        var res = try await runADB(["pair", cleanedAddr, cleanedCode])
        var out = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.lowercased().contains("successfully paired") {
            return out
        }

        let lower = out.lowercased()
        if lower.contains("protocol fault") || lower.contains("no route to host") {
            // Restart adb server so it picks up current Local Network state and clears wedged pairing sockets.
            _ = try? await runADB(["kill-server"])
            _ = try? await runADB(["start-server"])
            res = try await runADB(["pair", cleanedAddr, cleanedCode])
            out = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if out.lowercased().contains("successfully paired") {
                return out
            }
            if (out.lowercased().contains("protocol fault") || out.lowercased().contains("no route to host")),
               let (host, port) = hostPort,
               await probeLocalNetwork(host: host, port: port) == .denied {
                throw ToolError.commandFailed(
                    "Local Network access is blocked for Android Mirror. Enable it in System Settings → Privacy & Security → Local Network, then try again."
                )
            }
        }

        throw ToolError.commandFailed(out.isEmpty ? "Failed to pair with \(cleanedAddr)" : out)
    }

    func findMdnsEndpoint(
        serviceType: String,
        matchingInstance: String? = nil,
        matchingHost: String? = nil,
        timeoutSeconds: TimeInterval = 4.0
    ) async -> String? {
        let bonjourType = serviceType.hasSuffix(".") ? serviceType : "\(serviceType)."
        if let endpoint = await BonjourMdnsFinder.findEndpoint(
            serviceType: bonjourType,
            matchingInstance: matchingInstance,
            matchingHost: matchingHost,
            timeoutSeconds: timeoutSeconds
        ) {
            return endpoint
        }

        // Fallback to adb mdns services
        guard let mdnsRes = try? await runADB(["mdns", "services"]), mdnsRes.exitCode == 0 else {
            return nil
        }
        for rawLine in mdnsRes.output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.contains(serviceType) else { continue }
            if let matchingInstance, !line.contains(matchingInstance) { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if let ipPort = parts.last, ipPort.contains(":") {
                if let matchingHost, !ipPort.hasPrefix("\(matchingHost):") {
                    continue
                }
                return ipPort
            }
        }
        return nil
    }

    func disconnect(serial: String) async throws -> String {
        let res = try await runADB(["disconnect", serial])
        return res.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func listApps(serial: String) async throws -> [PhoneApp] {
        guard let scrcpyPath else {
            throw ToolError.binaryNotFound("scrcpy")
        }
        let res = try await runCommand(executable: scrcpyPath, arguments: ["-s", serial, "--list-apps"])
        var apps: [PhoneApp] = []
        var seen = Set<String>()
        for line in res.output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("* ") || trimmed.hasPrefix("- ") else { continue }
            let isSystem = trimmed.hasPrefix("- ")
            let body = String(trimmed.dropFirst(2))
            guard let lastSpace = body.lastIndex(where: { $0.isWhitespace }) else { continue }
            let packageName = String(body[body.index(after: lastSpace)...]).trimmingCharacters(in: .whitespaces)
            let appName = String(body[..<lastSpace]).trimmingCharacters(in: .whitespaces)
            guard !appName.isEmpty, !packageName.isEmpty, packageName.contains("."), !seen.contains(packageName) else {
                continue
            }
            seen.insert(packageName)
            apps.append(PhoneApp(name: appName, packageName: packageName, isSystem: isSystem))
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var iconCacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
        let dir = caches.appendingPathComponent("AndroidMirror/icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func loadCachedIcons() -> [String: String] {
        let dir = iconCacheDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return [:]
        }
        var map: [String: String] = [:]
        for file in files where file.pathExtension == "png" {
            let pkg = file.deletingPathExtension().lastPathComponent
            map[pkg] = file.path
        }
        return map
    }

    func fetchAppIcons(serial: String) async throws -> [String: String] {
        guard let adbPath else {
            throw ToolError.binaryNotFound("adb")
        }
        let jarURL = Bundle.main.url(forResource: "icon_dumper", withExtension: "jar")
            ?? URL(fileURLWithPath: "/Users/abhibhoo/.gemini/antigravity/scratch/AndroidMirror/Tools/IconDumper/icon_dumper.jar")
        guard FileManager.default.fileExists(atPath: jarURL.path) else {
            throw ToolError.commandFailed("icon_dumper.jar not found")
        }

        _ = try await runADB(["push", jarURL.path, "/data/local/tmp/icon_dumper.jar"], serial: serial)
        let dumpRes = try await runADB(
            ["shell", "CLASSPATH=/data/local/tmp/icon_dumper.jar app_process / IconDumper /data/local/tmp/app_icons"],
            serial: serial
        )
        try validateADBResult(dumpRes, context: "Dump app icons")

        let cacheDir = iconCacheDirectory
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let adbProc = Process()
                adbProc.executableURL = URL(fileURLWithPath: adbPath)
                adbProc.arguments = ["-s", serial, "exec-out", "tar", "-cf", "-", "-C", "/data/local/tmp/app_icons", "."]
                adbProc.environment = self.searchEnvironment

                let tarProc = Process()
                tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                tarProc.arguments = ["-xf", "-", "-C", cacheDir.path]

                let pipe = Pipe()
                adbProc.standardOutput = pipe
                tarProc.standardInput = pipe

                do {
                    try adbProc.run()
                    try tarProc.run()
                    adbProc.waitUntilExit()
                    tarProc.waitUntilExit()
                    continuation.resume(returning: ())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        return loadCachedIcons()
    }

    // MARK: - Files & Photos

    var sharedCacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
        let dir = caches.appendingPathComponent("AndroidMirror/shared", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var thumbCacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
        let dir = caches.appendingPathComponent("AndroidMirror/thumbs_v3", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func thumbFileName(for remotePath: String, name: String) -> String {
        var h: Int32 = 0
        for codeUnit in remotePath.utf16 {
            h = h &* 31 &+ Int32(codeUnit)
        }
        let hex = String(UInt32(bitPattern: h), radix: 16)
        return "\(hex)_\(name).jpg"
    }

    func loadCachedThumbnails(for files: [PhoneFile]) -> [String: String] {
        let dir = thumbCacheDirectory
        var map: [String: String] = [:]
        for file in files where file.isMedia {
            let thumbURL = dir.appendingPathComponent(thumbFileName(for: file.remotePath, name: file.name))
            if FileManager.default.fileExists(atPath: thumbURL.path) {
                map[file.remotePath] = thumbURL.path
                continue
            }
            let fullURL = sharedCacheDirectory.appendingPathComponent(file.name)
            if FileManager.default.fileExists(atPath: fullURL.path), file.isImage {
                map[file.remotePath] = fullURL.path
            }
        }
        return map
    }

    func fetchAllMediaThumbnails(serial: String, files: [PhoneFile]) async throws -> [String: String] {
        guard let adbPath else {
            throw ToolError.binaryNotFound("adb")
        }
        let media = files.filter(\.isMedia)
        guard !media.isEmpty else { return [:] }

        let jarURL = Bundle.main.url(forResource: "thumb_dumper", withExtension: "jar")
            ?? URL(fileURLWithPath: "/Users/abhibhoo/Developer/AndroidMirror/Tools/ThumbDumper/thumb_dumper.jar")
        guard FileManager.default.fileExists(atPath: jarURL.path) else {
            throw ToolError.commandFailed("thumb_dumper.jar not found")
        }

        let pathsText = media.map(\.remotePath).joined(separator: "\n") + "\n"
        let tempListURL = FileManager.default.temporaryDirectory.appendingPathComponent("androidmirror_thumb_paths.txt")
        try pathsText.write(to: tempListURL, atomically: true, encoding: .utf8)

        _ = try await runADB(["push", jarURL.path, "/data/local/tmp/thumb_dumper.jar"], serial: serial)
        _ = try await runADB(["push", tempListURL.path, "/data/local/tmp/thumb_paths.txt"], serial: serial)
        let dumpRes = try await runADB(
            ["shell", "CLASSPATH=/data/local/tmp/thumb_dumper.jar app_process / ThumbDumper /data/local/tmp/thumb_paths.txt /data/local/tmp/media_thumbs_v2"],
            serial: serial
        )
        try validateADBResult(dumpRes, context: "Generate thumbnails")

        let cacheDir = thumbCacheDirectory
        let stagingDir = cacheDir.appendingPathComponent(".staging_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let adbProc = Process()
                adbProc.executableURL = URL(fileURLWithPath: adbPath)
                adbProc.arguments = ["-s", serial, "exec-out", "tar", "-cf", "-", "-C", "/data/local/tmp/media_thumbs_v2", "."]
                adbProc.environment = self.searchEnvironment

                let tarProc = Process()
                tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                tarProc.arguments = ["-xf", "-", "-C", stagingDir.path]

                let pipe = Pipe()
                adbProc.standardOutput = pipe
                tarProc.standardInput = pipe

                do {
                    try adbProc.run()
                    try tarProc.run()
                    adbProc.waitUntilExit()
                    tarProc.waitUntilExit()
                    continuation.resume(returning: ())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        await applyMediaStoreOrientations(serial: serial, files: media, cacheDir: stagingDir)
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for item in items {
                let dest = cacheDir.appendingPathComponent(item.lastPathComponent)
                try? fm.removeItem(at: dest)
                try? fm.moveItem(at: item, to: dest)
            }
        }
        return loadCachedThumbnails(for: files)
    }

    private func applyMediaStoreOrientations(serial: String, files: [PhoneFile], cacheDir: URL) async {
        guard let res = try? await runADB(
            ["shell", "content", "query", "--uri", "content://media/external/images/media", "--projection", "_data:orientation"],
            serial: serial
        ), res.exitCode == 0 else { return }

        var orientations: [String: Int] = [:]
        for line in res.output.components(separatedBy: .newlines) {
            let row = parseContentRow(line)
            if let path = row["_data"], let degStr = row["orientation"], let deg = Int(degStr), deg != 0 {
                orientations[path] = deg
            }
        }
        guard !orientations.isEmpty else { return }

        for file in files {
            guard let deg = orientations[file.remotePath], [90, 180, 270].contains(deg) else { continue }
            let thumbURL = cacheDir.appendingPathComponent(thumbFileName(for: file.remotePath, name: file.name))
            rotateJPEGInPlace(at: thumbURL, clockwiseDegrees: deg)
        }
    }

    private func rotateJPEGInPlace(at url: URL, clockwiseDegrees: Int) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let w = cgImage.width
        let h = cgImage.height
        let swapAxes = (clockwiseDegrees == 90 || clockwiseDegrees == 270)
        let outW = swapAxes ? h : w
        let outH = swapAxes ? w : h

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }

        switch clockwiseDegrees {
        case 90:
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.rotate(by: -.pi / 2)
        case 180:
            ctx.translateBy(x: CGFloat(outW), y: CGFloat(outH))
            ctx.rotate(by: .pi)
        case 270:
            ctx.translateBy(x: CGFloat(outW), y: 0)
            ctx.rotate(by: .pi / 2)
        default:
            return
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let rotated = ctx.makeImage(),
              let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dst, rotated, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        CGImageDestinationFinalize(dst)
    }

    func listPhoneFiles(serial: String) async throws -> [PhoneFile] {
        let cmd = "find /storage/emulated/0/DCIM /storage/emulated/0/Pictures /storage/emulated/0/Download /storage/emulated/0/Documents /storage/emulated/0/Movies -maxdepth 4 -type f ! -name '.*' ! -path '*/.*' -exec stat -c '%Y|%s|%n' {} + 2>/dev/null | sort -rn"
        let res = try await runADB(["shell", cmd], serial: serial)
        try validateADBResult(res, context: "List phone files")
        var items: [PhoneFile] = []
        for rawLine in res.output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count == 3,
                  let ts = Double(parts[0]),
                  let size = Int64(parts[1]) else { continue }
            let path = parts[2]
            let name = (path as NSString).lastPathComponent
            if name.hasPrefix(".") { continue }
            items.append(
                PhoneFile(
                    remotePath: path,
                    name: name,
                    sizeBytes: size,
                    modifiedAt: Date(timeIntervalSince1970: ts)
                )
            )
        }
        return items
    }

    func pullFileToCache(serial: String, file: PhoneFile) async throws -> URL {
        let localURL = sharedCacheDirectory.appendingPathComponent(file.name)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path),
           let existingSize = attrs[.size] as? Int64,
           existingSize == file.sizeBytes {
            return localURL
        }
        let res = try await runADB(["pull", file.remotePath, localURL.path], serial: serial)
        try validateADBResult(res, context: "Pull file")
        return localURL
    }

    func pullFileBlocking(serial: String, remotePath: String, destinationURL: URL) -> Bool {
        guard let adbPath else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: adbPath)
        process.arguments = ["-s", serial, "pull", remotePath, destinationURL.path]
        process.environment = searchEnvironment
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0 && FileManager.default.fileExists(atPath: destinationURL.path)
        } catch {
            return false
        }
    }

    func saveFileToMacDownloads(serial: String, file: PhoneFile) async throws -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let dest = downloads.appendingPathComponent(file.name)
        let res = try await runADB(["pull", file.remotePath, dest.path], serial: serial)
        try validateADBResult(res, context: "Save to Downloads")
        return dest
    }

    // MARK: - Directory Browsing & Folder Management

    func listDirectory(serial: String, path: String) async throws -> [PhoneDirectoryItem] {
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        let cmd = "stat -c '%F|%Y|%s|%n' '\(escaped)'/* 2>/dev/null || true"
        let res = try await runADB(["shell", cmd], serial: serial)
        try validateADBResult(res, context: "List folder")
        var items: [PhoneDirectoryItem] = []
        for rawLine in res.output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.split(separator: "|", maxSplits: 3).map(String.init)
            guard parts.count == 4 else { continue }
            let fileType = parts[0].lowercased()
            let isDir = fileType.contains("directory")
            let ts = Double(parts[1]) ?? 0
            let size = Int64(parts[2]) ?? 0
            let itemPath = parts[3]
            let name = (itemPath as NSString).lastPathComponent
            if name.hasPrefix(".") || name == "*" { continue }
            items.append(
                PhoneDirectoryItem(
                    path: itemPath,
                    name: name,
                    isDirectory: isDir,
                    sizeBytes: isDir ? 0 : size,
                    modifiedAt: Date(timeIntervalSince1970: ts),
                    childCount: nil
                )
            )
        }
        return items
    }

    func createFolder(serial: String, parentPath: String, name: String) async throws {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !cleanName.isEmpty else {
            throw ToolError.commandFailed("Folder name cannot be empty.")
        }
        let target = (parentPath as NSString).appendingPathComponent(cleanName)
        let escaped = target.replacingOccurrences(of: "'", with: "'\\''")
        let res = try await runADB(["shell", "mkdir -p '\(escaped)'"], serial: serial)
        try validateADBResult(res, context: "Create folder")
    }

    func renameItem(serial: String, path: String, newName: String) async throws {
        let cleanName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !cleanName.isEmpty else {
            throw ToolError.commandFailed("Name cannot be empty.")
        }
        let parent = (path as NSString).deletingLastPathComponent
        let dest = (parent as NSString).appendingPathComponent(cleanName)
        let srcEsc = path.replacingOccurrences(of: "'", with: "'\\''")
        let dstEsc = dest.replacingOccurrences(of: "'", with: "'\\''")
        let res = try await runADB(["shell", "mv '\(srcEsc)' '\(dstEsc)'"], serial: serial)
        try validateADBResult(res, context: "Rename")
    }

    func deleteItems(serial: String, paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        let joined = paths.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let res = try await runADB(["shell", "rm -rf \(joined)"], serial: serial)
        try validateADBResult(res, context: "Delete")
    }

    func pushFile(serial: String, localURL: URL, toDirectory: String) async throws -> String {
        let cleanDir = toDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let dirEsc = cleanDir.replacingOccurrences(of: "'", with: "'\\''")
        _ = try await runADB(["shell", "mkdir -p '\(dirEsc)'"], serial: serial)
        let remote = (cleanDir as NSString).appendingPathComponent(localURL.lastPathComponent)
        let res = try await runADB(["push", localURL.path, remote], serial: serial)
        try validateADBResult(res, context: "File transfer")
        _ = try? await runADB(
            ["shell", "am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE", "-d", "file://\(remote)"],
            serial: serial
        )
        return "Saved \(localURL.lastPathComponent) to \((cleanDir as NSString).lastPathComponent)"
    }

    func launchMirror(
        serial: String,
        title: String,
        appPackage: String? = nil,
        useVirtualDisplay: Bool = false,
        options: MirrorOptions,
        onTermination: @escaping @Sendable () -> Void
    ) throws -> Process {
        guard let scrcpyPath else {
            throw ToolError.binaryNotFound("scrcpy")
        }
        var args: [String] = ["-s", serial, "--window-title", title]

        if options.alwaysOnTop {
            args.append("--always-on-top")
        }
        if options.borderless {
            args.append("--window-borderless")
        }
        if !options.forwardAudio {
            args.append("--no-audio")
        } else {
            args.append("--audio-buffer=150")
        }

        if let appPackage {
            if useVirtualDisplay {
                let displaySpec = options.virtualDisplaySize.trimmingCharacters(in: .whitespacesAndNewlines)
                if displaySpec.isEmpty {
                    args.append("--new-display")
                } else {
                    args.append("--new-display=\(displaySpec)")
                }
                args.append("--start-app=+\(appPackage)")
            } else {
                args.append("--start-app=+\(appPackage)")
            }
        } else {
            if options.turnScreenOff {
                args.append("--turn-screen-off")
            }
            if options.stayAwake {
                args.append("--stay-awake")
            }
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: scrcpyPath)
        process.arguments = args
        process.environment = searchEnvironment
        process.terminationHandler = { _ in
            onTermination()
        }
        try process.run()
        return process
    }

    private func validateADBResult(_ res: CommandResult, context: String) throws {
        let trimmed = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.exitCode != 0 || trimmed.contains("Error:") || trimmed.contains("Exception") || trimmed.contains("does not exist") {
            if trimmed.contains("INJECT_EVENTS") || trimmed.contains("SecurityException") {
                throw ToolError.commandFailed("Remote input is blocked by this phone's security settings. Enable 'USB debugging (Security settings)' in Developer options, or unlock on the phone.")
            }
            let summary = trimmed
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("at ") }
                .prefix(2)
                .joined(separator: " ")
            throw ToolError.commandFailed(summary.isEmpty ? "\(context) failed (exit \(res.exitCode))." : String(summary.prefix(240)))
        }
    }

    func openAppOnDevice(serial: String, packageName: String) async throws {
        let res = try await runADB(
            ["shell", "monkey", "-p", packageName, "-c", "android.intent.category.LAUNCHER", "1"],
            serial: serial
        )
        try validateADBResult(res, context: "Open app")
    }

    func triggerService(serial: String, action: PhoneServiceShortcut.Action) async throws {
        let res: CommandResult
        switch action {
        case .settingsAction(let intent):
            res = try await runADB(["shell", "am", "start", "-W", "-a", intent], serial: serial)
        case .adbCommand(let args):
            res = try await runADB(args, serial: serial)
        case .expandNotifications:
            res = try await runADB(["shell", "cmd", "statusbar", "expand-notifications"], serial: serial)
        case .expandQuickSettings:
            res = try await runADB(["shell", "cmd", "statusbar", "expand-settings"], serial: serial)
        case .keyEvent(let code):
            res = try await runADB(["shell", "input", "keyevent", String(code)], serial: serial)
        }
        try validateADBResult(res, context: "Service action")
    }

    func openURL(serial: String, urlString: String) async throws {
        var normalized = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        if !normalized.contains("://") {
            normalized = "https://\(normalized)"
        }
        let res = try await runADB(["shell", "am", "start", "-W", "-a", "android.intent.action.VIEW", "-d", normalized], serial: serial)
        try validateADBResult(res, context: "Open URL")
    }

    func sendText(serial: String, text: String) async throws {
        let escaped = text
            .replacingOccurrences(of: " ", with: "%s")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let res = try await runADB(["shell", "input", "text", escaped], serial: serial)
        try validateADBResult(res, context: "Send text")
    }

    func pushClipboardImage(serial: String, pngData: Data) async throws -> String {
        let localURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac_clipboard_\(Int(Date().timeIntervalSince1970)).png")
        try pngData.write(to: localURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: localURL) }

        let remotePath = "/sdcard/Pictures/MacClipboard_\(Int(Date().timeIntervalSince1970)).png"
        let res = try await runADB(["push", localURL.path, remotePath], serial: serial)
        try validateADBResult(res, context: "Sync clipboard image")
        _ = try? await runADB(
            ["shell", "am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE", "-d", "file://\(remotePath)"],
            serial: serial
        )
        return remotePath
    }

    func foregroundPackage(serial: String) async -> String? {
        guard let out = try? await runADB(["shell", "dumpsys window | grep -E 'mFocusedApp|mCurrentFocus'"], serial: serial).output else {
            return nil
        }
        // Prefer mFocusedApp ActivityRecord line: "... u0 com.pkg.name/com.pkg.Activity ..."
        let lines = out.components(separatedBy: .newlines).reversed()
        for line in lines {
            if let range = line.range(of: " u0 ") {
                let rest = line[range.upperBound...]
                if let slash = rest.firstIndex(of: "/") {
                    let pkg = String(rest[..<slash]).trimmingCharacters(in: .whitespaces)
                    if !pkg.isEmpty && !pkg.contains("launcher") && pkg != "com.android.systemui" {
                        return pkg
                    }
                }
            }
        }
        return nil
    }

    func dropFileIntoForegroundApp(serial: String, localURL: URL) async throws -> String {
        let ext = localURL.pathExtension.lowercased()
        let isImage = ["jpg", "jpeg", "png", "webp", "gif", "heic"].contains(ext)
        let isVideo = ["mp4", "mov", "mkv", "webm"].contains(ext)
        let mimeType: String = {
            switch ext {
            case "jpg", "jpeg": return "image/jpeg"
            case "png": return "image/png"
            case "webp": return "image/webp"
            case "gif": return "image/gif"
            case "mp4": return "video/mp4"
            case "mov": return "video/quicktime"
            case "pdf": return "application/pdf"
            case "txt", "md": return "text/plain"
            default: return isImage ? "image/*" : (isVideo ? "video/*" : "*/*")
            }
        }()

        let remoteDir = (isImage || isVideo) ? "/sdcard/Pictures" : "/sdcard/Download"
        let fileName = localURL.lastPathComponent
        let remotePath = "\(remoteDir)/\(fileName)"
        let pushRes = try await runADB(["push", localURL.path, remotePath], serial: serial)
        try validateADBResult(pushRes, context: "Send file to phone")

        _ = try? await runADB(
            ["shell", "am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE", "-d", "file://\(remotePath)"],
            serial: serial
        )

        let mediaBaseURI = isImage
            ? "content://media/external/images/media"
            : (isVideo ? "content://media/external/video/media" : "content://media/external/file")

        let escapedName = fileName.replacingOccurrences(of: "'", with: "''")
        var contentURI: String?
        for _ in 0..<4 {
            let queryRes = try? await runADB(
                ["shell", "content query --uri \(mediaBaseURI) --projection _id --where \"_display_name='\(escapedName)'\" --sort \"_id DESC\""],
                serial: serial
            )
            if let output = queryRes?.output,
               let idRange = output.range(of: "_id=") {
                let tail = output[idRange.upperBound...]
                let idDigits = tail.prefix(while: { $0.isNumber })
                if !idDigits.isEmpty {
                    contentURI = "\(mediaBaseURI)/\(idDigits)"
                    break
                }
            }
            try? await Task.sleep(for: .milliseconds(300))
        }

        let targetPkg = await foregroundPackage(serial: serial)
        guard let uri = contentURI else {
            return "Saved \(fileName) to \(remoteDir) (ready to attach)"
        }

        if let pkg = targetPkg {
            let targeted = try? await runADB(
                ["shell", "am", "start", "-a", "android.intent.action.SEND", "-t", mimeType, "--eu", "android.intent.extra.STREAM", uri, "--grant-read-uri-permission", "-p", pkg],
                serial: serial
            )
            if let targeted, targeted.exitCode == 0 && !targeted.output.lowercased().contains("error:") {
                return "Sent \(fileName) to \(pkg)"
            }
        }

        _ = try? await runADB(
            ["shell", "am", "start", "-a", "android.intent.action.SEND", "-t", mimeType, "--eu", "android.intent.extra.STREAM", uri, "--grant-read-uri-permission"],
            serial: serial
        )
        return "Shared \(fileName) to active app"
    }

    func isDeviceLocked(serial: String) async -> Bool {
        guard let out = try? await runADB(["shell", "dumpsys trust | grep -i deviceLocked | head -n 1"], serial: serial).output else {
            return false
        }
        return out.contains("deviceLocked=1")
    }

    func prepareLockScreenForPasscode(serial: String) async {
        guard await isDeviceLocked(serial: serial) else { return }

        // 1. Wake display if dozing/asleep and wait until mWakefulness == Awake
        let initialWake = (try? await runADB(["shell", "dumpsys power | grep mWakefulness"], serial: serial).output) ?? ""
        if !initialWake.contains("Awake") {
            _ = try? await runADB(["shell", "input", "keyevent", "224"], serial: serial)
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(100))
                if let wakeOut = try? await runADB(["shell", "dumpsys power | grep mWakefulness"], serial: serial).output,
                   wakeOut.contains("Awake") {
                    break
                }
            }
            try? await Task.sleep(for: .milliseconds(200))
        }

        // 2. Automatically swipe up from lower-center to upper-center (scaled to device screen size)
        var swipeStartX = 360
        var swipeStartY = 1250
        var swipeEndY = 300
        if let sizeOut = try? await runADB(["shell", "wm size"], serial: serial).output {
            // e.g. "Physical size: 720x1604" or "Override size: ..."
            if let lastLine = sizeOut.components(separatedBy: .newlines).last(where: { $0.contains("x") }),
               let dimsPart = lastLine.split(separator: ":").last?.trimmingCharacters(in: .whitespacesAndNewlines) {
                let comps = dimsPart.split(separator: "x")
                if comps.count == 2, let w = Int(comps[0]), let h = Int(comps[1]), w > 0, h > 0 {
                    swipeStartX = w / 2
                    swipeStartY = Int(Double(h) * 0.78)
                    swipeEndY = Int(Double(h) * 0.22)
                }
            }
        }

        _ = try? await runADB(
            ["shell", "input swipe \(swipeStartX) \(swipeStartY) \(swipeStartX) \(swipeEndY) 250"],
            serial: serial
        )
        try? await Task.sleep(for: .milliseconds(350))
    }

    func submitPasscodeOnly(serial: String, passcode: String) async throws {
        let safePasscode = "'" + passcode
            .replacingOccurrences(of: "'", with: "'\\''")
            .replacingOccurrences(of: " ", with: "%s") + "'"
        let unlockCmd = "input text \(safePasscode) && input keyevent 66"
        let res = try await runADB(["shell", unlockCmd], serial: serial)
        try validateADBResult(res, context: "Unlock device")
    }

    enum DeviceAuthPromptState: Equatable, Sendable {
        case none
        case biometricPrompt
        case passcodePrompt
    }

    func detectAuthPromptState(serial: String) async -> DeviceAuthPromptState {
        let cmd = "dumpsys biometric | grep -m1 'CurrentSession:'; echo '---SEP---'; dumpsys window windows | grep -iE 'mCurrentFocus|ConfirmDeviceCredential|ConfirmLock|BiometricPrompt'"
        guard let out = try? await runADB(["shell", cmd], serial: serial).output else {
            return .none
        }
        let parts = out.components(separatedBy: "---SEP---")
        let bioLine = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let winText = parts.count > 1 ? parts[1] : ""

        if winText.localizedCaseInsensitiveContains("ConfirmDeviceCredential") ||
           winText.localizedCaseInsensitiveContains("ConfirmLockPIN") ||
           winText.localizedCaseInsensitiveContains("ConfirmLockPassword") ||
           winText.localizedCaseInsensitiveContains("AuthCredential") {
            return .passcodePrompt
        }

        if !bioLine.isEmpty && bioLine.contains("CurrentSession:") && !bioLine.contains("CurrentSession: null") {
            return .biometricPrompt
        }

        if winText.localizedCaseInsensitiveContains("BiometricPrompt") {
            return .biometricPrompt
        }

        return .none
    }

    func unlockInAppAuthPrompt(serial: String, passcode: String, promptState: DeviceAuthPromptState) async throws {
        if promptState == .biometricPrompt {
            // Switch BiometricPrompt to device credential (PIN/password) by locating the credential button
            let dumpCmd = "uiautomator dump /data/local/tmp/auth_ui.xml >/dev/null 2>&1 && cat /data/local/tmp/auth_ui.xml"
            if let xml = try? await runADB(["shell", dumpCmd], serial: serial).output,
               let tapPoint = findCredentialFallbackCenter(in: xml) {
                _ = try? await runADB(["shell", "input tap \(tapPoint.x) \(tapPoint.y)"], serial: serial)
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        try await submitPasscodeOnly(serial: serial, passcode: passcode)
    }

    private func findCredentialFallbackCenter(in xml: String) -> (x: Int, y: Int)? {
        // Match node with resource-id containing button_use_credential or text like "Use PIN" / "Use password" / "Use pattern"
        let pattern = #"<node[^>]+(button_use_credential|Use PIN|Use password|Use pattern|Use passcode)[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]""#
        let altPattern = #"<node[^>]+bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"[^>]+(button_use_credential|Use PIN|Use password|Use pattern|Use passcode)"#

        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
           match.numberOfRanges >= 6,
           let x1R = Range(match.range(at: 2), in: xml), let y1R = Range(match.range(at: 3), in: xml),
           let x2R = Range(match.range(at: 4), in: xml), let y2R = Range(match.range(at: 5), in: xml),
           let x1 = Int(xml[x1R]), let y1 = Int(xml[y1R]), let x2 = Int(xml[x2R]), let y2 = Int(xml[y2R]) {
            return ((x1 + x2) / 2, (y1 + y2) / 2)
        }

        if let regex = try? NSRegularExpression(pattern: altPattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
           match.numberOfRanges >= 5,
           let x1R = Range(match.range(at: 1), in: xml), let y1R = Range(match.range(at: 2), in: xml),
           let x2R = Range(match.range(at: 3), in: xml), let y2R = Range(match.range(at: 4), in: xml),
           let x1 = Int(xml[x1R]), let y1 = Int(xml[y1R]), let x2 = Int(xml[x2R]), let y2 = Int(xml[y2R]) {
            return ((x1 + x2) / 2, (y1 + y2) / 2)
        }

        return nil
    }

    func unlockDevice(serial: String, passcode: String) async throws {
        await prepareLockScreenForPasscode(serial: serial)
        try await submitPasscodeOnly(serial: serial, passcode: passcode)
    }

    func takeScreenshotToDesktop(serial: String) async throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let fileName = "Android_Screenshot_\(formatter.string(from: Date())).png"
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let destination = desktop.appendingPathComponent(fileName)
        let data = try await captureScreenPNGData(serial: serial)
        try data.write(to: destination)
        return destination
    }

    func captureScreenPNGData(serial: String) async throws -> Data {
        guard let adbPath else {
            throw ToolError.binaryNotFound("adb")
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: adbPath)
                process.arguments = ["-s", serial, "exec-out", "screencap", "-p"]
                process.environment = self.searchEnvironment

                let pipe = Pipe()
                process.standardOutput = pipe

                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 && !data.isEmpty {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: ToolError.commandFailed("Screen capture failed."))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func pushFile(serial: String, localURL: URL) async throws -> String {
        let ext = localURL.pathExtension.lowercased()
        if ext == "apk" {
            let res = try await runADB(["install", "-r", localURL.path], serial: serial)
            try validateADBResult(res, context: "APK install")
            let out = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return out.isEmpty ? "Installed \(localURL.lastPathComponent)" : out
        } else {
            _ = try await runADB(["shell", "mkdir", "-p", "/storage/emulated/0/Download"], serial: serial)
            let remote = "/storage/emulated/0/Download/\(localURL.lastPathComponent)"
            let res = try await runADB(["push", localURL.path, remote], serial: serial)
            try validateADBResult(res, context: "File transfer")
            _ = try? await runADB(
                ["shell", "am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE", "-d", "file://\(remote)"],
                serial: serial
            )
            return "Saved to phone Downloads: \(localURL.lastPathComponent)"
        }
    }

    // MARK: - Notifications

    func fetchNotifications(serial: String) async throws -> [PhoneNotification] {
        var res = try await runADB(["shell", "dumpsys", "notification", "--noredact"], serial: serial)
        if res.exitCode != 0 || res.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            res = try await runADB(["shell", "dumpsys", "notification"], serial: serial)
        }
        try validateADBResult(res, context: "Fetch notifications")

        var results: [PhoneNotification] = []
        var currentKey: String?
        var currentPkg = ""
        var currentTitle = ""
        var currentText = ""
        var currentBigText = ""
        var currentTextLines = ""
        var currentSubText = ""
        var currentSummaryText = ""
        var currentOngoing = false
        var currentGroupSummary = false

        func flushRecord() {
            guard let key = currentKey, !currentPkg.isEmpty else { return }
            let resolvedText = [currentBigText, currentText, currentTextLines, currentSummaryText]
                .first { !$0.isEmpty } ?? ""
            // Skip empty Android GROUP_SUMMARY container records so they don't post blank/package-name banners
            if currentGroupSummary && resolvedText.isEmpty { return }
            if !currentTitle.isEmpty || !resolvedText.isEmpty {
                results.append(
                    PhoneNotification(
                        id: key,
                        packageName: currentPkg,
                        title: currentTitle,
                        text: resolvedText,
                        subText: currentSubText,
                        isOngoing: currentOngoing
                    )
                )
            }
        }

        for rawLine in res.output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("NotificationRecord(") {
                flushRecord()
                currentKey = extractField("key=", in: line) ?? line
                currentPkg = extractField("pkg=", in: line) ?? ""
                currentTitle = ""
                currentText = ""
                currentBigText = ""
                currentTextLines = ""
                currentSubText = ""
                currentSummaryText = ""
                currentOngoing = line.contains("FLAG_ONGOING_EVENT") || line.contains("ongoing=true")
                currentGroupSummary = line.contains("GROUP_SUMMARY")
            } else if currentKey != nil {
                if line.hasPrefix("android.title=") {
                    currentTitle = cleanDumpValue(String(line.dropFirst("android.title=".count)))
                } else if line.hasPrefix("android.text=") {
                    currentText = cleanDumpValue(String(line.dropFirst("android.text=".count)))
                } else if line.hasPrefix("android.bigText=") {
                    currentBigText = cleanDumpValue(String(line.dropFirst("android.bigText=".count)))
                } else if line.hasPrefix("android.textLines=") {
                    currentTextLines = cleanDumpValue(String(line.dropFirst("android.textLines=".count)))
                } else if line.hasPrefix("android.subText=") {
                    currentSubText = cleanDumpValue(String(line.dropFirst("android.subText=".count)))
                } else if line.hasPrefix("android.summaryText=") {
                    currentSummaryText = cleanDumpValue(String(line.dropFirst("android.summaryText=".count)))
                } else if line.contains("FLAG_ONGOING_EVENT") {
                    currentOngoing = true
                } else if line.contains("GROUP_SUMMARY") {
                    currentGroupSummary = true
                } else if line.hasPrefix("Notification List:") == false && line.hasPrefix("Snoozed notifications:") {
                    flushRecord()
                    currentKey = nil
                }
            }
        }
        flushRecord()
        return results
    }

    func dismissNotification(serial: String, key: String) async throws {
        let escapedKey = key.replacingOccurrences(of: "'", with: "'\\''")
        let res = try await runADB(["shell", "cmd notification snooze --for 86400000 '\(escapedKey)'"], serial: serial)
        try validateADBResult(res, context: "Dismiss notification")
    }

    private func extractField(_ prefix: String, in line: String) -> String? {
        guard let range = line.range(of: prefix) else { return nil }
        let rest = line[range.upperBound...]
        let end = rest.firstIndex(where: { $0.isWhitespace || $0 == ")" }) ?? rest.endIndex
        return String(rest[..<end])
    }

    private func cleanDumpValue(_ raw: String) -> String {
        var val = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if val == "null" || val == "(null)" { return "" }
        for prefix in ["SpannableStringBuilder (", "SpannableString (", "String ("] {
            if let paren = val.range(of: prefix) {
                val = String(val[paren.upperBound...])
                if val.hasSuffix(")") { val.removeLast() }
                break
            }
        }
        if val.hasPrefix("[") && val.hasSuffix("]") && val.count >= 2 {
            val = String(val.dropFirst().dropLast())
        }
        return val.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Phone Calls

    func getCallState(serial: String) async throws -> PhoneCallInfo {
        let res = try await runADB(["shell", "dumpsys", "telephony.registry"], serial: serial)
        try validateADBResult(res, context: "Call state")
        var state: CallState = .idle
        var number = ""
        for rawLine in res.output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("mCallState=") {
                if let val = Int(line.dropFirst("mCallState=".count).trimmingCharacters(in: .whitespaces)),
                   let parsed = CallState(rawValue: val) {
                    state = parsed
                    if state != .idle { break }
                }
            } else if line.hasPrefix("mCallIncomingNumber=") {
                let candidate = String(line.dropFirst("mCallIncomingNumber=".count)).trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty && candidate != "null" {
                    number = candidate
                }
            }
        }
        if state != .idle && number.isEmpty {
            if let notifList = try? await fetchNotifications(serial: serial),
               let dialerNotif = notifList.first(where: { $0.packageName.contains("dialer") || $0.packageName.contains("telecom") }) {
                let title = dialerNotif.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty && title.lowercased() != "incoming call" && title.lowercased() != "ongoing call" {
                    number = title
                }
            }
        }
        return PhoneCallInfo(state: state, number: number)
    }

    func placeCall(serial: String, number: String) async throws {
        let cleaned = number.trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { $0.isNumber || $0 == "+" || $0 == "*" || $0 == "#" }
        guard !cleaned.isEmpty else {
            throw ToolError.commandFailed("Enter a valid phone number.")
        }
        let encoded = cleaned.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cleaned
        let callRes = try await runADB(
            ["shell", "am", "start", "-W", "-a", "android.intent.action.CALL", "-d", "tel:\(encoded)"],
            serial: serial
        )
        if callRes.exitCode != 0 || callRes.output.contains("SecurityException") || callRes.output.contains("Error:") {
            let dialRes = try await runADB(
                ["shell", "am", "start", "-W", "-a", "android.intent.action.DIAL", "-d", "tel:\(encoded)"],
                serial: serial
            )
            try validateADBResult(dialRes, context: "Dial number")
        }
    }

    func fetchContacts(serial: String) async throws -> [PhoneContact] {
        let res = try await runADB(
            ["shell", "content", "query", "--uri", "content://com.android.contacts/data/phones", "--projection", "raw_contact_id:display_name:data1"],
            serial: serial
        )
        try validateADBResult(res, context: "Fetch contacts")
        var contacts: [PhoneContact] = []
        var seen = Set<String>()
        for line in res.output.components(separatedBy: .newlines) {
            let fields = parseContentRow(line)
            guard let name = fields["display_name"], let number = fields["data1"],
                  !name.isEmpty, !number.isEmpty else { continue }
            let rawId = fields["raw_contact_id"] ?? ""
            let key = "\(name)|\(number)"
            if seen.insert(key).inserted {
                contacts.append(PhoneContact(id: key, rawContactId: rawId, name: name, number: number))
            }
        }
        return contacts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func updateContact(serial: String, rawContactId: String, newName: String, newNumber: String) async throws {
        guard !rawContactId.isEmpty else {
            throw ToolError.commandFailed("Contact ID unavailable for editing.")
        }
        let safeName = newName.replacingOccurrences(of: "'", with: "'\\''")
        let safeNum = newNumber.replacingOccurrences(of: "'", with: "'\\''")

        let nameCmd = "content update --uri content://com.android.contacts/data --where \"raw_contact_id=\(rawContactId) AND mimetype='vnd.android.cursor.item/name'\" --bind data1:s:'\(safeName)'"
        let phoneCmd = "content update --uri content://com.android.contacts/data --where \"raw_contact_id=\(rawContactId) AND mimetype='vnd.android.cursor.item/phone_v2'\" --bind data1:s:'\(safeNum)'"

        let res1 = try await runADB(["shell", nameCmd], serial: serial)
        try validateADBResult(res1, context: "Update contact name")
        let res2 = try await runADB(["shell", phoneCmd], serial: serial)
        try validateADBResult(res2, context: "Update contact number")
    }

    func fetchRecentCalls(serial: String) async throws -> [RecentCall] {
        let res = try await runADB(
            ["shell", "content query --uri content://call_log/calls --projection name:number:type:date:duration --sort 'date DESC'"],
            serial: serial
        )
        try validateADBResult(res, context: "Fetch recent calls")
        var calls: [RecentCall] = []
        for (idx, line) in res.output.components(separatedBy: .newlines).enumerated() {
            let fields = parseContentRow(line)
            guard let number = fields["number"], !number.isEmpty else { continue }
            let name = fields["name"] ?? ""
            let typeInt = Int(fields["type"] ?? "1") ?? 1
            let type = RecentCallType(rawValue: typeInt) ?? .incoming
            let dateMs = Double(fields["date"] ?? "0") ?? 0
            let date = dateMs > 0 ? Date(timeIntervalSince1970: dateMs / 1000.0) : Date()
            let duration = Int(fields["duration"] ?? "0") ?? 0
            let id = "\(fields["date"] ?? String(idx))_\(number)_\(idx)"
            calls.append(RecentCall(id: id, name: name == "NULL" ? "" : name, number: number, type: type, date: date, durationSeconds: duration))
            if calls.count >= 80 { break }
        }
        return calls
    }

    private func parseContentRow(_ line: String) -> [String: String] {
        guard line.hasPrefix("Row:") else { return [:] }
        var result: [String: String] = [:]
        // Strip "Row: <num> "
        guard let firstSpace = line.dropFirst(4).trimmingCharacters(in: .whitespaces).firstIndex(where: { $0.isWhitespace }) else {
            return [:]
        }
        let body = String(line.dropFirst(4).trimmingCharacters(in: .whitespaces)[firstSpace...]).trimmingCharacters(in: .whitespaces)
        // Parse key=value pairs separated by ", " where keys are known identifiers
        let keys = ["raw_contact_id=", "display_name=", "data1=", "name=", "number=", "type=", "date=", "duration=", "_data=", "orientation="]
        var positions: [(key: String, start: String.Index, valueStart: String.Index)] = []
        for key in keys {
            var searchStart = body.startIndex
            while let range = body.range(of: key, range: searchStart..<body.endIndex) {
                let validBoundary = range.lowerBound == body.startIndex || body[body.index(before: range.lowerBound)] == " "
                if validBoundary {
                    let cleanKey = String(key.dropLast())
                    positions.append((cleanKey, range.lowerBound, range.upperBound))
                }
                searchStart = range.upperBound
            }
        }
        positions.sort { $0.start < $1.start }
        for i in 0..<positions.count {
            let valStart = positions[i].valueStart
            let valEnd: String.Index
            if i + 1 < positions.count {
                let nextStart = positions[i + 1].start
                let slice = body[valStart..<nextStart]
                if slice.hasSuffix(", ") {
                    valEnd = body.index(nextStart, offsetBy: -2)
                } else {
                    valEnd = nextStart
                }
            } else {
                valEnd = body.endIndex
            }
            let val = String(body[valStart..<valEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            result[positions[i].key] = val
        }
        return result
    }

    // MARK: - Continuity Camera

    func getDisplayOrientation(serial: String) async -> Int? {
        guard let res = try? await runADB(["shell", "dumpsys", "display"], serial: serial),
              res.exitCode == 0 else {
            return nil
        }
        for rawLine in res.output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("mCurrentOrientation="),
               let val = Int(line.dropFirst("mCurrentOrientation=".count).trimmingCharacters(in: .whitespaces)) {
                return val
            }
        }
        return nil
    }

    // MARK: - Universal Clipboard & Call Audio

    func launchCallAudioBridge(
        serial: String,
        onTermination: @escaping @Sendable () -> Void
    ) throws -> Process {
        guard let scrcpyPath else {
            throw ToolError.binaryNotFound("scrcpy")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: scrcpyPath)
        process.arguments = ["-s", serial, "--no-video", "--no-window", "--audio-source=voice-call", "--audio-buffer=150"]
        process.environment = searchEnvironment
        process.terminationHandler = { _ in onTermination() }
        try process.run()
        return process
    }

    func setPhoneClipboard(serial: String, text: String) async throws {
        let singleQuoted = "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let res = try await runADB(["shell", "cmd clipboard set \(singleQuoted)"], serial: serial)
        let trimmed = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("No shell command implementation") {
            throw ToolError.commandFailed("UNSUPPORTED_CMD_CLIPBOARD")
        }
        try validateADBResult(res, context: "Set phone clipboard")
    }

    func getPhoneClipboard(serial: String) async throws -> String {
        let res = try await runADB(["shell", "cmd", "clipboard", "get"], serial: serial)
        let trimmed = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("No shell command implementation") {
            throw ToolError.commandFailed("UNSUPPORTED_CMD_CLIPBOARD")
        }
        try validateADBResult(res, context: "Get phone clipboard")
        return res.output.trimmingCharacters(in: .newlines)
    }
}

/// Native macOS Bonjour (`mDNSResponder`) browser + IPv4 resolver for `_adb-tls-pairing._tcp` / `_adb-tls-connect._tcp`.
private final class BonjourMdnsFinder: NSObject, NetServiceBrowserDelegate, NetServiceDelegate, @unchecked Sendable {
    private nonisolated(unsafe) static var activeFinders: [ObjectIdentifier: BonjourMdnsFinder] = [:]
    private final class Holder: @unchecked Sendable { var finder: BonjourMdnsFinder? }

    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private let matchingInstance: String?
    private let matchingHost: String?
    private var continuation: CheckedContinuation<String?, Never>?
    private var timeoutWork: DispatchWorkItem?

    static func findEndpoint(
        serviceType: String,
        matchingInstance: String?,
        matchingHost: String?,
        timeoutSeconds: TimeInterval
    ) async -> String? {
        let holder = Holder()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                DispatchQueue.main.async {
                    let finder = BonjourMdnsFinder(
                        matchingInstance: matchingInstance,
                        matchingHost: matchingHost,
                        continuation: cont
                    )
                    holder.finder = finder
                    activeFinders[ObjectIdentifier(finder)] = finder
                    finder.start(serviceType: serviceType, timeoutSeconds: timeoutSeconds)
                }
            }
        } onCancel: {
            DispatchQueue.main.async {
                holder.finder?.finish(with: nil)
            }
        }
    }

    private init(matchingInstance: String?, matchingHost: String?, continuation: CheckedContinuation<String?, Never>) {
        self.matchingInstance = matchingInstance
        self.matchingHost = matchingHost
        self.continuation = continuation
        super.init()
    }

    private func start(serviceType: String, timeoutSeconds: TimeInterval) {
        browser.delegate = self
        browser.searchForServices(ofType: serviceType, inDomain: "local.")

        let work = DispatchWorkItem { [weak self] in
            self?.finish(with: nil)
        }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds, execute: work)
    }

    private func finish(with result: String?) {
        Self.activeFinders.removeValue(forKey: ObjectIdentifier(self))
        guard let cont = continuation else { return }
        continuation = nil
        timeoutWork?.cancel()
        timeoutWork = nil
        browser.stop()
        for svc in services {
            svc.stop()
            svc.delegate = nil
        }
        services.removeAll()
        cont.resume(returning: result)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        if let matchingInstance, !service.name.contains(matchingInstance) {
            return
        }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 5.0)
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        // Retry resolution once if Bonjour returned a transient error while phone is advertising
        sender.resolve(withTimeout: 3.0)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard sender.port > 0, let addresses = sender.addresses else { return }
        for addrData in addresses {
            let ip = addrData.withUnsafeBytes { rawBuf -> String? in
                guard let sa = rawBuf.bindMemory(to: sockaddr.self).baseAddress else { return nil }
                guard sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
                var sin = rawBuf.load(as: sockaddr_in.self)
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                return inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)).map { String(cString: $0) }
            }
            if let ip {
                if let matchingHost, ip != matchingHost {
                    continue
                }
                finish(with: "\(ip):\(sender.port)")
                return
            }
        }
    }
}
