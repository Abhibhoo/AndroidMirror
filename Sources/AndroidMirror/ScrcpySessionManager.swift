import Foundation
import AppKit
import Network
import AVFoundation

struct ScrcpyCameraConfig: Sendable {
    let facing: CameraFacing
    let resolution: String
    let fps: Int
    let torch: Bool
    let captureOrientation: String
}

@MainActor
final class ScrcpySessionManager: ObservableObject {
    @Published var isConnected = false
    @Published var deviceTitle = "Phone Mirroring"
    @Published var streamWidth: Int = 484
    @Published var streamHeight: Int = 1080
    @Published var errorMessage: String?
    @Published var isInputRestricted = false
    @Published var isAudioMuted: Bool = UserDefaults.standard.bool(forKey: "mirrorAudioMuted") {
        didSet {
            UserDefaults.standard.set(isAudioMuted, forKey: "mirrorAudioMuted")
            audioEngine?.mainMixerNode.outputVolume = isAudioMuted ? 0.0 : 1.0
        }
    }

    private let adbService: ADBService
    private static var pushedServerSerials = Set<String>()
    private var serial: String?
    private var localPort: UInt16 = 27189
    private var serverProcess: Process?
    private var videoConn: NWConnection?
    private var audioConn: NWConnection?
    private var controlConn: NWConnection?
    private var audioEngine: AVAudioEngine?
    private var audioPlayer: AVAudioPlayerNode?
    private var audioFormat: AVAudioFormat?
    private var decoder: H264StreamDecoder?
    private var isStopping = false
    private var preferredTitle: String?
    private let controlQueue = DispatchQueue(label: "com.abhibhoo.AndroidMirror.scrcpyControl")
    private let audioQueue = DispatchQueue(label: "com.abhibhoo.AndroidMirror.scrcpyAudio")
    private let videoQueue = DispatchQueue(label: "com.abhibhoo.AndroidMirror.scrcpyVideo")

    var onDimensionsChanged: ((Int, Int) -> Void)?
    var onSessionEnded: (() -> Void)?

    init(adbService: ADBService) {
        self.adbService = adbService
    }

