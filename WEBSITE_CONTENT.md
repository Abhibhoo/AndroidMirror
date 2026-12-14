# Android Mirror — Website Content & Product Specification

## 1. Product Overview
- **App Name:** Android Mirror
- **Version:** 1
- **Tagline:** Your Android phone, natively on your Mac.
- **Short Pitch:** Mirror your Android screen, unlock with Touch ID, sync your clipboard, use your phone as a Mac webcam, drag and drop files, and manage calls, photos, and notifications—all in one native macOS 26 Liquid Glass app.
- **Platform & Requirements:**
  - **macOS:** macOS 26.0 (Tahoe) or later — Universal binary (Apple Silicon `arm64` + Intel `x86_64`)
  - **Distribution:** Direct `.dmg` download (`Android-Mirror-1-universal.dmg`, ~6.5 MB)
  - **Android:** Android device with Developer Options / USB Debugging (or Android 11+ Wireless Debugging for QR code pairing)
  - **Dependencies:** `scrcpy-server` is bundled inside the app; `adb` (Android Platform Tools) is checked and automatically downloaded/installed during first-time setup if missing.

---

## 2. Hero Section
- **Headline:** Android + Mac, Finally Seamless.
- **Subheadline:** Native screen mirroring, Touch ID unlock, Universal Clipboard, Continuity Camera, and two-way file sharing for Android—built for macOS 26 with Liquid Glass.
- **Primary CTA:** Download for Mac (`Android-Mirror-1-universal.dmg` · v1 · Universal · macOS 26+)
- **Secondary CTA:** View Setup Guide

---

## 3. Core Features

### 1. Native Screen Mirroring & App Windows
- **Hardware-Accelerated Mirroring:** Low-latency native mirroring powered by `scrcpy-server` over USB-C or Wi-Fi—no separate SDL window or extra Dock clutter.
- **Mirror with Screen Off:** Keep your phone's physical display turned off while controlling it from your Mac.
- **Open Apps in Their Own Mac Window (Virtual Display):** Launch any Android app into a dedicated virtual display window on Mac with selectable presets:
  - Phone Portrait (`1080×2340 @ 420 dpi`)
  - Compact Portrait (`900×1950 @ 360 dpi`)
  - Tablet / Desktop (`1280×800 @ 240 dpi`)
  - Match Phone Native Display
- **Mirror Controls:** Forward phone audio to Mac, keep phone awake, always-on-top mode, borderless mode, one-click screenshot to Desktop, and smooth trackpad/mouse gestures.
- **Two-Way Drag & Drop into Mirror:** Drag local files onto the mirror window to transfer them or install `.apk` files, or drag text directly.

### 2. Touch ID Unlock & Privacy Lock
- **Unlock Phone with Mac Touch ID:** Enroll your Android PIN/passcode securely in the macOS Keychain gated by Touch ID. When your phone is locked, authenticate with Touch ID on your Mac to wake, swipe up, and unlock your phone automatically.
- **In-App Fingerprint & Passcode Auto-Prompt:** Automatically prompts Touch ID on your Mac when an Android app requests biometric/passcode authentication.
- **Photos & Files Vault Lock:** Lock the Photos and Files tabs behind Touch ID with automatic re-lock after 1 minute of inactivity.

### 3. Universal Clipboard (Headless Sync)
- **Instant Two-Way Text Sync:** Copy text on your Android phone and paste on your Mac—or copy on Mac and paste on Android—running quietly in the background via a headless `scrcpy-server` bridge.
- **Optional Clipboard Image Sync:** Automatically push copied Mac images to your phone, with a dedicated toggle in Settings (**Sync images between phone and Mac**) if you prefer text-only sync.

### 4. Continuity Camera & Flashlight
- **Use Your Phone as a Mac Webcam:** Stream your Android rear or front camera directly into a floating preview or macOS virtual camera feed.
- **Smart Controls:** Switch between Rear and Front cameras, toggle the phone's **Flashlight** (torch), and enable **Auto-Orientation** so the camera feed rotates with your phone.

