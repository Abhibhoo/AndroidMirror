import XCTest
@testable import AndroidMirror

final class AndroidMirrorTests: XCTestCase {
    func testControlEncoderSetClipboardPacket() {
        let packet = ScrcpyControlEncoder.setClipboard(text: "hello", paste: true)
        XCTAssertEqual(packet.count, 14 + 5)
        XCTAssertEqual(packet[0], 9)
        XCTAssertEqual(packet[9], 1)
        XCTAssertEqual(packet.readUInt32BE(at: 10), 5)
        XCTAssertEqual(String(data: packet.subdata(in: 14..<19), encoding: .utf8), "hello")
    }

    func testControlEncoderKeyTapProducesDownAndUp() {
        let packets = ScrcpyControlEncoder.keyTap(keycode: 3)
        XCTAssertEqual(packets.count, 2)
        XCTAssertEqual(packets[0][0], 0)
        XCTAssertEqual(packets[0][1], 0)
        XCTAssertEqual(packets[1][0], 0)
        XCTAssertEqual(packets[1][1], 1)
    }

    func testControlEncoderScrollClampsOutOfRangeValues() {
        let packet = ScrcpyControlEncoder.scrollEvent(
            x: 100, y: 200,
            screenWidth: 1080, screenHeight: 2400,
            hScroll: 5.0, vScroll: -5.0
        )
        XCTAssertEqual(packet[0], 3)
        XCTAssertEqual(packet.count, 21)
    }

    func testControlEncoderDisplayPowerPacket() {
        let offPacket = ScrcpyControlEncoder.setDisplayPower(on: false)
        let onPacket = ScrcpyControlEncoder.setDisplayPower(on: true)
        XCTAssertEqual(offPacket.count, 2)
        XCTAssertEqual(onPacket.count, 2)
        XCTAssertEqual(offPacket[1], 0)
        XCTAssertEqual(onPacket[1], 1)
    }

    func testAndroidDeviceDisplayNameAndFlags() {
        let wireless = AndroidDevice(serial: "192.168.1.68:5555", state: "device", model: "moto_g37_power", product: "sydnyl")
        XCTAssertTrue(wireless.isReady)
        XCTAssertTrue(wireless.isWireless)
        XCTAssertEqual(wireless.displayName, "moto g37 power")

        let usb = AndroidDevice(serial: "ZA223PLXVQ", state: "unauthorized", model: "", product: "")
        XCTAssertFalse(usb.isReady)
        XCTAssertFalse(usb.isWireless)
        XCTAssertEqual(usb.displayName, "ZA223PLXVQ")
    }

    func testTouchIDVaultEmptyDeviceIdDoesNotPrompt() {
        XCTAssertFalse(TouchIDPasscodeVault.shared.hasEnrolledPasscode(forDeviceId: ""))
        XCTAssertFalse(TouchIDPasscodeVault.shared.hasEnrolledPasscode(forDeviceId: "   "))
    }

    func testBonjourMdnsFinderTimeoutDoesNotHang() async {
        let svc = ADBService()
        let start = Date()
        let result = await svc.findMdnsEndpoint(
            serviceType: "_nonexistent-test-service._tcp",
            matchingInstance: "NO_SUCH_INSTANCE",
            timeoutSeconds: 0.4
        )
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertNil(result)
        XCTAssertLessThan(elapsed, 2.0)
    }
}