    func start(
        serial: String,
        displayLayer: AVSampleBufferDisplayLayer,
        turnScreenOff: Bool,
        stayAwake: Bool,
        windowTitle: String? = nil,
        appPackage: String? = nil,
        useVirtualDisplay: Bool = false,
        virtualDisplaySize: String = "",
        cameraConfig: ScrcpyCameraConfig? = nil
    ) {
        cleanupResources(notifyEnded: false)
        isStopping = false
        errorMessage = nil
        self.serial = serial
        self.preferredTitle = windowTitle
        if let windowTitle, !windowTitle.isEmpty {
            self.deviceTitle = windowTitle
        }

        let dec = H264StreamDecoder(displayLayer: displayLayer)
        dec.enableVirtualCameraOutput = (cameraConfig != nil)
        dec.onDimensionsChanged = { [weak self] w, h in
            Task { @MainActor in
                guard let self else { return }
                if self.streamWidth != w || self.streamHeight != h {
                    self.streamWidth = w
                    self.streamHeight = h
                    self.onDimensionsChanged?(w, h)
                }
            }
        }
        self.decoder = dec

        Task { [weak self] in
            guard let self else { return }
            do {
                guard let adbPath = adbService.adbPath else {
                    throw ToolError.binaryNotFound("adb")
                }
                let serverJar = try resolveScrcpyServerPath()
                let scid = String(format: "%08x", UInt32.random(in: 1...0x7FFFFFFF))
                let port = UInt16.random(in: 27185...27299)
                self.localPort = port

                // 1. Push scrcpy-server to device once per serial
                if !Self.pushedServerSerials.contains(serial) {
                    let pushRes = try await adbService.runADB(
                        ["push", serverJar, "/data/local/tmp/scrcpy-server.jar"],
                        serial: serial
                    )
                    if pushRes.exitCode != 0 {
                        throw ToolError.commandFailed(pushRes.output)
                    }
                    Self.pushedServerSerials.insert(serial)
                }

                // 2. Forward TCP port
                let fwdRes = try await adbService.runADB(
                    ["forward", "tcp:\(port)", "localabstract:scrcpy_\(scid)"],
                    serial: serial
                )
                if fwdRes.exitCode != 0 {
                    throw ToolError.commandFailed(fwdRes.output)
                }

                // 3. Launch app_process scrcpy-server
                var serverCmd = ""
                if let cam = cameraConfig {
                    serverCmd = "CLASSPATH=/data/local/tmp/scrcpy-server.jar app_process / com.genymobile.scrcpy.Server 5.1 scid=\(scid) log_level=info video=true video_source=camera camera_facing=\(cam.facing.rawValue) camera_fps=\(cam.fps) capture_orientation=\(cam.captureOrientation) audio=false control=false tunnel_forward=true cleanup=false"
                    if !cam.resolution.isEmpty {
                        serverCmd += " camera_size=\(cam.resolution)"
                    }
                    if cam.torch && cam.facing == .back {
                        serverCmd += " camera_torch=true"
                    }
                } else {
                    serverCmd = "CLASSPATH=/data/local/tmp/scrcpy-server.jar app_process / com.genymobile.scrcpy.Server 5.1 scid=\(scid) log_level=info video=true audio=true audio_codec=raw control=true tunnel_forward=true cleanup=false max_size=1080"
                    if let appPackage {
                        if useVirtualDisplay {
                            let spec = virtualDisplaySize.trimmingCharacters(in: .whitespacesAndNewlines)
                            serverCmd += spec.isEmpty ? " new_display=" : " new_display=\(spec)"
                        }
                        serverCmd += " start_app=+\(appPackage)"
                    } else {
                        if turnScreenOff {
                            serverCmd += " power_off_on_close=false"
                        }
                        if stayAwake {
                            serverCmd += " stay_awake=true"
                        }
                    }
                }

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: adbPath)
                proc.arguments = ["-s", serial, "shell", serverCmd]
                proc.terminationHandler = { [weak self] _ in
                    Task { @MainActor in
                        guard let self, !self.isStopping else { return }
                        self.stop()
                    }
                }
                try proc.run()
                self.serverProcess = proc

                // 4. Connect video, audio & (when mirroring) control sockets
                try await connectSockets(port: port, connectAudio: cameraConfig == nil, connectControl: cameraConfig == nil)
                if cameraConfig == nil {
                    if turnScreenOff {
                        sendControl(ScrcpyControlEncoder.setDisplayPower(on: false))
                    }
                    await checkInputInjectionPermission()
                }
            } catch {
                self.errorMessage = error.localizedDescription
                self.stop()
            }
        }
    }

    func stop() {
        guard !isStopping else { return }
        cleanupResources(notifyEnded: true)
    }

    private func cleanupResources(notifyEnded: Bool) {
        isStopping = true
        isConnected = false
        isInputRestricted = false

        videoConn?.cancel()
        videoConn = nil
        audioConn?.cancel()
        audioConn = nil
        controlConn?.cancel()
        controlConn = nil

        audioPlayer?.stop()
        audioEngine?.stop()
        audioPlayer = nil
        audioEngine = nil
        audioFormat = nil

        if let proc = serverProcess, proc.isRunning {
            proc.terminate()
        }
        serverProcess = nil

        decoder?.reset()
        decoder = nil

        if let serial {
            let port = localPort
            let service = adbService
            Task {
                _ = try? await service.runADB(["forward", "--remove", "tcp:\(port)"], serial: serial)
            }
        }
        if notifyEnded {
            onSessionEnded?()
        }
    }

    func sendControl(_ data: Data) {
        guard let conn = controlConn else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    func sendKeyTap(_ keycode: Int32) {
        for pkt in ScrcpyControlEncoder.keyTap(keycode: keycode) {
            sendControl(pkt)
        }
    }

    func setDisplayPower(on: Bool) {
        sendControl(ScrcpyControlEncoder.setDisplayPower(on: on))
    }

    func checkInputInjectionPermission() async {
        guard let serial else { return }
        if let res = try? await adbService.runADB(["shell", "input", "keyevent", "0"], serial: serial) {
            let restricted = res.output.contains("INJECT_EVENTS") || res.output.contains("SecurityException")
            self.isInputRestricted = restricted
        }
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
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return path
        }
        if let scrcpyBin = adbService.scrcpyPath {
            let resolved = URL(fileURLWithPath: scrcpyBin).resolvingSymlinksInPath()
            let shareServer = resolved.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("share/scrcpy/scrcpy-server").path
            if FileManager.default.fileExists(atPath: shareServer) {
                return shareServer
            }
        }
        throw ToolError.commandFailed("scrcpy-server binary not found.")
    }

    private func connectSockets(port: UInt16, connectAudio: Bool, connectControl: Bool) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ToolError.commandFailed("Invalid port \(port)")
        }

        // Wait up to ~3.5s for server socket to start accepting and send dummy byte
        var connectedVideo: NWConnection?
        var firstDummy: Data?

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 5
        tcpOptions.keepaliveInterval = 2
        let tcpParams = NWParameters(tls: nil, tcp: tcpOptions)

        for _ in 0..<60 {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(40))
            let candidate = NWConnection(host: .ipv4(.loopback), port: nwPort, using: tcpParams)
            do {
                try await startConnection(candidate, queue: videoQueue)
                let dummy = try await receiveExact(on: candidate, length: 1)
                connectedVideo = candidate
                firstDummy = dummy
                break
            } catch {
                candidate.cancel()
            }
        }

        guard let vid = connectedVideo, firstDummy != nil else {
            throw ToolError.commandFailed("Timed out connecting to scrcpy-server video socket.")
        }
        self.videoConn = vid

        if connectAudio {
            let aud = NWConnection(host: .ipv4(.loopback), port: nwPort, using: tcpParams)
            do {
                try await startConnection(aud, queue: audioQueue)
                self.audioConn = aud
                setupAudioEngine()
                Task.detached(priority: .high) { [weak self] in
                    await self?.runAudioReadLoop(connection: aud)
                }
            } catch {
                aud.cancel()
            }
        }

        if connectControl {
            let ctrl = NWConnection(host: .ipv4(.loopback), port: nwPort, using: tcpParams)
            try await startConnection(ctrl, queue: controlQueue)
            self.controlConn = ctrl
            Task.detached { [weak self] in
                await self?.runControlReadLoop(connection: ctrl)
            }
        }

        // Read 64-byte device name + 16-byte video stream header (codec 4 + flags 4 + width 4 + height 4)
        let nameData = try await receiveExact(on: vid, length: 64)
        let rawName = nameData.split(separator: 0, maxSplits: 1).first.map { Data($0) } ?? nameData
        if let preferredTitle, !preferredTitle.isEmpty {
            self.deviceTitle = preferredTitle
        } else if let name = String(data: rawName, encoding: .utf8), !name.isEmpty {
            self.deviceTitle = name
        }

        let header = try await receiveExact(on: vid, length: 16)
        let width = Int(header.readUInt32BE(at: 8))
        let height = Int(header.readUInt32BE(at: 12))
        if width > 0 && height > 0 {
            self.streamWidth = width
            self.streamHeight = height
            self.onDimensionsChanged?(width, height)
        }
        self.isConnected = true

        // Start continuous packet reader loop
        Task.detached(priority: .high) { [weak self] in
            await self?.runVideoReadLoop(connection: vid)
        }
    }

    private func runVideoReadLoop(connection: NWConnection) async {
        while !isStopping {
            do {
                let pktHeader = try await receiveExact(on: connection, length: 12)
                let size = Int(pktHeader.readUInt32BE(at: 8))
                if size <= 0 || size > 16_000_000 { continue }
                let payload = try await receiveExact(on: connection, length: size)
                decoder?.decodePacket(annexBData: payload)
            } catch {
                await MainActor.run {
                    if !self.isStopping {
                        self.stop()
                    }
                }
                break
            }
        }
    }

    private func setupAudioEngine() {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: false
        ) else { return }

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = isAudioMuted ? 0.0 : 1.0
        do {
            try engine.start()
            player.play()
            self.audioEngine = engine
            self.audioPlayer = player
            self.audioFormat = format
        } catch {
            engine.stop()
        }
    }

    private func runAudioReadLoop(connection: NWConnection) async {
        do {
            // Read 4-byte audio codec ID ("raw\0")
            _ = try await receiveExact(on: connection, length: 4)
            while !isStopping {
                let pktHeader = try await receiveExact(on: connection, length: 12)
                let size = Int(pktHeader.readUInt32BE(at: 8))
                if size <= 0 || size > 1_048_576 { continue }
                let payload = try await receiveExact(on: connection, length: size)
                schedulePCM16Audio(payload)
            }
        } catch {
            // Audio stream ended
        }
    }

    private func runControlReadLoop(connection: NWConnection) async {
        while !isStopping {
            do {
                let typeByte = try await receiveExact(on: connection, length: 1)
                let msgType = typeByte[0]
                if msgType == 0 {
                    // DEVICE_MSG_TYPE_CLIPBOARD: 4-byte length BE + UTF-8 text
                    let lenData = try await receiveExact(on: connection, length: 4)
                    let length = Int(lenData.readUInt32BE(at: 0))
                    if length > 0 && length <= 4_000_000 {
                        let textData = try await receiveExact(on: connection, length: length)
                        if let text = String(data: textData, encoding: .utf8), !text.isEmpty {
                            await MainActor.run {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(text, forType: .string)
                            }
                        }
                    }
                } else if msgType == 1 {
                    // DEVICE_MSG_TYPE_ACK_CLIPBOARD: 8-byte sequence
                    _ = try await receiveExact(on: connection, length: 8)
                }
            } catch {
                break
            }
        }
    }

    private func schedulePCM16Audio(_ data: Data) {
        guard let player = audioPlayer, let format = audioFormat else { return }
        let frameCount = data.count / 4 // 2 channels * 2 bytes (Int16)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let left = buffer.floatChannelData?[0],
              let right = buffer.floatChannelData?[1] else { return }
        buffer.frameLength = AVAudioFrameCount(frameCount)

        data.withUnsafeBytes { rawBuf in
            let samples = rawBuf.bindMemory(to: Int16.self)
            let scale: Float = 1.0 / 32768.0
            for i in 0..<frameCount {
                left[i] = Float(Int16(littleEndian: samples[i * 2])) * scale
                right[i] = Float(Int16(littleEndian: samples[i * 2 + 1])) * scale
            }
        }
        player.scheduleBuffer(buffer, completionHandler: nil)
    }

    private final class ResumeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        func tryClaim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if resumed { return false }
            resumed = true
            return true
        }
    }

    private func startConnection(_ conn: NWConnection, queue: DispatchQueue) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeGate()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.tryClaim() { continuation.resume(returning: ()) }
                case .failed(let err):
                    if gate.tryClaim() { continuation.resume(throwing: err) }
                case .cancelled:
                    if gate.tryClaim() { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
    }

    private func receiveExact(on conn: NWConnection, length: Int) async throws -> Data {
        var accumulated = Data(capacity: length)
        while accumulated.count < length {
            let remaining = length - accumulated.count
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                conn.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(throwing: ToolError.commandFailed("Socket closed"))
                    } else {
                        continuation.resume(throwing: ToolError.commandFailed("Empty socket read"))
                    }
                }
            }
            accumulated.append(chunk)
        }
        return accumulated
    }
}

extension Data {
    func readUInt32BE(at offset: Int) -> UInt32 {
        let b0 = UInt32(self[offset]) << 24
        let b1 = UInt32(self[offset + 1]) << 16
        let b2 = UInt32(self[offset + 2]) << 8
        let b3 = UInt32(self[offset + 3])
        return b0 | b1 | b2 | b3
    }
}
