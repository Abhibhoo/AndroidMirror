import Foundation
import AppKit
import AVFoundation
import ServiceManagement
import UserNotifications
import UniformTypeIdentifiers
import os.log

@MainActor
final class PhoneViewModel: ObservableObject {
    @Published var devices: [AndroidDevice] = []
    @Published var selectedSerial: String? {
        didSet {
            refreshPasscodeEnrollmentState()
        }
    }
    @Published var isPasscodeEnrolled: Bool = false
    @Published var isDeviceLocked: Bool = false
    @Published var isUnlockingWithTouchID: Bool = false
    @Published var touchIDAlertMessage: String?
    @Published var showPasscodeEnrollSheet: Bool = false
    @Published var autoTouchIDForAppPrompts: Bool = UserDefaults.standard.object(forKey: "autoTouchIDForAppPrompts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoTouchIDForAppPrompts, forKey: "autoTouchIDForAppPrompts") }
    }
    private var lastObservedAuthPrompt: ADBService.DeviceAuthPromptState = .none

    // In-App Mac Touch ID Privacy Lock (Photos & Files, 1-minute inactivity auto-lock)
    @Published var isPhotosLocked: Bool = true
    @Published var isFilesLocked: Bool = true
    @Published var isAuthenticatingPrivacyLock: Bool = false
    @Published var privacyLockError: String?
    private var lastPhotosActivityAt: Date = .distantPast
    private var lastFilesActivityAt: Date = .distantPast
    private var privacyLockTimer: Timer?
    @Published var apps: [PhoneApp] = []
    @Published var appIcons: [String: NSImage] = [:]
    @Published var searchText: String = ""
    @Published var isLoadingDevices = false
    @Published var isLoadingApps = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    @Published var wirelessAddress: String = UserDefaults.standard.string(forKey: "lastWirelessAddress") ?? "192.168.1.68:38325"
    @Published var pairingAddress: String = ""
    @Published var pairingCode: String = ""
    @Published var qrPairingPayload: String = ""
    @Published var qrPairingStatus: String = ""
    @Published var isQRPairingActive: Bool = false
    @Published var showConnectSheet = false
    @Published var notificationAuthStatus: UNAuthorizationStatus = .notDetermined
    @Published var isVirtualCameraActive: Bool = false
    @Published var isRemoteControlRestricted: Bool? = nil
    private var qrPairingTask: Task<Void, Never>?
    private var tcpipEnabledSerials = Set<String>()

    // Files & Photos
    @Published var phoneFiles: [PhoneFile] = []
    @Published var fileThumbnails: [String: NSImage] = [:]
    @Published var isLoadingFiles = false
    @Published var fileSearchText: String = ""

    @Published var urlToOpen: String = ""
    @Published var textToSend: String = ""

    // Notifications
    @Published var notifications: [PhoneNotification] = []
    @Published var isLoadingNotifications = false
    @Published var showOngoingNotifications: Bool = UserDefaults.standard.bool(forKey: "showOngoingNotifications") {
        didSet { UserDefaults.standard.set(showOngoingNotifications, forKey: "showOngoingNotifications") }
    }
    @Published var macOSAlertsEnabled: Bool = UserDefaults.standard.bool(forKey: "macOSAlertsEnabled") {
        didSet {
            UserDefaults.standard.set(macOSAlertsEnabled, forKey: "macOSAlertsEnabled")
            if macOSAlertsEnabled {
                requestNotificationPermission()
            }
        }
    }
    private var seenNotificationIDs = Set<String>()

    // Phone Call
    @Published var callInfo = PhoneCallInfo(state: .idle, number: "")
    @Published var dialNumber: String = ""
    @Published var contacts: [PhoneContact] = []
    @Published var recentCalls: [RecentCall] = []
    @Published var phoneSearchText: String = ""
    @Published var isLoadingPhoneData = false
    @Published var isCallMuted = false
    @Published var isSpeakerOn = false
    @Published var isCallOnHold = false
    @Published var isPreviewCallActive = false
    private var callAudioProcess: Process?
    private lazy var callPopupController = TopRightCallPanelController(viewModel: self)
    private lazy var mirrorWindowController = MirrorWindowController(viewModel: self)
    private var appWindowControllers: [String: MirrorWindowController] = [:]
    private var mainMirrorSessionID: UUID?

    // Continuity Camera
    @Published var cameraFacing: CameraFacing = CameraFacing(rawValue: UserDefaults.standard.string(forKey: "cameraFacing") ?? "back") ?? .back {
        didSet { UserDefaults.standard.set(cameraFacing.rawValue, forKey: "cameraFacing") }
    }
    @Published var cameraResolution: String = UserDefaults.standard.string(forKey: "cameraResolution") ?? "1920x1080" {
        didSet { UserDefaults.standard.set(cameraResolution, forKey: "cameraResolution") }
    }
    @Published var cameraFPS: Int = {
        let val = UserDefaults.standard.integer(forKey: "cameraFPS")
        return val > 0 ? val : 30
    }() {
        didSet { UserDefaults.standard.set(cameraFPS, forKey: "cameraFPS") }
    }
    @Published var cameraTorch: Bool = UserDefaults.standard.bool(forKey: "cameraTorch") {
        didSet { UserDefaults.standard.set(cameraTorch, forKey: "cameraTorch") }
    }
    @Published var cameraMic: Bool = UserDefaults.standard.bool(forKey: "cameraMic") {
        didSet { UserDefaults.standard.set(cameraMic, forKey: "cameraMic") }
    }
    @Published var cameraMirrored: Bool = UserDefaults.standard.bool(forKey: "cameraMirrored") {
        didSet { UserDefaults.standard.set(cameraMirrored, forKey: "cameraMirrored") }
    }
    @Published var cameraAutoOrientation: Bool = UserDefaults.standard.object(forKey: "cameraAutoOrientation") as? Bool ?? true {
        didSet { UserDefaults.standard.set(cameraAutoOrientation, forKey: "cameraAutoOrientation") }
    }
    @Published var cameraRotationOffset: Int = UserDefaults.standard.integer(forKey: "cameraRotationOffset") {
        didSet { UserDefaults.standard.set(cameraRotationOffset, forKey: "cameraRotationOffset") }
    }
    @Published var isCameraRunning: Bool = false
    @Published var isHeadlessCameraRunning: Bool = false
    private var lastDeviceOrientation: Int = 0
    private var virtualCameraAutoStopTask: Task<Void, Never>?
    private lazy var continuityCameraController = ContinuityCameraWindowController(viewModel: self)

