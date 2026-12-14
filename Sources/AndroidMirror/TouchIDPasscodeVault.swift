import Foundation
@preconcurrency import Security
@preconcurrency import LocalAuthentication

/// Keychain + Touch ID vault storing per-device Android passcodes gated by `.biometryCurrentSet`.
final class TouchIDPasscodeVault: @unchecked Sendable {
    static let shared = TouchIDPasscodeVault()

    private let service = "com.abhibhoo.AndroidMirror.DevicePasscodes"

    enum VaultError: LocalizedError, Equatable {
        case emptyPasscode
        case biometryUnavailable(String)
        case biometryChangedOrInvalidated
        case canceled
        case notEnrolled
        case keychainError(OSStatus)

        var errorDescription: String? {
            switch self {
            case .emptyPasscode:
                return "Passcode cannot be empty."
            case .biometryUnavailable(let reason):
                return "Touch ID is unavailable: \(reason)"
            case .biometryChangedOrInvalidated:
                return "Touch ID fingerprints changed or this saved passcode was invalidated. Please re-register your passcode."
            case .canceled:
                return "Touch ID authentication was canceled."
            case .notEnrolled:
                return "No Touch ID passcode is enrolled for this device."
            case .keychainError(let status):
                let msg = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
                return "Keychain error: \(msg)"
            }
        }
    }

    private init() {}

    /// Checks whether a passcode is stored for `deviceId` without triggering any Touch ID prompt.
    func hasEnrolledPasscode(forDeviceId deviceId: String) -> Bool {
        let trimmed = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let context = LAContext()
        context.interactionNotAllowed = true

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: trimmed,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnAttributes as String: true,
            kSecUseDataProtectionKeychain as String: true,
            kSecUseAuthenticationContext as String: context
        ]

        let status = SecItemCopyMatching(query as CFDictionary, nil)
        // errSecInteractionNotAllowed means the item exists and requires Touch ID
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    /// Prompts Touch ID and saves (or overwrites) the device passcode in the macOS Keychain.
    func enrollPasscode(_ passcode: String, forDeviceId deviceId: String) async throws {
        let trimmedId = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty, !passcode.isEmpty else {
            throw VaultError.emptyPasscode
        }

        let context = LAContext()
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyError) else {
            throw VaultError.biometryUnavailable(policyError?.localizedDescription ?? "Biometrics not configured.")
        }

        let authenticated: Bool = try await withCheckedThrowingContinuation { cont in
            context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "Authenticate with Touch ID to save the passcode for \(trimmedId)."
            ) { success, error in
                if success {
                    cont.resume(returning: true)
                } else if let laErr = error as? LAError {
                    cont.resume(throwing: Self.mapLAError(laErr))
                } else {
                    cont.resume(throwing: VaultError.biometryUnavailable(error?.localizedDescription ?? "Authentication failed."))
                }
            }
        }
        guard authenticated else { return }

        var cfError: Unmanaged<CFError>?
        guard let accessControl = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            .biometryCurrentSet,
            &cfError
        ) else {
            let reason = (cfError?.takeRetainedValue() as Error?)?.localizedDescription ?? "Failed to create access control."
            throw VaultError.biometryUnavailable(reason)
        }

        let passcodeData = Data(passcode.utf8)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let deleteQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: self.service,
                    kSecAttrAccount as String: trimmedId,
                    kSecUseDataProtectionKeychain as String: true
                ]
                SecItemDelete(deleteQuery as CFDictionary)

                let addQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: self.service,
                    kSecAttrAccount as String: trimmedId,
                    kSecValueData as String: passcodeData,
                    kSecAttrAccessControl as String: accessControl,
                    kSecUseDataProtectionKeychain as String: true,
                    kSecUseAuthenticationContext as String: context
                ]

                let status = SecItemAdd(addQuery as CFDictionary, nil)
                if status == errSecSuccess {
                    cont.resume()
                } else {
                    cont.resume(throwing: Self.mapKeychainStatus(status))
                }
            }
        }
    }

    /// Prompts Touch ID off the main thread and retrieves the stored passcode for `deviceId`.
    func retrievePasscode(forDeviceId deviceId: String) async throws -> String {
        let trimmedId = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else {
            throw VaultError.notEnrolled
        }

        let context = LAContext()
        context.localizedReason = "Unlock your Android device with Touch ID."

        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyError) else {
            throw VaultError.biometryUnavailable(policyError?.localizedDescription ?? "Touch ID unavailable.")
        }

        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: self.service,
                    kSecAttrAccount as String: trimmedId,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecReturnData as String: true,
                    kSecUseDataProtectionKeychain as String: true,
                    kSecUseAuthenticationContext as String: context
                ]

                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                guard status == errSecSuccess else {
                    cont.resume(throwing: Self.mapKeychainStatus(status))
                    return
                }

                guard var data = result as? Data,
                      let passcode = String(data: data, encoding: .utf8) else {
                    cont.resume(throwing: VaultError.keychainError(errSecDecode))
                    return
                }
                data.resetBytes(in: 0..<data.count)
                cont.resume(returning: passcode)
            }
        }
    }

    /// Removes the saved Touch ID passcode for `deviceId`.
    func deletePasscode(forDeviceId deviceId: String) throws {
        let trimmedId = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: trimmedId,
            kSecUseDataProtectionKeychain as String: true
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Self.mapKeychainStatus(status)
        }
    }

    func deleteAllPasscodes() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Prompts Mac Touch ID (with system password fallback) to unlock in-app sections like Photos or Files.
    func authenticateMacUser(reason: String) async throws {
        let context = LAContext()
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            throw VaultError.biometryUnavailable(policyError?.localizedDescription ?? "Authentication unavailable.")
        }

        let ok: Bool = try await withCheckedThrowingContinuation { cont in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                if success {
                    cont.resume(returning: true)
                } else if let laErr = error as? LAError {
                    cont.resume(throwing: Self.mapLAError(laErr))
                } else {
                    cont.resume(throwing: VaultError.biometryUnavailable(error?.localizedDescription ?? "Authentication failed."))
                }
            }
        }
        if !ok {
            throw VaultError.canceled
        }
    }

    private static func mapLAError(_ error: LAError) -> VaultError {
        switch error.code {
        case .userCancel, .appCancel, .systemCancel:
            return .canceled
        case .biometryNotAvailable, .biometryNotEnrolled:
            return .biometryUnavailable(error.localizedDescription)
        case .biometryLockout:
            return .biometryUnavailable("Touch ID is locked out. Unlock your Mac with your password first.")
        case .invalidContext:
            return .biometryChangedOrInvalidated
        default:
            return .biometryUnavailable(error.localizedDescription)
        }
    }

    private static func mapKeychainStatus(_ status: OSStatus) -> VaultError {
        switch status {
        case errSecUserCanceled:
            return .canceled
        case errSecItemNotFound:
            return .notEnrolled
        case errSecAuthFailed, errSecDecode:
            return .biometryChangedOrInvalidated
        case errSecInteractionNotAllowed:
            return .biometryUnavailable("User interaction is not allowed.")
        default:
            return .keychainError(status)
        }
    }
}
