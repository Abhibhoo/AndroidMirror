import SwiftUI

struct PasscodeEnrollmentSheet: View {
    @ObservedObject var vm: PhoneViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var passcode = ""
    @State private var confirmPasscode = ""
    @State private var errorText: String?
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "touchid")
                    .font(.system(size: 28))
                    .foregroundStyle(.pink)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Register Passcode with Touch ID")
                        .font(.headline)
                    Text(vm.selectedDevice?.displayName ?? "Android Device")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Text("Your Android PIN or password is stored encrypted in the macOS Keychain on this Mac and requires Touch ID before unlocking your phone.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                SecureField("Android PIN or Passcode", text: $passcode)
                    .textFieldStyle(.roundedBorder)
                SecureField("Confirm Passcode", text: $confirmPasscode)
                    .textFieldStyle(.roundedBorder)
            }

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Cancel") {
                    clearFields()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    Task { await saveWithTouchID() }
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Save with Touch ID", systemImage: "touchid")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(passcode.isEmpty || passcode != confirmPasscode || isSaving)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 400)
        .onDisappear {
            clearFields()
        }
    }

    private func saveWithTouchID() async {
        guard passcode == confirmPasscode, !passcode.isEmpty else {
            errorText = "Passcodes do not match."
            return
        }
        isSaving = true
        errorText = nil
        let secret = passcode
        do {
            try await vm.enrollPasscode(secret)
            clearFields()
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
        isSaving = false
    }

    private func clearFields() {
        passcode = ""
        confirmPasscode = ""
    }
}

struct ManualUnlockSheet: View {
    @ObservedObject var vm: PhoneViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var passcode = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Unlock \(vm.selectedDevice?.displayName ?? "Phone")", systemImage: "lock.open.fill")
                .font(.headline)

            SecureField("Enter Android PIN or Passcode", text: $passcode)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    submit()
                }

            HStack {
                Button("Cancel") {
                    passcode = ""
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Unlock") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .disabled(passcode.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onDisappear {
            passcode = ""
        }
    }

    private func submit() {
        let secret = passcode
        passcode = ""
        vm.unlockSelectedDeviceManually(secret)
        dismiss()
    }
}

struct PrivacyTouchIDLockOverlay: View {
    let title: String
    let isAuthenticating: Bool
    let errorMessage: String?
    let onUnlock: () -> Void
    @State private var didAutoPrompt = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)

            if !isAuthenticating && didAutoPrompt {
                VStack(spacing: 12) {
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                    }

                    Button(action: onUnlock) {
                        Label("Unlock \(title.replacingOccurrences(of: " Locked", with: ""))", systemImage: "touchid")
                            .font(.system(size: 13.5, weight: .semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .task {
            if !didAutoPrompt {
                didAutoPrompt = true
                onUnlock()
            }
        }
    }
}
