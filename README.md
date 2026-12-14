# Android Mirror

**Your Android phone, natively on your Mac.**

Android Mirror is a native **macOS 26 (Tahoe)** Liquid Glass app that brings seamless Android integration to your Mac—screen mirroring, Touch ID unlock, Universal Clipboard, Continuity Camera, two-way file sharing, notifications, and calls—all over local USB or Wi-Fi without cloud accounts or third-party servers.

[![Download v1](https://img.shields.io/badge/Download-v1%20(.dmg)-0A84FF?style=for-the-badge&logo=apple)](https://github.com/Abhibhoo/AndroidMirror/releases/download/v1/Android-Mirror-1-universal.dmg)
[![macOS 26+](https://img.shields.io/badge/macOS-26.0%2B%20Universal-black?style=for-the-badge)](https://github.com/Abhibhoo/AndroidMirror/releases/tag/v1)

---

## Download

- **Latest Release:** [Android Mirror v1](https://github.com/Abhibhoo/AndroidMirror/releases/tag/v1)
- **Direct Installer:** [Android-Mirror-1-universal.dmg](https://github.com/Abhibhoo/AndroidMirror/releases/download/v1/Android-Mirror-1-universal.dmg) (`Universal: Apple Silicon arm64 + Intel x86_64`)

### Requirements
- **Mac:** macOS 26.0 (Tahoe) or later
- **Android:** Developer Options enabled (USB Debugging, or Android 11+ Wireless Debugging for QR pairing)
- **Tools:** `scrcpy-server` is bundled inside the app; `adb` (Android Platform Tools) is checked and **automatically downloaded & installed** during first-time setup if missing.

---

## Features

- **Native Screen Mirroring & Virtual Display**
  - Low-latency hardware-accelerated mirroring powered by `scrcpy-server` over USB-C or Wi-Fi.
  - **Mirror with Screen Off**, forward phone audio to Mac, keep awake, always-on-top, borderless mode, and one-click screenshots to Desktop.
  - **Open Apps in Their Own Mac Window** using Virtual Display presets (`1080×2340`, `900×1950`, `1280×800`, or native resolution).
  - Drag and drop local files onto the mirror window to transfer them or install `.apk` packages.

- **Touch ID Unlock & Vault Lock**
  - Store your Android PIN/passcode encrypted in the macOS Keychain gated by Touch ID.
  - Wake, swipe up, and unlock your phone automatically with Touch ID on your Mac.
  - Optional auto-prompt for Touch ID when in-app Android fingerprint/passcode dialogs appear.
  - Lock **Photos** and **Files** behind Touch ID with automatic re-lock after 1 minute of inactivity.

- **Universal Clipboard (Headless Sync)**
  - Background two-way text sync between Android and Mac via a headless `scrcpy-server` bridge.
  - Optional Mac-to-phone clipboard image sync with a dedicated **Sync images between phone and Mac** toggle in Settings (`⌘,`).

- **Continuity Camera & Flashlight**
  - Use your Android rear or front camera as a Mac webcam / virtual camera feed with **Auto-Orientation** and a remote **Flashlight** toggle.

- **Apps, Photos & Files**
  - **Apps:** iPad-style paged app grid with pinning and one-click launch (on phone or in a dedicated Virtual Display window).
  - **Photos:** Fast cached thumbnail grid with automatic orientation correction, full-screen preview, and drag-and-drop into Mac apps (WhatsApp, Google Docs, Keep, Finder, etc.).
  - **Files:** Browse `All`, `Photos & Videos`, or `Downloads & Docs`, search, create folders, and drag-and-drop files in both directions.

- **Notifications, Calls & Contacts**
  - Forward Android notifications as native macOS banners.
  - Browse recent calls, search contacts, and place calls from the built-in Keypad.

- **Menu Bar Companion & Clean Uninstall**
  - Keep running in the background when the main window is closed, with live battery %, connection type, dynamic **Lock / Unlock Device**, **Continuity Camera**, **Flashlight**, and **Universal Clipboard** toggles.
  - **Launch at Login** support and one-click **Unlink** / **Uninstall & Delete All Data**.

---

## First-Time Setup

1. Open `Android-Mirror-1-universal.dmg` and drag **Android Mirror.app** into **Applications**.
2. Launch **Android Mirror** to start the 5-step **Welcome Setup**:
   - **Permissions & Tools:** Grant macOS Notifications and Local Network access. If `adb` is missing, Android Mirror installs Google's Android Platform Tools automatically.
   - **Connect Device:**
     - **QR Code (Android 11+):** Open **Settings → Developer options → Wireless debugging → Pair device with QR code** on your phone and scan the QR code.
     - **USB-C:** Connect via cable and accept **Allow USB debugging**.
     - **Manual:** Enter the pairing IP:Port and 6-digit code.
   - **Features & Security:** Optionally register your passcode with Touch ID, enable Universal Clipboard, and configure Continuity Camera.

> [!NOTE]
> **Optional Continuity Camera Virtual Extension:** On development-signed builds, macOS System Integrity Protection (SIP) blocks third-party CoreMediaIO virtual camera extensions unless SIP is disabled in macOS Recovery (`csrutil disable`). All other features work normally with SIP enabled.

---

## Build from Source

```zsh
# Build release binary
swift build -c release

# Run unit tests
swift test

# Build Universal (.dmg) installer (arm64 + x86_64)
./package_dmg.sh
```

---

## Privacy

Android Mirror communicates exclusively with your Android device over local USB or your local Wi-Fi network via ADB. Passcodes are stored locally in the macOS Keychain protected by Touch ID. No accounts, analytics, or external servers are used.
