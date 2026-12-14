import Foundation

enum ScrcpyControlEncoder {
    static let typeInjectKeycode: UInt8 = 0
    static let typeInjectTouchEvent: UInt8 = 2
    static let typeInjectScrollEvent: UInt8 = 3
    static let typeBackOrScreenOn: UInt8 = 4
    static let typeSetClipboard: UInt8 = 9
    static let typeSetDisplayPower: UInt8 = 10

    static let actionDown: UInt8 = 0
    static let actionUp: UInt8 = 1
    static let actionMove: UInt8 = 2

    static let pointerIdMouse: Int64 = -1
    static let buttonPrimary: Int32 = 1 << 0

    static func keyEvent(action: UInt8, keycode: Int32, repeatCount: Int32 = 0, metastate: Int32 = 0) -> Data {
        var data = Data(capacity: 14)
        data.append(typeInjectKeycode)
        data.append(action)
        data.appendBigEndian(keycode)
        data.appendBigEndian(repeatCount)
        data.appendBigEndian(metastate)
        return data
    }

    static func keyTap(keycode: Int32) -> [Data] {
        [
            keyEvent(action: actionDown, keycode: keycode),
            keyEvent(action: actionUp, keycode: keycode)
        ]
    }

    static func touchEvent(
        action: UInt8,
        pointerId: Int64 = pointerIdMouse,
        x: Int32,
        y: Int32,
        screenWidth: UInt16,
        screenHeight: UInt16,
        pressure: Float,
        actionButton: Int32 = buttonPrimary,
        buttons: Int32 = buttonPrimary
    ) -> Data {
        var data = Data(capacity: 32)
        data.append(typeInjectTouchEvent)
        data.append(action)
        data.appendBigEndian(pointerId)
        data.appendBigEndian(x)
        data.appendBigEndian(y)
        data.appendBigEndian(screenWidth)
        data.appendBigEndian(screenHeight)
        let clamped = max(0.0, min(1.0, pressure))
        let u16Pressure = UInt16(clamped * Float(UInt16.max))
        data.appendBigEndian(u16Pressure)
        data.appendBigEndian(actionButton)
        data.appendBigEndian(buttons)
        return data
    }

    static func setClipboard(text: String, paste: Bool = false) -> Data {
        let utf8 = Data(text.utf8)
        var data = Data(capacity: 14 + utf8.count)
        data.append(typeSetClipboard)
        data.appendBigEndian(UInt64(0)) // sequence (0 = no ack)
        data.append(paste ? UInt8(1) : UInt8(0))
        data.appendBigEndian(UInt32(utf8.count))
        data.append(utf8)
        return data
    }

    static func scrollEvent(
        x: Int32,
        y: Int32,
        screenWidth: UInt16,
        screenHeight: UInt16,
        hScroll: Float,
        vScroll: Float,
        buttons: Int32 = 0
    ) -> Data {
        var data = Data(capacity: 21)
        data.append(typeInjectScrollEvent)
        data.appendBigEndian(x)
        data.appendBigEndian(y)
        data.appendBigEndian(screenWidth)
        data.appendBigEndian(screenHeight)
        data.appendBigEndian(floatToI16FixedPoint(hScroll))
        data.appendBigEndian(floatToI16FixedPoint(vScroll))
        data.appendBigEndian(buttons)
        return data
    }

    static func setDisplayPower(on: Bool) -> Data {
        var data = Data(capacity: 2)
        data.append(typeSetDisplayPower)
        data.append(on ? 1 : 0)
        return data
    }

    private static func floatToI16FixedPoint(_ value: Float) -> Int16 {
        let clamped = max(-1.0, min(1.0, value))
        if clamped >= 1.0 { return Int16.max }
        if clamped <= -1.0 { return Int16.min }
        return Int16(clamped * Float(Int16.max))
    }
}

private extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { raw in
            append(contentsOf: raw)
        }
    }
}