### 5. Apps, Photos & Files
- **Paged Apps Launcher:** Browse installed Android apps in an iPad-style paged grid, pin favorites, and launch apps on the phone or in their own Virtual Display window.
- **Photos Gallery:** Fast cached thumbnail grid with automatic EXIF/MediaStore orientation correction, full-resolution preview, and drag-and-drop directly into Mac apps (WhatsApp, Google Docs, Keep, Finder, etc.).
- **Full Files Browser:** Browse `All`, `Photos & Videos`, or `Downloads & Docs`, create folders, search, drag-and-drop files from your Mac to upload, or drag files out to any Mac app.

### 6. Notifications, Calls & Contacts
- **macOS Notification Banners:** Forward Android app notifications directly to macOS Notification Center with the real app name and message content.
- **Calls & Contacts:** Browse recent call logs, search contacts, and place calls directly from the **Keypad** tab.

### 7. Always-Ready Menu Bar App & Device Info
- **Menu Bar Controls:** Keep Android Mirror running in the background (`Keep running in background when window is closed`) with live phone battery percentage, connection type (USB/Wi-Fi), dynamic **Lock / Unlock Device**, **Mirror Screen**, **Mirror with Screen Off**, **Take Screenshot**, **Continuity Camera**, **Flashlight**, and **Universal Clipboard** toggles.
- **Device Info & Launch at Login:** View phone model, Android version, storage breakdown, custom device wallpaper, and toggle **Launch at Login**.
- **Clean Unlink & Uninstall:** Unlink a device (clears saved passcode, wireless address, and resets setup) or completely uninstall Android Mirror and wipe all Keychain/cache/preferences data in one click.

---

## 4. First-Time Setup Guide (5 Steps)

1. **Install Android Mirror**
   - Download `Android-Mirror-1-universal.dmg`, open it, and drag **Android Mirror.app** into **Applications**.
   - Launch Android Mirror. On first launch, the embedded 5-step **Welcome Setup** opens automatically.

2. **Permissions & Automatic Tool Setup (Step 2)**
   - **Notifications:** Click **Allow** to enable macOS notification banners for Android alerts.
   - **Local Network:** macOS prompts for Local Network access so Android Mirror can discover and pair with your phone over Wi-Fi.
   - **ADB & scrcpy-server:** `scrcpy-server` is built in. If `adb` is not already installed on your Mac, Android Mirror **automatically downloads and installs** official Android Platform Tools (`~/Library/Android/sdk/platform-tools/adb`) during this step.

3. **Connect Your Android Device (Step 3)**
   - **QR Code (Wireless, Android 11+):** On your phone, go to **Settings → Developer options → Wireless debugging → Pair device with QR code** and scan the QR code shown in Android Mirror. It pairs and connects automatically over Wi-Fi.
   - **USB-C:** Plug in your phone via USB-C and accept the **Allow USB debugging** prompt on your phone.
   - **Manual:** Enter the pairing IP:Port and 6-digit pairing code from Wireless debugging.

4. **Features & Security (Step 4)**
   - Optionally register your Android PIN/passcode with **Touch ID**, enable **Universal Clipboard**, and enable **Continuity Camera**.

5. **All Set (Step 5)**
   - Click **Finish** to open your connected device dashboard—or press `⌘,` anytime to open Settings.

---

## 5. Architecture & Privacy Highlights
- **100% Local Connection:** Communicates directly with your phone over USB or your local Wi-Fi network via ADB—no cloud servers, no accounts, and no telemetry.
- **macOS Keychain Security:** Saved Android passcodes are stored encrypted in the local macOS Keychain and gated behind Touch ID (`LocalAuthentication`).

---

## 6. FAQ
- **Which Macs are supported?** Any Apple Silicon or Intel Mac running **macOS 26.0 (Tahoe) or later**.
- **Do I need to install Homebrew, scrcpy, or adb manually?** No. `scrcpy-server` is bundled in the app, and `adb` is downloaded and installed automatically during first-time setup if not already present.
- **Does wireless pairing work without a cable?** Yes, on Android 11+ using **Wireless debugging → Pair device with QR code**.
- **Can I keep it running after closing the main window?** Yes—enable **Keep running in background when window is closed** and access everything from the macOS menu bar icon.
