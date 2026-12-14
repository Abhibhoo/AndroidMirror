import Foundation

struct AndroidDevice: Identifiable, Hashable {
    let serial: String
    let state: String
    var model: String
    let product: String
    var manufacturer: String = ""
    var hardwareSerial: String = ""
    var androidVersion: String = ""
    var batteryLevel: Int? = nil
    var isCharging: Bool = false
    var storageTotalGB: Double? = nil
    var storageFreeGB: Double? = nil
    var themeAccentHex: String? = nil
    var lastSynced: Date = Date()

    var id: String { serial }

    var isWireless: Bool {
        serial.contains(":") || serial.contains("_adb-tls-connect")
    }

    var displayName: String {
        if !model.isEmpty {
            return model.replacingOccurrences(of: "_", with: " ")
        }
        return serial
    }

    var isReady: Bool {
        state == "device"
    }
}

struct PhoneApp: Identifiable, Hashable, Codable {
    let name: String
    let packageName: String
    let isSystem: Bool

    var id: String { packageName }

    var initials: String {
        let words = name.split(separator: " ")
        if words.count >= 2 {
            return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }
}

struct PhoneNotification: Identifiable, Hashable {
    let id: String
    let packageName: String
    let title: String
    let text: String
    let subText: String
    let isOngoing: Bool
}

enum CallState: Int, Sendable {
    case idle = 0
    case ringing = 1
    case offhook = 2

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .ringing: return "Incoming Call"
        case .offhook: return "In Call"
        }
    }
}

struct PhoneCallInfo: Equatable, Sendable {
    let state: CallState
    let number: String
}

struct PhoneContact: Identifiable, Hashable {
    let id: String
    let rawContactId: String
    let name: String
    let number: String

    var initials: String {
        let words = name.split(separator: " ")
        if words.count >= 2 {
            return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }
}

enum RecentCallType: Int, Sendable {
    case incoming = 1
    case outgoing = 2
    case missed = 3
    case voicemail = 4
    case rejected = 5
    case blocked = 6

    var label: String {
        switch self {
        case .incoming: return "Incoming"
        case .outgoing: return "Outgoing"
        case .missed: return "Missed"
        case .voicemail: return "Voicemail"
        case .rejected: return "Declined"
        case .blocked: return "Blocked"
        }
    }

    var symbol: String {
        switch self {
        case .incoming: return "phone.arrow.down.left.fill"
        case .outgoing: return "phone.arrow.up.right.fill"
        case .missed: return "phone.down.fill"
        case .rejected, .blocked: return "phone.badge.minus"
        case .voicemail: return "recordingtape"
        }
    }
}

struct RecentCall: Identifiable, Hashable {
    let id: String
    let name: String
    let number: String
    let type: RecentCallType
    let date: Date
    let durationSeconds: Int

    var displayName: String {
        name.isEmpty ? number : name
    }

    var formattedDuration: String {
        if durationSeconds <= 0 { return "0s" }
        let mins = durationSeconds / 60
        let secs = durationSeconds % 60
        return mins > 0 ? "\(mins)m \(secs)s" : "\(secs)s"
    }
}

enum CameraFacing: String, CaseIterable, Identifiable {
    case back = "back"
    case front = "front"

    var id: String { rawValue }
    var title: String {
        self == .back ? "Back Camera" : "Front Camera"
    }
}

struct PhoneServiceShortcut: Identifiable, Hashable {
    enum Action: Hashable {
        case settingsAction(String)
        case adbCommand([String])
        case expandNotifications
        case expandQuickSettings
        case keyEvent(Int)
    }

    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let tintName: String
    let action: Action
}

struct MirrorOptions: Codable, Equatable {
    var turnScreenOff: Bool = false
    var stayAwake: Bool = true
    var alwaysOnTop: Bool = false
    var forwardAudio: Bool = true
    var borderless: Bool = false
    var virtualDisplaySize: String = "1080x2340/420"
    var openAppsInOwnWindow: Bool = true
}

struct ActiveMirrorSession: Identifiable {
    let id: UUID
    let title: String
    let packageName: String?
    let process: Process
    let startedAt: Date
}

struct PhoneFile: Identifiable, Hashable {
    let remotePath: String
    let name: String
    let sizeBytes: Int64
    let modifiedAt: Date

    var id: String { remotePath }

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    var isImage: Bool {
        ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(fileExtension)
    }

    var isVideo: Bool {
        ["mp4", "mov", "mkv", "webm", "3gp"].contains(fileExtension)
    }

    var isMedia: Bool {
        isImage || isVideo
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

struct PhoneDirectoryItem: Identifiable, Hashable {
    let path: String
    let name: String
    let isDirectory: Bool
    let sizeBytes: Int64
    let modifiedAt: Date
    let childCount: Int?

    var id: String { path }

    var fileExtension: String {
        isDirectory ? "" : (name as NSString).pathExtension.lowercased()
    }

    var formattedSize: String {
        if isDirectory {
            if let count = childCount {
                return count == 1 ? "1 item" : "\(count) items"
            }
            return "Folder"
        }
        return ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    var asPhoneFile: PhoneFile {
        PhoneFile(remotePath: path, name: name, sizeBytes: sizeBytes, modifiedAt: modifiedAt)
    }
}
