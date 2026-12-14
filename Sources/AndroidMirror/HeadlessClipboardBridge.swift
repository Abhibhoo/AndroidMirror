import Foundation
import AppKit
import Network

/// Headless Universal Clipboard bridge using `scrcpy-server` directly over ADB sockets
/// (`video=false audio=false control=true`), eliminating any external `scrcpy`/SDL window or Dock icon.
@MainActor
final class HeadlessClipboardBridge {
    private let adbService: ADBService
    private var serial: String?
    private var localPort: UInt16 = 27240
    private var serverProcess: Process?
    private var controlConn: NWConnection?
    private var pasteboardPollTimer: Timer?
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var lastSyncedFromPhone: String = ""
    private var isStopping = false
    private let queue = DispatchQueue(label: "com.abhibhoo.AndroidMirror.clipboardBridge")

    var onPhoneClipboard: ((String) -> Void)?

    init(adbService: ADBService) {
        self.adbService = adbService
    }

    var isRunning: Bool {
        serverProcess?.isRunning == true
    }

    func start(serial: String) {
        stop()
        isStopping = false
        self.serial = serial
        self.lastChangeCount = NSPasteboard.general.changeCount

        Task { [weak self] in
            guard let self else { return }
            do {
                guard let adbPath = adbService.adbPath else {
                    throw ToolError.binaryNotFound("adb")
                }
                let serverJar = try resolveScrcpyServerPath()
                let scid = String(format: "%08x", UInt32.random(in: 1...0x7FFFFFFF))
                let port = UInt16.random(in: 27300...27399)
                self.localPort = port

                let pushRes = try await adbService.runADB(
                    ["push", serverJar, "/data/local/tmp/scrcpy-server.jar"],
                    serial: serial
                )
                if pushRes.exitCode != 0 {
                    throw ToolError.commandFailed(pushRes.output)
                }

                let fwdRes = try await adbService.runADB(
                    ["forward", "tcp:\(port)", "localabstract:scrcpy_\(scid)"],
                    serial: serial
                )
                if fwdRes.exitCode != 0 {
                    throw ToolError.commandFailed(fwdRes.output)
                }

                let serverCmd = "CLASSPATH=/data/local/tmp/scrcpy-server.jar app_process / com.genymobile.scrcpy.Server 5.1 scid=\(scid) log_level=info video=false audio=false control=true tunnel_forward=true cleanup=false send_dummy_byte=true send_device_meta=false clipboard_autosync=true"

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: adbPath)
                proc.arguments = ["-s", serial, "shell", serverCmd]
                proc.standardInput = FileHandle.nullDevice
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                proc.terminationHandler = { [weak self] _ in
                    Task { @MainActor in
                        guard let self, !self.isStopping else { return }
                        self.stop()
                    }
                }
                try proc.run()
                self.serverProcess = proc

                try await connectControlSocket(port: port)
                startMacPasteboardMonitor()
            } catch {
                self.stop()
            }
        }
    }

    func stop() {
        isStopping = true
        pasteboardPollTimer?.invalidate()
        pasteboardPollTimer = nil

        controlConn?.cancel()
        controlConn = nil

        if let proc = serverProcess, proc.isRunning {
            proc.terminate()
        }
        serverProcess = nil

        if let serial {
            let port = localPort
            Task.detached { [adbService] in
                _ = try? await adbService.runADB(["forward", "--remove", "tcp:\(port)"], serial: serial)
            }
        }
        serial = nil
    }

    func sendClipboardToPhone(_ text: String) {
        guard !text.isEmpty, let conn = controlConn else { return }
        let packet = ScrcpyControlEncoder.setClipboard(text: text, paste: false)
        conn.send(content: packet, completion: .contentProcessed { _ in })
    }

    // MARK: - Private

    private func startMacPasteboardMonitor() {
        pasteboardPollTimer?.invalidate()
        lastChangeCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkMacPasteboard()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pasteboardPollTimer = timer
    }

    private func checkMacPasteboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount
        guard let text = pb.string(forType: .string), !text.isEmpty else { return }
        if text == lastSyncedFromPhone { return }
        sendClipboardToPhone(text)
    }

    private func resolveScrcpyServerPath() throws -> String {
        if let bundled = Bundle.main.url(forResource: "scrcpy-server", withExtension: nil)?.path,
           FileManager.default.fileExists(atPath: bundled) {
            return bundled
        }
        let candidates = [
            "/opt/homebrew/Cellar/scrcpy/5.1/share/scrcpy/scrcpy-server",
            "/opt/homebrew/share/scrcpy/scrcpy-server",
            "/usr/local/share/scrcpy/scrcpy-server"
        ]
        for c in candidates where FileManager.default.fileExists(atPath: c) {
            return c
        }
        if let scrcpyBin = adbService.scrcpyPath {
            let resolved = URL(fileURLWithPath: scrcpyBin).resolvingSymlinksInPath()
            let candidate = resolved.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("share/scrcpy/scrcpy-server").path
            if FileManager.default.fileExists(atPath: candidate) {
                return candidate
            }
        }
        throw ToolError.commandFailed("scrcpy-server binary not found.")
    }

    private func connectControlSocket(port: UInt16) async throws {
        var conn: NWConnection?
        for _ in 0..<30 {
            if isStopping { return }
            let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
            let candidate = NWConnection(to: endpoint, using: .tcp)
            let ok = await startConnection(candidate)
            if ok {
                // adb forward accepts TCP before scrcpy-server is listening and closes immediately if not ready.
                // Reading the 1-byte dummy byte verifies scrcpy-server actually accepted the socket.
                if (try? await receiveExact(on: candidate, length: 1)) != nil {
                    conn = candidate
                    break
                }
            }
            candidate.cancel()
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        guard let ctrl = conn else {
            throw ToolError.commandFailed("Timed out connecting to clipboard socket.")
        }
        self.controlConn = ctrl

        Task.detached { [weak self] in
            await self?.readDeviceMessages(on: ctrl)
        }
    }

    private func startConnection(_ conn: NWConnection) async -> Bool {
        await withCheckedContinuation { cont in
            final class Once: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func finish(_ cont: CheckedContinuation<Bool, Never>, _ val: Bool) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !done else { return }
                    done = true
                    cont.resume(returning: val)
                }
            }
            let once = Once()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.finish(cont, true)
                case .failed, .cancelled:
                    once.finish(cont, false)
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
    }

    private func readDeviceMessages(on conn: NWConnection) async {
        while !isStopping {
            do {
                let typeByte = try await receiveExact(on: conn, length: 1)
                let msgType = typeByte[0]
                if msgType == 0 {
                    // DEVICE_MSG_TYPE_CLIPBOARD: 4-byte length BE + UTF-8 text
                    let lenData = try await receiveExact(on: conn, length: 4)
                    let length = Int(lenData.readUInt32BE(at: 0))
                    if length > 0 && length <= 4_000_000 {
                        let textData = try await receiveExact(on: conn, length: length)
                        if let text = String(data: textData, encoding: .utf8), !text.isEmpty {
                            await MainActor.run {
                                self.lastSyncedFromPhone = text
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(text, forType: .string)
                                self.lastChangeCount = NSPasteboard.general.changeCount
                                self.onPhoneClipboard?(text)
                            }
                        }
                    }
                } else if msgType == 1 {
                    // DEVICE_MSG_TYPE_ACK_CLIPBOARD: 8-byte sequence
                    _ = try await receiveExact(on: conn, length: 8)
                }
            } catch {
                break
            }
        }
        if !isStopping {
            await MainActor.run {
                self.stop()
            }
        }
    }

    private func receiveExact(on conn: NWConnection, length: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            conn.receive(minimumIncompleteLength: length, maximumLength: length) { data, _, _, error in
                if let error {
                    cont.resume(throwing: error)
                } else if let data, data.count == length {
                    cont.resume(returning: data)
                } else {
                    cont.resume(throwing: ToolError.commandFailed("Clipboard socket closed"))
                }
            }
        }
    }
}