    // Universal Clipboard
    @Published var universalClipboardEnabled: Bool = UserDefaults.standard.bool(forKey: "universalClipboardEnabled") {
        didSet {
            UserDefaults.standard.set(universalClipboardEnabled, forKey: "universalClipboardEnabled")
            updateClipboardBridge()
        }
    }
    @Published var syncImagesEnabled: Bool = UserDefaults.standard.object(forKey: "syncImagesEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(syncImagesEnabled, forKey: "syncImagesEnabled")
        }
    }
    @Published var phoneClipboardPreview: String = ""
    private lazy var clipboardBridge = HeadlessClipboardBridge(adbService: service)
    private var lastMacChangeCount: Int = NSPasteboard.general.changeCount
    private var lastSyncedClipboardText: String = ""
    private var continuityTask: Task<Void, Never>?
    private var callSyncTask: Task<Void, Never>?

    // Background & Startup
    @Published var runInBackground: Bool = UserDefaults.standard.object(forKey: "runInBackground") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(runInBackground, forKey: "runInBackground")
        }
    }
    @Published var hasCompletedInitialSetup: Bool = UserDefaults.standard.bool(forKey: "hasCompletedInitialSetup") {
        didSet {
            UserDefaults.standard.set(hasCompletedInitialSetup, forKey: "hasCompletedInitialSetup")
        }
    }
    private var didAutoMirrorOnLaunch = false
    @Published var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @Published var launchAtLoginRequiresApproval: Bool = (SMAppService.mainApp.status == .requiresApproval)
    @Published var isInstallingADB = false
    @Published var adbInstallError: String?

    @Published var mirrorOptions: MirrorOptions {
        didSet {
            if let data = try? JSONEncoder().encode(mirrorOptions) {
                UserDefaults.standard.set(data, forKey: "mirrorOptions")
            }
        }
    }

    @Published var pinnedPackages: [String] {
        didSet {
            UserDefaults.standard.set(pinnedPackages, forKey: "pinnedPackages")
        }
    }

    @Published var activeSessions: [ActiveMirrorSession] = []

    let service = ADBService()

    let systemServices: [PhoneServiceShortcut] = [
        PhoneServiceShortcut(
            id: "notifications",
            title: "Notifications",
            subtitle: "Expand notification shade",
            symbol: "bell.badge.fill",
            tintName: "red",
            action: .expandNotifications
        ),
        PhoneServiceShortcut(
            id: "quick_settings",
            title: "Quick Settings",
            subtitle: "Expand control panel",
            symbol: "switch.2",
            tintName: "blue",
            action: .expandQuickSettings
        ),
        PhoneServiceShortcut(
            id: "wifi",
            title: "Wi-Fi",
            subtitle: "Network & internet",
            symbol: "wifi",
            tintName: "blue",
            action: .settingsAction("android.settings.WIFI_SETTINGS")
        ),
        PhoneServiceShortcut(
            id: "bluetooth",
            title: "Bluetooth",
            subtitle: "Connected devices",
            symbol: "dot.radiowaves.left.and.right",
            tintName: "indigo",
            action: .settingsAction("android.settings.BLUETOOTH_SETTINGS")
        ),
        PhoneServiceShortcut(
            id: "battery",
            title: "Battery",
            subtitle: "Power & usage",
            symbol: "battery.100.bolt",
            tintName: "green",
            action: .settingsAction("android.intent.action.POWER_USAGE_SUMMARY")
        ),
        PhoneServiceShortcut(
            id: "display",
            title: "Display",
            subtitle: "Brightness & screen",
            symbol: "sun.max.fill",
            tintName: "orange",
            action: .settingsAction("android.settings.DISPLAY_SETTINGS")
        ),
        PhoneServiceShortcut(
            id: "sound",
            title: "Sound & Vibration",
            subtitle: "Volumes & ringtone",
            symbol: "speaker.wave.3.fill",
            tintName: "pink",
            action: .settingsAction("android.settings.SOUND_SETTINGS")
        ),
        PhoneServiceShortcut(
            id: "apps",
            title: "Apps & Permissions",
            subtitle: "Manage installed apps",
            symbol: "square.grid.2x2.fill",
            tintName: "purple",
            action: .settingsAction("android.settings.APPLICATION_SETTINGS")
        ),
        PhoneServiceShortcut(
            id: "storage",
            title: "Storage",
            subtitle: "Space & files",
            symbol: "internaldrive.fill",
            tintName: "teal",
            action: .settingsAction("android.settings.INTERNAL_STORAGE_SETTINGS")
        ),
        PhoneServiceShortcut(
            id: "location",
            title: "Location",
            subtitle: "GPS & services",
            symbol: "location.fill",
            tintName: "green",
            action: .settingsAction("android.settings.LOCATION_SOURCE_SETTINGS")
        ),
        PhoneServiceShortcut(
            id: "security",
            title: "Security & Privacy",
            subtitle: "Lock & biometrics",
            symbol: "lock.shield.fill",
            tintName: "cyan",
            action: .settingsAction("android.settings.SECURITY_SETTINGS")
        ),
        PhoneServiceShortcut(
            id: "dev_options",
            title: "Developer Options",
            subtitle: "Debugging & ADB",
            symbol: "hammer.fill",
            tintName: "gray",
            action: .settingsAction("android.settings.APPLICATION_DEVELOPMENT_SETTINGS")
        )
    ]

    init() {
        if let data = UserDefaults.standard.data(forKey: "mirrorOptions"),
           let decoded = try? JSONDecoder().decode(MirrorOptions.self, from: data) {
            self.mirrorOptions = decoded
        } else {
            self.mirrorOptions = MirrorOptions()
        }

        self.pinnedPackages = UserDefaults.standard.stringArray(forKey: "pinnedPackages") ?? [
            "com.android.chrome",
            "com.google.android.apps.messaging",
            "com.google.android.dialer",
            "com.google.android.gm",
            "com.google.android.apps.photos",
            "com.google.android.apps.maps"
        ]

        loadCachedAppIcons()
        loadCachedFileThumbnails()

        Task {
            await refreshDevices(loadAppsIfReady: true)
            if hasCompletedInitialSetup && selectedDevice?.isReady == true && !didAutoMirrorOnLaunch {
                didAutoMirrorOnLaunch = true
                mirrorPhoneScreen()
                NSApp.windows.first(where: { $0.title == "Android Mirror" })?.orderOut(nil)
            }
            if macOSAlertsEnabled {
                requestNotificationPermission()
            }
            if universalClipboardEnabled && selectedDevice?.isReady == true {
                updateClipboardBridge()
            }
            startContinuityLoop()
            startCallSyncLoop()
            registerVirtualCameraDarwinObservers()
            startPrivacyInactivityTimer()
        }
    }

    private func registerVirtualCameraDarwinObservers() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        let callback: CFNotificationCallback = { _, obs, name, _, _ in
            guard let obs, let name else { return }
            let vm = Unmanaged<PhoneViewModel>.fromOpaque(obs).takeUnretainedValue()
            let notifName = name.rawValue as String
            Task { @MainActor in
                switch notifName {
                case "com.abhibhoo.AndroidMirror.cameraStreamStartedBack":
                    vm.virtualCameraAutoStopTask?.cancel()
                    vm.virtualCameraAutoStopTask = nil
                    if vm.selectedDevice?.isReady == true && (!vm.isCameraRunning || vm.cameraFacing != .back) {
                        vm.cameraFacing = .back
                        vm.startContinuityCamera(headless: vm.isCameraRunning ? nil : true)
                    }
                case "com.abhibhoo.AndroidMirror.cameraStreamStartedFront":
                    vm.virtualCameraAutoStopTask?.cancel()
                    vm.virtualCameraAutoStopTask = nil
                    if vm.selectedDevice?.isReady == true && (!vm.isCameraRunning || vm.cameraFacing != .front) {
                        vm.cameraFacing = .front
                        vm.cameraTorch = false
                        vm.startContinuityCamera(headless: vm.isCameraRunning ? nil : true)
                    }
                case "com.abhibhoo.AndroidMirror.cameraStreamStopped":
                    guard vm.isHeadlessCameraRunning else { return }
                    vm.virtualCameraAutoStopTask?.cancel()
                    vm.virtualCameraAutoStopTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        guard !Task.isCancelled, vm.isHeadlessCameraRunning else { return }
                        vm.stopContinuityCamera()
                    }
                default:
                    break
                }
            }
        }
        for notif in [
            "com.abhibhoo.AndroidMirror.cameraStreamStartedBack",
            "com.abhibhoo.AndroidMirror.cameraStreamStartedFront",
            "com.abhibhoo.AndroidMirror.cameraStreamStopped"
        ] {
            CFNotificationCenterAddObserver(
                center,
                observer,
                callback,
                notif as CFString,
                nil,
                .deliverImmediately
            )
        }
    }

    deinit {
        continuityTask?.cancel()
        callSyncTask?.cancel()
    }

    var selectedDevice: AndroidDevice? {
        devices.first(where: { $0.serial == selectedSerial }) ?? devices.first
    }

    var filteredApps: [PhoneApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.packageName.localizedCaseInsensitiveContains(query)
        }
    }

    var pinnedApps: [PhoneApp] {
        let map = Dictionary(uniqueKeysWithValues: apps.map { ($0.packageName, $0) })
        return pinnedPackages.compactMap { map[$0] }
    }

    func isPinned(_ app: PhoneApp) -> Bool {
        pinnedPackages.contains(app.packageName)
    }

    func togglePin(_ app: PhoneApp) {
        if let idx = pinnedPackages.firstIndex(of: app.packageName) {
            pinnedPackages.remove(at: idx)
        } else {
            pinnedPackages.append(app.packageName)
        }
    }

    func refreshDevices(loadAppsIfReady: Bool = false) async {
        isLoadingDevices = true
        defer { isLoadingDevices = false }
        do {
            var found = try await service.listDevices()
            if !found.contains(where: { $0.isReady }) && hasCompletedInitialSetup {
                await service.autoDiscoverAndConnect(fallbackAddress: wirelessAddress)
                found = try await service.listDevices()
            }
            self.devices = found
            if let current = selectedSerial, found.contains(where: { $0.serial == current && $0.isReady }) {
                // keep selection
            } else {
                self.selectedSerial = found.first(where: { $0.isReady })?.serial ?? found.first?.serial
            }
            if selectedDevice?.isReady == true && !hasCompletedInitialSetup {
                // Keep setup flag explicit until user finishes or connects via setup
            }
            refreshPasscodeEnrollmentState()
            if selectedDevice?.isReady == true {
                await refreshDeviceLockState()
                if universalClipboardEnabled && !clipboardBridge.isRunning {
                    updateClipboardBridge()
                }
                for usbDev in found where usbDev.isReady && !usbDev.isWireless && !tcpipEnabledSerials.contains(usbDev.serial) {
                    tcpipEnabledSerials.insert(usbDev.serial)
                    let serial = usbDev.serial
                    Task {
                        _ = try? await self.service.runADB(["tcpip", "5555"], serial: serial)
                    }
                }
            }
            if loadAppsIfReady, let dev = selectedDevice, dev.isReady {
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { await self.loadApps() }
                    group.addTask { await self.loadPhoneData() }
                    group.addTask { await self.loadPhoneFiles() }
                }
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    func loadApps() async {
        guard let serial = selectedDevice?.serial else { return }
        isLoadingApps = true
        defer { isLoadingApps = false }
        do {
            let list = try await service.listApps(serial: serial)
            self.apps = list
            self.statusMessage = "Loaded \(list.count) apps from \(selectedDevice?.displayName ?? serial)"
            Task {
                await self.refreshAppIcons(serial: serial)
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func loadCachedAppIcons() {
        let paths = service.loadCachedIcons()
        var loaded: [String: NSImage] = [:]
        for (pkg, path) in paths {
            if let img = NSImage(contentsOfFile: path) {
                loaded[pkg] = img
            }
        }
        if !loaded.isEmpty {
            self.appIcons = loaded
        }
    }

    func refreshAppIcons(serial: String) async {
        guard let paths = try? await service.fetchAppIcons(serial: serial) else { return }
        var loaded: [String: NSImage] = [:]
        for (pkg, path) in paths {
            if let img = NSImage(contentsOfFile: path) {
                loaded[pkg] = img
            }
        }
        if !loaded.isEmpty {
            self.appIcons = loaded
        }
    }

    func selectDevice(serial: String) async {
        guard serial != selectedSerial else { return }
        selectedSerial = serial
        apps = []
        phoneFiles = []
        notifications = []
        contacts = []
        recentCalls = []
        refreshPasscodeEnrollmentState()
        if selectedDevice?.isReady == true {
            await refreshDeviceLockState()
            if universalClipboardEnabled {
                updateClipboardBridge()
            }
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.loadApps() }
                group.addTask { await self.loadPhoneData() }
                group.addTask { await self.loadPhoneFiles() }
            }
        }
    }

    func connectWireless() async {
        errorMessage = nil
        do {
            let msg = try await service.connectWireless(address: wirelessAddress)
            UserDefaults.standard.set(wirelessAddress, forKey: "lastWirelessAddress")
            hasCompletedInitialSetup = true
            statusMessage = msg
            showConnectSheet = false
            await refreshDevices(loadAppsIfReady: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func pairAndConnect() async {
        errorMessage = nil
        do {
            let pairMsg = try await service.pairWireless(address: pairingAddress, code: pairingCode)
            statusMessage = pairMsg
            if !wirelessAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let connMsg = try await service.connectWireless(address: wirelessAddress)
                UserDefaults.standard.set(wirelessAddress, forKey: "lastWirelessAddress")
                hasCompletedInitialSetup = true
                statusMessage = "\(pairMsg) — \(connMsg)"
                showConnectSheet = false
                await refreshDevices(loadAppsIfReady: true)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func startQRPairing(completeSetupOnSuccess: Bool = true) {
        stopQRPairing()
        errorMessage = nil
        let charset = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789")
        let randomToken: (Int) -> String = { count in
            String((0..<count).compactMap { _ in charset.randomElement() })
        }
        let serviceName = "studio-\(randomToken(10))"
        let password = randomToken(10)
        qrPairingPayload = "WIFI:T:ADB;S:\(serviceName);P:\(password);;"
        qrPairingStatus = "Waiting for phone to scan QR code…"
        isQRPairingActive = true
        let qrLog = Logger(subsystem: "com.abhibhoo.AndroidMirror", category: "QRPairing")
        qrLog.info("Started QR pairing service=\(serviceName, privacy: .public)")

        qrPairingTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if let ipPort = await self.service.findMdnsEndpoint(
                    serviceType: "_adb-tls-pairing._tcp",
                    matchingInstance: nil,
                    timeoutSeconds: 12.0
                ) {
                    qrLog.info("Resolved pairing endpoint \(ipPort, privacy: .public)")
                    self.qrPairingStatus = "Pairing with \(ipPort)…"
                    do {
                        let pairMsg = try await self.service.pairWireless(address: ipPort, code: password)
                        qrLog.info("Pair succeeded: \(pairMsg, privacy: .public)")
                        let pairingHost = ipPort.split(separator: ":").first.map(String.init)
                        self.qrPairingStatus = "Paired! Connecting…"

                        var connectedAddress: String?
                        for attempt in 0..<4 {
                            if let connectEndpoint = await self.service.findMdnsEndpoint(
                                serviceType: "_adb-tls-connect._tcp",
                                matchingHost: pairingHost,
                                timeoutSeconds: 4.0
                            ) {
                                if let _ = try? await self.service.connectWireless(address: connectEndpoint) {
                                    connectedAddress = connectEndpoint
                                    break
                                }
                            }
                            if attempt < 3 {
                                try? await Task.sleep(for: .milliseconds(250))
                            }
                        }

                        if let addr = connectedAddress {
                            self.wirelessAddress = addr
                            self.selectedSerial = addr
                            UserDefaults.standard.set(addr, forKey: "lastWirelessAddress")
                        }

                        if completeSetupOnSuccess {
                            self.hasCompletedInitialSetup = true
                        }
                        self.statusMessage = pairMsg
                        self.qrPairingStatus = "Paired & Connected!"
                        self.isQRPairingActive = false
                        self.showConnectSheet = false
                        Task { await self.refreshDevices(loadAppsIfReady: true) }
                        return
                    } catch {
                        qrLog.error("QR pair failed: \(error.localizedDescription, privacy: .public)")
                        self.errorMessage = error.localizedDescription
                        self.qrPairingStatus = "Pairing failed: \(error.localizedDescription)"
                        self.isQRPairingActive = false
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    func stopQRPairing() {
        qrPairingTask?.cancel()
        qrPairingTask = nil
        isQRPairingActive = false
    }

    func disconnectSelected() async {
        guard let serial = selectedDevice?.serial else { return }
        do {
            let msg = try await service.disconnect(serial: serial)
            statusMessage = msg
            apps = []
            await refreshDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func unlinkSelectedDevice() async {
        let dev = selectedDevice
        mirrorWindowController.stopMirroring()
        stopContinuityCamera()
        clipboardBridge.stop()
        universalClipboardEnabled = false

        if let dev {
            if dev.isWireless {
                _ = try? await service.disconnect(serial: dev.serial)
            }
            if let pid = persistentDeviceId {
                try? TouchIDPasscodeVault.shared.deletePasscode(forDeviceId: pid)
            }
            try? TouchIDPasscodeVault.shared.deletePasscode(forDeviceId: dev.serial)
        }
        // Disconnect all wireless ADB sessions (including mDNS _adb-tls-connect._tcp)
        _ = try? await service.runADB(["disconnect"])

        UserDefaults.standard.removeObject(forKey: "lastWirelessAddress")
        wirelessAddress = ""
        pairingAddress = ""
        pairingCode = ""
        selectedSerial = nil
        devices = []
        apps = []
        phoneFiles = []
        notifications = []
        contacts = []
        recentCalls = []
        isPasscodeEnrolled = false
        isDeviceLocked = false
        hasCompletedInitialSetup = false
        statusMessage = dev != nil ? "Unlinked \(dev!.displayName)" : "Unlinked saved device"
    }

    func uninstallAndRemoveAllData() async {
        mirrorWindowController.stopMirroring()
        stopContinuityCamera()
        clipboardBridge.stop()
        SharedFrameWriter.shared.markInactive()

        for dev in devices where dev.isReady {
            _ = try? await service.runADB(["shell", "pkill -f scrcpy"], serial: dev.serial)
        }
        _ = try? await service.runADB(["disconnect"])
        _ = try? await service.runADB(["kill-server"])

        let killScrcpy = Process()
        killScrcpy.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killScrcpy.arguments = ["-x", "scrcpy"]
        try? killScrcpy.run()
        killScrcpy.waitUntilExit()

        TouchIDPasscodeVault.shared.deleteAllPasscodes()

        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()

        if let bundleId = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleId)
        }
        UserDefaults.standard.synchronize()

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var pathsToRemove: [URL] = [
            home.appendingPathComponent(".android/adbkey"),
            home.appendingPathComponent(".android/adbkey.pub"),
            home.appendingPathComponent("Library/Saved Application State/com.abhibhoo.AndroidMirror.savedState", isDirectory: true)
        ]
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            pathsToRemove.append(caches.appendingPathComponent("AndroidMirror", isDirectory: true))
            pathsToRemove.append(caches.appendingPathComponent("com.abhibhoo.AndroidMirror", isDirectory: true))
        }
        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            pathsToRemove.append(appSupport.appendingPathComponent("AndroidMirror", isDirectory: true))
            pathsToRemove.append(appSupport.appendingPathComponent("com.abhibhoo.AndroidMirror", isDirectory: true))
        }
        if let groupURL = fm.containerURL(forSecurityApplicationGroupIdentifier: SharedCameraTransportConfig.appGroupID) {
            pathsToRemove.append(groupURL)
        } else {
            pathsToRemove.append(
                home.appendingPathComponent("Library/Group Containers/\(SharedCameraTransportConfig.appGroupID)", isDirectory: true)
            )
        }
        for url in pathsToRemove {
            try? fm.removeItem(at: url)
        }

        let appURL = Bundle.main.bundleURL
        if appURL.path.hasPrefix("/Applications/") {
            NSWorkspace.shared.recycle([appURL]) { _, _ in
                Task { @MainActor in
                    NSApplication.shared.terminate(nil)
                }
            }
        } else {
            NSApplication.shared.terminate(nil)
        }
    }

    var hasADBInstalled: Bool { service.adbPath != nil }
    var hasScrcpyServerAvailable: Bool {
        if let bundled = Bundle.main.url(forResource: "scrcpy-server", withExtension: nil)?.path,
           FileManager.default.fileExists(atPath: bundled) {
            return true
        }
        return [
            "/opt/homebrew/Cellar/scrcpy/5.1/share/scrcpy/scrcpy-server",
            "/opt/homebrew/share/scrcpy/scrcpy-server",
            "/usr/local/share/scrcpy/scrcpy-server"
        ].contains { FileManager.default.fileExists(atPath: $0) } || service.scrcpyPath != nil
    }

    func installADBIfNeeded() async {
        guard !isInstallingADB else { return }
        service.reloadToolPaths()
        if hasADBInstalled {
            objectWillChange.send()
            return
        }
        isInstallingADB = true
        adbInstallError = nil
        do {
            _ = try await service.installADB()
            statusMessage = "Installed Android Platform Tools (adb)"
            refreshSetupDiagnostics()
        } catch {
            adbInstallError = error.localizedDescription
        }
        isInstallingADB = false
    }

    func refreshSetupDiagnostics() {
        service.reloadToolPaths()
        objectWillChange.send()
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        isVirtualCameraActive = session.devices.contains { $0.localizedName.contains("Android Mirror") }

        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                self?.notificationAuthStatus = status
            }
        }
        Task { await checkRemoteControlPermission() }
    }

    func requestNotificationsFromSetup() {
        NSApp.activate(ignoringOtherApps: true)
        macOSAlertsEnabled = true
        let center = UNUserNotificationCenter.current()
        let delegate = NotificationBannerDelegate(viewModel: self)
        self.notificationDelegate = delegate
        center.delegate = delegate

        center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshSetupDiagnostics()
            }
        }
    }

    func checkRemoteControlPermission() async {
        guard let dev = selectedDevice, dev.isReady else {
            isRemoteControlRestricted = nil
            return
        }
        if let res = try? await service.runADB(["shell", "input", "keyevent", "0"], serial: dev.serial) {
            isRemoteControlRestricted = res.output.contains("INJECT_EVENTS") || res.output.contains("SecurityException")
        }
    }

    func completeInitialSetupAndFetchDevice(startMirroring: Bool = false) {
        hasCompletedInitialSetup = true
        Task {
            await refreshDevices(loadAppsIfReady: true)
            if startMirroring && selectedDevice?.isReady == true {
                mirrorPhoneScreen()
            }
        }
    }

    func completeInitialSetupAndOpenDevices() {
        hasCompletedInitialSetup = true
        showConnectSheet = true
        Task {
            await refreshDevices(loadAppsIfReady: true)
        }
    }

    func mirrorPhoneScreen(forceScreenOff: Bool? = nil) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil
        mirrorWindowController.startMirroring(
            serial: dev.serial,
            turnScreenOff: forceScreenOff ?? mirrorOptions.turnScreenOff,
            stayAwake: mirrorOptions.stayAwake,
            alwaysOnTop: mirrorOptions.alwaysOnTop
        )
        Task { await refreshDeviceLockState() }
        statusMessage = "Mirroring \(dev.displayName) in unified window"
    }

    // MARK: - Touch ID Device Unlock

    var persistentDeviceId: String? {
        guard let dev = selectedDevice else { return nil }
        return dev.hardwareSerial.isEmpty ? dev.serial : dev.hardwareSerial
    }

    func refreshPasscodeEnrollmentState() {
        guard let deviceId = persistentDeviceId else {
            isPasscodeEnrolled = false
            return
        }
        isPasscodeEnrolled = TouchIDPasscodeVault.shared.hasEnrolledPasscode(forDeviceId: deviceId)
    }

    func refreshDeviceLockState() async {
        guard let dev = selectedDevice, dev.isReady else {
            isDeviceLocked = false
            return
        }
        isDeviceLocked = await service.isDeviceLocked(serial: dev.serial)
    }

    func enrollPasscode(_ passcode: String) async throws {
        guard let deviceId = persistentDeviceId else {
            throw TouchIDPasscodeVault.VaultError.biometryUnavailable("No Android device selected.")
        }
        try await TouchIDPasscodeVault.shared.enrollPasscode(passcode, forDeviceId: deviceId)
        refreshPasscodeEnrollmentState()
        touchIDAlertMessage = nil
    }

    func removeEnrolledPasscode() {
        guard let deviceId = persistentDeviceId else { return }
        do {
            try TouchIDPasscodeVault.shared.deletePasscode(forDeviceId: deviceId)
            refreshPasscodeEnrollmentState()
        } catch {
            touchIDAlertMessage = error.localizedDescription
        }
    }

    func unlockSelectedDeviceWithTouchID() {
        guard !isUnlockingWithTouchID,
              let dev = selectedDevice, dev.isReady,
              let deviceId = persistentDeviceId else { return }

        isUnlockingWithTouchID = true
        touchIDAlertMessage = nil

        Task {
            defer { isUnlockingWithTouchID = false }
            // Wake display and swipe up to the passcode screen concurrently while Touch ID is prompted
            let prepTask = Task {
                await service.prepareLockScreenForPasscode(serial: dev.serial)
            }
            do {
                var passcode = try await TouchIDPasscodeVault.shared.retrievePasscode(forDeviceId: deviceId)
                defer { passcode = "" }
                await prepTask.value
                try await service.submitPasscodeOnly(serial: dev.serial, passcode: passcode)
                await pollUntilUnlocked()
            } catch let vaultError as TouchIDPasscodeVault.VaultError {
                switch vaultError {
                case .canceled:
                    // User canceled Touch ID; do not loop or re-prompt automatically
                    break
                case .biometryChangedOrInvalidated:
                    try? TouchIDPasscodeVault.shared.deletePasscode(forDeviceId: deviceId)
                    refreshPasscodeEnrollmentState()
                    touchIDAlertMessage = vaultError.localizedDescription
                case .notEnrolled:
                    refreshPasscodeEnrollmentState()
                    touchIDAlertMessage = vaultError.localizedDescription
                default:
                    touchIDAlertMessage = vaultError.localizedDescription
                }
            } catch {
                touchIDAlertMessage = error.localizedDescription
            }
        }
    }

    func lockSelectedDevice() {
        guard let dev = selectedDevice, dev.isReady else { return }
        Task {
            // KEYCODE_SLEEP (223) turns off screen & locks device without toggling screen back on if already asleep
            _ = try? await service.runADB(["shell", "input keyevent 223"], serial: dev.serial)
            try? await Task.sleep(for: .milliseconds(350))
            await refreshDeviceLockState()
        }
    }

    func unlockSelectedDeviceManually(_ passcode: String) {
        guard let dev = selectedDevice, dev.isReady, !passcode.isEmpty else { return }
        Task {
            var secret = passcode
            defer { secret = "" }
            do {
                try await service.unlockDevice(serial: dev.serial, passcode: secret)
                await pollUntilUnlocked()
            } catch {
                touchIDAlertMessage = error.localizedDescription
            }
        }
    }

    func checkAndHandleInAppAuthPrompt() async {
        guard autoTouchIDForAppPrompts,
              isPasscodeEnrolled,
              !isDeviceLocked,
              !isUnlockingWithTouchID,
              let dev = selectedDevice, dev.isReady,
              let deviceId = persistentDeviceId else {
            return
        }

        let promptState = await service.detectAuthPromptState(serial: dev.serial)
        if promptState == .none {
            lastObservedAuthPrompt = .none
            return
        }

        // Only prompt once per dialog appearance (if canceled, don't loop until dialog closes)
        guard lastObservedAuthPrompt == .none else { return }
        lastObservedAuthPrompt = promptState

        isUnlockingWithTouchID = true
        defer { isUnlockingWithTouchID = false }

        do {
            var passcode = try await TouchIDPasscodeVault.shared.retrievePasscode(forDeviceId: deviceId)
            defer { passcode = "" }
            try await service.unlockInAppAuthPrompt(serial: dev.serial, passcode: passcode, promptState: promptState)
        } catch let vaultError as TouchIDPasscodeVault.VaultError {
            switch vaultError {
            case .canceled:
                break
            case .biometryChangedOrInvalidated:
                try? TouchIDPasscodeVault.shared.deletePasscode(forDeviceId: deviceId)
                refreshPasscodeEnrollmentState()
                touchIDAlertMessage = vaultError.localizedDescription
            default:
                touchIDAlertMessage = vaultError.localizedDescription
            }
        } catch {
            touchIDAlertMessage = error.localizedDescription
        }
    }

    private func pollUntilUnlocked() async {
        for delayMs in [350, 450, 600] {
            try? await Task.sleep(for: .milliseconds(delayMs))
            await refreshDeviceLockState()
            if !isDeviceLocked { return }
        }
    }

    // MARK: - Photos & Files Mac Touch ID Lock (1-Minute Inactivity Auto-Lock)

    private func startPrivacyInactivityTimer() {
        privacyLockTimer?.invalidate()
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkPrivacyInactivity()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        privacyLockTimer = timer
    }

    private func checkPrivacyInactivity() {
        let now = Date()
        if !isPhotosLocked && now.timeIntervalSince(lastPhotosActivityAt) >= 60 {
            isPhotosLocked = true
        }
        if !isFilesLocked && now.timeIntervalSince(lastFilesActivityAt) >= 60 {
            isFilesLocked = true
        }
    }

    func touchPhotosActivity() {
        if !isPhotosLocked {
            lastPhotosActivityAt = Date()
        }
    }

    func touchFilesActivity() {
        if !isFilesLocked {
            lastFilesActivityAt = Date()
        }
    }

    func unlockPhotosWithTouchID() {
        guard !isAuthenticatingPrivacyLock else { return }
        isAuthenticatingPrivacyLock = true
        privacyLockError = nil
        Task {
            defer { isAuthenticatingPrivacyLock = false }
            do {
                try await TouchIDPasscodeVault.shared.authenticateMacUser(
                    reason: "Unlock Photos with Touch ID"
                )
                lastPhotosActivityAt = Date()
                isPhotosLocked = false
            } catch let err as TouchIDPasscodeVault.VaultError where err == .canceled {
                // User canceled Touch ID
            } catch {
                privacyLockError = error.localizedDescription
            }
        }
    }

    func unlockFilesWithTouchID() {
        guard !isAuthenticatingPrivacyLock else { return }
        isAuthenticatingPrivacyLock = true
        privacyLockError = nil
        Task {
            defer { isAuthenticatingPrivacyLock = false }
            do {
                try await TouchIDPasscodeVault.shared.authenticateMacUser(
                    reason: "Unlock Files with Touch ID"
                )
                lastFilesActivityAt = Date()
                isFilesLocked = false
            } catch let err as TouchIDPasscodeVault.VaultError where err == .canceled {
                // User canceled Touch ID
            } catch {
                privacyLockError = error.localizedDescription
            }
        }
    }

    func stopMainMirror() {
        mirrorWindowController.stopMirroring()
        mainMirrorSessionID = nil
        statusMessage = "Stopped screen mirroring"
    }

    func openApp(_ app: PhoneApp, forceOwnWindow: Bool? = nil) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        let useWindow = forceOwnWindow ?? mirrorOptions.openAppsInOwnWindow
        Task {
            do {
                try await service.openAppOnDevice(serial: dev.serial, packageName: app.packageName)
                if useWindow {
                    mirrorPhoneScreen()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    @discardableResult
    private func launchMirrorSession(title: String, appPackage: String?, useVirtualDisplay: Bool) -> pid_t? {
        guard let serial = selectedDevice?.serial else { return nil }
        let sessionID = UUID()
        do {
            let process = try service.launchMirror(
                serial: serial,
                title: title,
                appPackage: appPackage,
                useVirtualDisplay: useVirtualDisplay,
                options: mirrorOptions
            ) { [weak self] in
                Task { @MainActor in
                    self?.activeSessions.removeAll { $0.id == sessionID }
                    if self?.mainMirrorSessionID == sessionID {
                        self?.mainMirrorSessionID = nil
                    }
                }
            }
            if appPackage == nil {
                mainMirrorSessionID = sessionID
            }
            let session = ActiveMirrorSession(
                id: sessionID,
                title: title,
                packageName: appPackage,
                process: process,
                startedAt: Date()
            )
            activeSessions.append(session)
            statusMessage = appPackage == nil
                ? "Mirroring \(title)..."
                : "Opened \(title) in Mac window"
            return process.processIdentifier
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func closeSession(_ session: ActiveMirrorSession) {
        if session.process.isRunning {
            session.process.terminate()
        }
        activeSessions.removeAll { $0.id == session.id }
    }

    func triggerService(_ shortcut: PhoneServiceShortcut) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil

        Task {
            do {
                try await service.triggerService(serial: dev.serial, action: shortcut.action)
                statusMessage = "Opened \(shortcut.title) on \(dev.displayName)"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func sendKeyEvent(_ code: Int, label: String) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil

        Task {
            do {
                try await service.triggerService(serial: dev.serial, action: .keyEvent(code))
                statusMessage = label
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func openURLOnPhone() {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil
        let target = urlToOpen

        Task {
            do {
                try await service.openURL(serial: dev.serial, urlString: target)
                statusMessage = "Opened URL on phone"
                urlToOpen = ""
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func sendTextToPhone() {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil
        let text = textToSend

        Task {
            do {
                try await service.sendText(serial: dev.serial, text: text)
                statusMessage = "Sent text to phone"
                textToSend = ""
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func takeScreenshot() {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil

        Task {
            do {
                let url = try await service.takeScreenshotToDesktop(serial: dev.serial)
                if let image = NSImage(contentsOf: url) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                    lastMacChangeCount = NSPasteboard.general.changeCount
                }
                statusMessage = "Saved & copied screenshot: \(url.lastPathComponent)"
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func sendFileToPhone() {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Send to Phone"

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }

        Task { @MainActor in
                do {
                    self.statusMessage = "Sending \(url.lastPathComponent)..."
                    let msg = try await self.service.pushFile(serial: dev.serial, localURL: url)
                    self.statusMessage = msg
                } catch {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Files & Photos Drag-and-Drop

    private func loadCachedFileThumbnails() {
        let cacheDir = service.sharedCacheDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else {
            return
        }
        var loaded: [String: NSImage] = [:]
        for url in files {
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(ext),
               let img = NSImage(contentsOf: url) {
                loaded[url.lastPathComponent] = img
            }
        }
        if !loaded.isEmpty {
            // Will match by filename once phoneFiles arrives
            self.cachedThumbnailsByName = loaded
        }
    }

    private var cachedThumbnailsByName: [String: NSImage] = [:]

    func loadPhoneFiles() async {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        isLoadingFiles = true
        defer { isLoadingFiles = false }
        do {
            let list = try await service.listPhoneFiles(serial: dev.serial)
            self.phoneFiles = list

            // Populate any already-cached thumbnails immediately
            let cachedPaths = service.loadCachedThumbnails(for: list)
            if !cachedPaths.isEmpty {
                var loaded: [String: NSImage] = [:]
                for (remote, localPath) in cachedPaths {
                    if let img = NSImage(contentsOfFile: localPath) {
                        loaded[remote] = img
                    }
                }
                self.fileThumbnails.merge(loaded) { _, new in new }
            }

            Task {
                await self.loadImageThumbnails(serial: dev.serial, files: list)
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func loadImageThumbnails(serial: String, files: [PhoneFile]) async {
        if let thumbMap = try? await service.fetchAllMediaThumbnails(serial: serial, files: files) {
            var loaded: [String: NSImage] = [:]
            for (remote, localPath) in thumbMap {
                if let img = NSImage(contentsOfFile: localPath) {
                    loaded[remote] = img
                }
            }
            if !loaded.isEmpty {
                self.fileThumbnails.merge(loaded) { _, new in new }
            }
        }
    }

    func prefetchMedia(_ files: [PhoneFile]) {
        guard let dev = selectedDevice, dev.isReady else { return }
        Task {
            for file in files where file.isImage && file.sizeBytes < 15_000_000 {
                _ = try? await service.pullFileToCache(serial: dev.serial, file: file)
            }
        }
    }

    func saveSelectedFilesToMac(_ files: [PhoneFile]) {
        guard let dev = selectedDevice, dev.isReady, !files.isEmpty else { return }
        errorMessage = nil
        Task {
            var saved: [URL] = []
            for file in files {
                if let dest = try? await service.saveFileToMacDownloads(serial: dev.serial, file: file) {
                    saved.append(dest)
                }
            }
            if !saved.isEmpty {
                statusMessage = "Saved \(saved.count) item(s) to Downloads"
                NSWorkspace.shared.activateFileViewerSelecting(saved)
            }
        }
    }

    func loadLocalMediaURL(for file: PhoneFile) async throws -> URL {
        guard let dev = selectedDevice, dev.isReady else {
            throw ToolError.commandFailed("No ready Android device connected.")
        }
        return try await service.pullFileToCache(serial: dev.serial, file: file)
    }

    func saveFileToMac(_ file: PhoneFile) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil
        Task {
            do {
                statusMessage = "Downloading \(file.name)..."
                let dest = try await service.saveFileToMacDownloads(serial: dev.serial, file: file)
                statusMessage = "Saved \(file.name) to Downloads"
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func handleDroppedLocalFiles(_ urls: [URL]) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "Connect your phone before dropping files."
            return
        }
        guard !urls.isEmpty else { return }
        errorMessage = nil
        Task {
            for url in urls {
                do {
                    statusMessage = "Sending \(url.lastPathComponent) to \(dev.displayName)..."
                    let msg = try await service.pushFile(serial: dev.serial, localURL: url)
                    statusMessage = msg
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            await loadPhoneFiles()
        }
    }

    func handleMirrorDrop(urls: [URL] = [], droppedText: String? = nil) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil

        Task {
            do {
                if !urls.isEmpty {
                    var results: [String] = []
                    for url in urls {
                        let msg = try await service.dropFileIntoForegroundApp(serial: dev.serial, localURL: url)
                        results.append(msg)
                    }
                    statusMessage = results.joined(separator: " • ")
                } else if let text = droppedText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    try await service.sendText(serial: dev.serial, text: text)
                    statusMessage = "Inserted dropped text into active app"
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func makeDragItemProvider(for file: PhoneFile) -> NSItemProvider {
        let serial = selectedDevice?.serial
        let service = self.service
        let cacheURL = service.sharedCacheDirectory.appendingPathComponent(file.name)

        // Ensure the file is pulled to local cache so Finder/Desktop receives a real file URL
        if !FileManager.default.fileExists(atPath: cacheURL.path), let serial {
            _ = service.pullFileBlocking(serial: serial, remotePath: file.remotePath, destinationURL: cacheURL)
        }

        if FileManager.default.fileExists(atPath: cacheURL.path),
           let provider = NSItemProvider(contentsOf: cacheURL) {
            provider.suggestedName = file.name
            return provider
        }

        let provider = NSItemProvider()
        provider.suggestedName = file.name
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.fileURL.identifier,
            visibility: .all
        ) { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                if !FileManager.default.fileExists(atPath: cacheURL.path), let serial {
                    _ = service.pullFileBlocking(serial: serial, remotePath: file.remotePath, destinationURL: cacheURL)
                }
                if FileManager.default.fileExists(atPath: cacheURL.path) {
                    completion(cacheURL.dataRepresentation, nil)
                } else {
                    completion(nil, ToolError.commandFailed("Failed to pull \(file.name)"))
                }
            }
            return nil
        }
        return provider
    }

    // MARK: - Continuity Loops

    private func startCallSyncLoop() {
        callSyncTask?.cancel()
        callSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let dev = self.selectedDevice, dev.isReady else { continue }

                async let callResult = try? self.service.getCallState(serial: dev.serial)
                async let recentsResult = try? self.service.fetchRecentCalls(serial: dev.serial)

                if let call = await callResult, call != self.callInfo {
                    self.callInfo = call
                    if call.state == .idle && !self.isPreviewCallActive {
                        self.isCallMuted = false
                        self.isSpeakerOn = false
                        self.isCallOnHold = false
                        self.stopCallAudioBridge()
                        self.callPopupController.hide()
                    } else if call.state != .idle {
                        self.callPopupController.show()
                        if call.state == .offhook {
                            self.startCallAudioBridge(serial: dev.serial)
                        }
                    }
                }

                if let recents = await recentsResult, recents != self.recentCalls {
                    self.recentCalls = recents
                }
            }
        }
    }

    private func startContinuityLoop() {
        continuityTask?.cancel()
        continuityTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { continue }
                tick += 1

                if self.selectedDevice?.isReady != true {
                    if self.hasCompletedInitialSetup && tick % 2 == 0 {
                        await self.refreshDevices(loadAppsIfReady: self.apps.isEmpty)
                    }
                    continue
                }
                guard let dev = self.selectedDevice else { continue }

                if self.isCameraRunning && self.cameraAutoOrientation {
                    if let orientation = await self.service.getDisplayOrientation(serial: dev.serial),
                       orientation != self.lastDeviceOrientation {
                        self.lastDeviceOrientation = orientation
                        self.startContinuityCamera()
                    }
                }

                if self.universalClipboardEnabled {
                    let pb = NSPasteboard.general
                    if pb.changeCount != self.lastMacChangeCount {
                        self.lastMacChangeCount = pb.changeCount
                        if let text = pb.string(forType: .string), !text.isEmpty {
                            self.phoneClipboardPreview = text
                        } else if self.syncImagesEnabled,
                                  let img = NSImage(pasteboard: pb),
                                  let tiff = img.tiffRepresentation,
                                  let rep = NSBitmapImageRep(data: tiff),
                                  let png = rep.representation(using: .png, properties: [:]) {
                            let serial = dev.serial
                            Task {
                                if let remote = try? await self.service.pushClipboardImage(serial: serial, pngData: png) {
                                    await MainActor.run {
                                        self.phoneClipboardPreview = "Image synced to \(remote)"
                                    }
                                }
                            }
                        }
                    }
                }

                if self.macOSAlertsEnabled && tick % 4 == 0 {
                    await self.refreshNotifications(postNewBanners: true)
                }

                if tick % 15 == 0 {
                    await self.refreshDevices(loadAppsIfReady: false)
                }
            }
        }
    }

    // MARK: - Notifications

    var visibleNotifications: [PhoneNotification] {
        showOngoingNotifications ? notifications : notifications.filter { !$0.isOngoing }
    }

    func refreshNotifications(postNewBanners: Bool = false) async {
        guard let dev = selectedDevice, dev.isReady else {
            if !postNewBanners {
                errorMessage = "No ready Android device connected."
            }
            return
        }
        if !postNewBanners {
            isLoadingNotifications = true
            errorMessage = nil
        }
        defer { isLoadingNotifications = false }
        do {
            let list = try await service.fetchNotifications(serial: dev.serial)
            if postNewBanners && !seenNotificationIDs.isEmpty {
                for item in list where !item.isOngoing && !seenNotificationIDs.contains(item.id) {
                    let appName = resolvedAppName(for: item.packageName)
                    let displayTitle = item.title.isEmpty ? appName : item.title
                    let subtitle = (displayTitle != appName) ? appName : ""
                    let bodyText = !item.text.isEmpty ? item.text : (!item.subText.isEmpty ? item.subText : "New notification")
                    postMacNotification(
                        title: displayTitle,
                        subtitle: subtitle,
                        body: bodyText,
                        packageName: item.packageName,
                        notificationKey: item.id
                    )
                }
            }
            seenNotificationIDs = Set(list.map(\.id))
            self.notifications = list
        } catch {
            if !postNewBanners {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func openNotification(_ item: PhoneNotification) {
        if let app = apps.first(where: { $0.packageName == item.packageName }) {
            openApp(app)
        } else {
            let tempApp = PhoneApp(name: item.title, packageName: item.packageName, isSystem: false)
            openApp(tempApp)
        }
    }

    private var notificationDelegate: NotificationBannerDelegate?

    private func requestNotificationPermission() {
        let center = UNUserNotificationCenter.current()
        let delegate = NotificationBannerDelegate(viewModel: self)
        self.notificationDelegate = delegate
        center.delegate = delegate

        let replyAction = UNTextInputNotificationAction(
            identifier: "QUICK_REPLY",
            title: "Reply",
            options: [.foreground],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Type a reply…"
        )
        let openAction = UNNotificationAction(
            identifier: "OPEN_APP",
            title: "Open App",
            options: [.foreground]
        )
        let dismissAction = UNNotificationAction(
            identifier: "DISMISS_PHONE",
            title: "Dismiss",
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: "ANDROID_NOTIFICATION",
            actions: [replyAction, openAction, dismissAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func dismissNotification(key: String) {
        guard let serial = selectedDevice?.serial else { return }
        notifications.removeAll { $0.id == key }
        Task {
            try? await service.dismissNotification(serial: serial, key: key)
        }
    }

    func handleNotificationOpen(packageName: String, title: String) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let app = apps.first(where: { $0.packageName == packageName }) {
            openApp(app)
        } else {
            openApp(PhoneApp(name: title, packageName: packageName, isSystem: false))
        }
    }

    func handleNotificationReply(packageName: String, title: String, replyText: String) {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let serial = selectedDevice?.serial else { return }
        handleNotificationOpen(packageName: packageName, title: title)
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            try? await service.sendText(serial: serial, text: trimmed)
            try? await service.triggerService(serial: serial, action: .keyEvent(66))
        }
    }

    private func resolvedAppName(for packageName: String) -> String {
        if let app = apps.first(where: { $0.packageName == packageName }), !app.name.isEmpty {
            return app.name
        }
        let tail = packageName.split(separator: ".").last.map(String.init) ?? packageName
        return tail.capitalized
    }

    private func postMacNotification(title: String, subtitle: String = "", body: String, packageName: String = "", notificationKey: String = "") {
        let content = UNMutableNotificationContent()
        content.title = title
        if !subtitle.isEmpty {
            content.subtitle = subtitle
        }
        content.body = body
        content.sound = .default
        content.categoryIdentifier = "ANDROID_NOTIFICATION"
        content.userInfo = [
            "packageName": packageName,
            "notificationKey": notificationKey,
            "title": title
        ]
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    // MARK: - Phone Calls, Contacts & Recent Calls

    var filteredContacts: [PhoneContact] {
        let q = phoneSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return contacts }
        return contacts.filter {
            $0.name.localizedCaseInsensitiveContains(q) ||
            $0.number.localizedCaseInsensitiveContains(q)
        }
    }

    var filteredRecentCalls: [RecentCall] {
        let q = phoneSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return recentCalls }
        return recentCalls.filter {
            $0.displayName.localizedCaseInsensitiveContains(q) ||
            $0.number.localizedCaseInsensitiveContains(q)
        }
    }

    func resolveCallerName(for number: String) -> String {
        let digits = String(number.filter(\.isNumber).suffix(9))
        if !digits.isEmpty, let match = contacts.first(where: { String($0.number.filter(\.isNumber).suffix(9)) == digits }) {
            return "\(match.name) (\(number))"
        }
        return number.isEmpty ? "Unknown Caller" : number
    }

    func loadPhoneData() async {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        isLoadingPhoneData = true
        defer { isLoadingPhoneData = false }
        async let fetchedContacts = try? service.fetchContacts(serial: dev.serial)
        async let fetchedCalls = try? service.fetchRecentCalls(serial: dev.serial)
        if let c = await fetchedContacts {
            self.contacts = c
        }
        if let r = await fetchedCalls {
            self.recentCalls = r
        }
    }

    func updateContact(_ contact: PhoneContact, newName: String, newNumber: String) async throws {
        guard let dev = selectedDevice, dev.isReady else {
            throw ToolError.commandFailed("No ready Android device connected.")
        }
        try await service.updateContact(
            serial: dev.serial,
            rawContactId: contact.rawContactId,
            newName: newName.trimmingCharacters(in: .whitespacesAndNewlines),
            newNumber: newNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        statusMessage = "Updated \(newName)"
        await loadPhoneData()
    }

    func placeCall(to customNumber: String? = nil) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil
        let target = customNumber ?? dialNumber

        Task {
            do {
                try await service.placeCall(serial: dev.serial, number: target)
                statusMessage = "Calling \(resolveCallerName(for: target))..."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func answerCall() {
        isPreviewCallActive = false
        sendKeyEvent(5, label: "Answered Call")
        if let serial = selectedDevice?.serial {
            startCallAudioBridge(serial: serial)
        }
    }

    func endCall() {
        isPreviewCallActive = false
        isCallMuted = false
        isSpeakerOn = false
        isCallOnHold = false
        stopCallAudioBridge()
        sendKeyEvent(6, label: "Ended Call")
        callPopupController.hide()
    }

    private func startCallAudioBridge(serial: String) {
        if callAudioProcess?.isRunning == true { return }
        if let proc = try? service.launchCallAudioBridge(serial: serial, onTermination: { [weak self] in

        Task { @MainActor in
                self?.callAudioProcess = nil
            }
        }) {
            callAudioProcess = proc
        }
    }

    private func stopCallAudioBridge() {
        if let proc = callAudioProcess, proc.isRunning {
            proc.terminate()
        }
        callAudioProcess = nil
    }

    func toggleMuteCall() {
        isCallMuted.toggle()
        sendKeyEvent(91, label: isCallMuted ? "Microphone Muted" : "Microphone Unmuted")
    }

    func toggleSpeaker() {
        isSpeakerOn.toggle()
        guard let dev = selectedDevice, dev.isReady else { return }

        Task {
            // Boost media/voice call volume or open call screen so user can toggle speaker if OEM blocks shell audio routing
            _ = try? await service.runADB(["shell", "media", "volume", "--stream", "0", "--set", isSpeakerOn ? "15" : "8"], serial: dev.serial)
            statusMessage = isSpeakerOn ? "Speaker enabled" : "Earpiece mode"
        }
    }

    func toggleHold() {
        isCallOnHold.toggle()
        sendKeyEvent(85, label: isCallOnHold ? "Call on Hold" : "Call Resumed")
    }

    func showTestCallPopup() {
        isPreviewCallActive = true
        callPopupController.show()
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
        launchAtLoginRequiresApproval = (status == .requiresApproval)
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .requiresApproval {
                    try SMAppService.mainApp.register()
                }
                refreshLaunchAtLoginStatus()
                if launchAtLoginRequiresApproval {
                    statusMessage = "Allow Android Mirror in System Settings → Login Items to finish enabling Launch at Login."
                    SMAppService.openSystemSettingsLoginItems()
                } else if launchAtLogin {
                    statusMessage = "Enabled Launch at Login"
                }
            } else {
                try SMAppService.mainApp.unregister()
                refreshLaunchAtLoginStatus()
                statusMessage = "Disabled Launch at Login"
            }
        } catch {
            refreshLaunchAtLoginStatus()
            errorMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
    }

    // MARK: - Continuity Camera

    private func computeCaptureOrientation(deviceOrientation: Int) -> String {
        let baseAngle: Int
        if cameraAutoOrientation {
            switch (cameraFacing, deviceOrientation) {
            case (.back, 0): baseAngle = 90
            case (.back, 1): baseAngle = 0
            case (.back, 2): baseAngle = 270
            case (.back, 3): baseAngle = 180
            case (.front, 0): baseAngle = 270
            case (.front, 1): baseAngle = 0
            case (.front, 2): baseAngle = 90
            case (.front, 3): baseAngle = 180
            default: baseAngle = 90
            }
        } else {
            baseAngle = 0
        }
        let finalAngle = (baseAngle + cameraRotationOffset) % 360
        return "\(finalAngle)"
    }

    func startContinuityCamera(headless: Bool? = nil) {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil
        let runHeadless = headless ?? isHeadlessCameraRunning
        let wasRunning = isCameraRunning
        isCameraRunning = true
        isHeadlessCameraRunning = runHeadless

        Task {
            if !wasRunning && cameraAutoOrientation, let orientation = await service.getDisplayOrientation(serial: dev.serial) {
                lastDeviceOrientation = orientation
            }
            let captureOrientation = computeCaptureOrientation(deviceOrientation: lastDeviceOrientation)
            let config = ScrcpyCameraConfig(
                facing: cameraFacing,
                resolution: cameraResolution,
                fps: cameraFPS,
                torch: cameraTorch,
                captureOrientation: captureOrientation
            )
            continuityCameraController.startOrRestartCamera(
                serial: dev.serial,
                config: config,
                mirrored: cameraMirrored,
                alwaysOnTop: mirrorOptions.alwaysOnTop,
                headless: runHeadless
            )
        }
    }

    func stopContinuityCamera() {
        continuityCameraController.stopCamera()
        isCameraRunning = false
        isHeadlessCameraRunning = false
    }

    func switchCameraFacing() {
        cameraFacing = (cameraFacing == .back) ? .front : .back
        if cameraFacing == .front {
            cameraTorch = false
        }
        if isCameraRunning {
            startContinuityCamera()
        }
    }

    func toggleCameraTorch() {
        if cameraFacing == .front {
            cameraFacing = .back
            cameraTorch = true
        } else {
            cameraTorch.toggle()
        }
        if isCameraRunning || isHeadlessCameraRunning {
            startContinuityCamera(headless: isHeadlessCameraRunning)
        }
    }

    func toggleCameraMic() {
        cameraMic.toggle()
        if isCameraRunning {
            startContinuityCamera()
        }
    }

    func toggleCameraMirror() {
        cameraMirrored.toggle()
        if isCameraRunning {
            continuityCameraController.setMirrored(cameraMirrored)
        }
    }

    func rotateCamera90() {
        cameraRotationOffset = (cameraRotationOffset + 90) % 360
        if isCameraRunning {
            startContinuityCamera()
        }
    }

    // MARK: - Universal Clipboard

    private func updateClipboardBridge() {
        if universalClipboardEnabled {
            guard let dev = selectedDevice, dev.isReady else {
                errorMessage = "Connect your phone first to enable Universal Clipboard."
                universalClipboardEnabled = false
                return
            }
            if clipboardBridge.isRunning { return }
            clipboardBridge.onPhoneClipboard = { [weak self] text in
                self?.phoneClipboardPreview = text
            }
            clipboardBridge.start(serial: dev.serial)
            statusMessage = "Universal Clipboard active (headless background sync)"
        } else {
            clipboardBridge.stop()
            statusMessage = "Universal Clipboard paused"
        }
    }

    func pushClipboardToPhone() {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            errorMessage = "Mac clipboard has no text to send."
            return
        }
        errorMessage = nil

        Task {
            do {
                try await service.setPhoneClipboard(serial: dev.serial, text: text)
                lastSyncedClipboardText = text
                phoneClipboardPreview = text
                statusMessage = "Copied Mac clipboard to \(dev.displayName)"
            } catch {
                if error.localizedDescription == "UNSUPPORTED_CMD_CLIPBOARD" {
                    if !universalClipboardEnabled {
                        universalClipboardEnabled = true
                    }
                    clipboardBridge.sendClipboardToPhone(text)
                    phoneClipboardPreview = text
                    statusMessage = "Copied Mac clipboard to \(dev.displayName) via Universal Clipboard"
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func typeClipboardToPhone() {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            errorMessage = "Mac clipboard has no text to type."
            return
        }
        errorMessage = nil

        Task {
            do {
                try await service.sendText(serial: dev.serial, text: text)
                phoneClipboardPreview = text
                statusMessage = "Typed Mac clipboard text onto \(dev.displayName)"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func pullClipboardFromPhone() {
        guard let dev = selectedDevice, dev.isReady else {
            errorMessage = "No ready Android device connected."
            return
        }
        errorMessage = nil

        Task {
            do {
                let text = try await service.getPhoneClipboard(serial: dev.serial)
                guard !text.isEmpty else {
                    errorMessage = "Phone clipboard is empty."
                    return
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                lastMacChangeCount = NSPasteboard.general.changeCount
                lastSyncedClipboardText = text
                phoneClipboardPreview = text
                statusMessage = "Copied phone clipboard to Mac"
            } catch {
                if error.localizedDescription == "UNSUPPORTED_CMD_CLIPBOARD" {
                    if !universalClipboardEnabled {
                        universalClipboardEnabled = true
                    }
                    statusMessage = "Clipboard bridge active — anything copied on your phone syncs automatically to Mac"
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

private final class NotificationBannerDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private weak var viewModel: PhoneViewModel?

    init(viewModel: PhoneViewModel) {
        self.viewModel = viewModel
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let pkg = userInfo["packageName"] as? String ?? ""
        let key = userInfo["notificationKey"] as? String ?? ""
        let title = userInfo["title"] as? String ?? ""
        let actionId = response.actionIdentifier
        let replyText = (response as? UNTextInputNotificationResponse)?.userText

        Task { @MainActor [weak self] in
            guard let vm = self?.viewModel else { return }
            switch actionId {
            case "DISMISS_PHONE":
                if !key.isEmpty {
                    vm.dismissNotification(key: key)
                }
            case "QUICK_REPLY":
                if let replyText, !pkg.isEmpty {
                    vm.handleNotificationReply(packageName: pkg, title: title, replyText: replyText)
                }
            case "OPEN_APP", UNNotificationDefaultActionIdentifier:
                if !pkg.isEmpty {
                    vm.handleNotificationOpen(packageName: pkg, title: title)
                }
            default:
                break
            }
        }
        completionHandler()
    }
}
