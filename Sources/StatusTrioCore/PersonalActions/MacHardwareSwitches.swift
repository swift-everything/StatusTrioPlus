import AppKit
import IOKit.hid
import ObjectiveC

/// Only the built-in display digitizer. A Touch Bar, trackpad, tablet or
/// external display must never be seized. No reports are read or recorded.
@MainActor
final class DisplayTouchLock {
    private var owned: IOHIDDevice?

    static func matches(product: String?, builtIn: Bool, page: Int?, usage: Int?) -> Bool {
        builtIn && product == "Kiwi" && page == 0x0D && usage == 0x04
    }

    static func findDisplay() -> IOHIDDevice? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { return nil }
            defer { IOObjectRelease(service) }
            func property(_ name: String) -> AnyObject? {
                IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard property("Product") as? String == "Kiwi",
                  matches(product: property("Product") as? String,
                          builtIn: property("Built-In") as? Bool == true,
                          page: property("PrimaryUsagePage") as? Int,
                          usage: property("PrimaryUsage") as? Int) else { continue }
            return IOHIDDeviceCreate(kCFAllocatorDefault, service)
        }
    }

    func lock() -> Bool {
        if owned != nil { return true }
        guard let device = Self.findDisplay(),
              IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) == kIOReturnSuccess
        else { return false }
        owned = device
        return true
    }

    func unlock() {
        guard let device = owned else { return }
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        owned = nil
    }
}

/// CoreBrightness controls the lid light for all users.
@MainActor
final class LidLogoLight {
    private let client: NSObject
    private let readSelector = NSSelectorFromString("copyPropertyForKey:")
    private let writeSelector = NSSelectorFromString("setProperty:forKey:")
    private let modeKey = "LEBacklightMode" as NSString
    private typealias Setter = @convention(c) (AnyObject, Selector, NSNumber, NSString) -> ObjCBool
    private let setter: Setter

    init?() {
        guard #available(macOS 27, *),
              Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load() == true,
              let type = NSClassFromString("BrightnessSystemClient") as? NSObject.Type,
              let read = class_getInstanceMethod(type, readSelector),
              let write = class_getInstanceMethod(type, writeSelector),
              let readEncoding = method_getTypeEncoding(read),
              let writeEncoding = method_getTypeEncoding(write),
              String(cString: readEncoding) == "@24@0:8@16",
              ["B32@0:8@16@24", "c32@0:8@16@24"].contains(String(cString: writeEncoding))
        else { return nil }
        client = type.init()
        setter = unsafeBitCast(method_getImplementation(write), to: Setter.self)
        guard let state = client.perform(readSelector, with: "LEPWMState")?.takeRetainedValue() as? NSDictionary,
              state.count > 0 else { return nil }
    }

    static func enabled(mode: Int?) -> Bool? {
        switch mode {
        case 0: false
        case 2: true
        default: nil
        }
    }

    func read() -> Bool? {
        let mode = client.perform(readSelector, with: modeKey)?.takeRetainedValue() as? NSNumber
        return Self.enabled(mode: mode?.intValue)
    }

    func set(_ enabled: Bool) -> Bool {
        setter(client, writeSelector, NSNumber(value: enabled ? 2 : 0), modeKey).boolValue
    }

    // Factor scales the system's ambient-light target. The mapping tables
    // alone don't update the live LED. Read the factor while a fade is active
    // and stop it at the requested level. Never write display nits or key levels.
    private let keyboardSelector = NSSelectorFromString("setProperty:withKey:keyboardID:")
    private typealias KeyboardSetter = @convention(c) (AnyObject, Selector, NSNumber, NSString, UInt64) -> ObjCBool
    private var controlsFactor = false
    private var logicalState: NSNumber? {
        client.perform(readSelector, with: "DisplayLogicalState")?.takeRetainedValue() as? NSNumber
    }

    var factor: Double? {
        guard let state = client.perform(readSelector, with: "LEPWMState")?.takeRetainedValue() as? NSDictionary,
              let number = state["Factor"] as? NSNumber, (0...1).contains(number.doubleValue)
        else { return nil }
        return number.doubleValue
    }

    private func keyboards() -> [NSNumber]? {
        let ids = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type,
              let read = class_getInstanceMethod(type, ids),
              let encoding = method_getTypeEncoding(read), String(cString: encoding) == "@16@0:8",
              let write = class_getInstanceMethod(Swift.type(of: client), keyboardSelector),
              let writeEncoding = method_getTypeEncoding(write),
              ["B40@0:8@16@24Q32", "c40@0:8@16@24Q32"].contains(String(cString: writeEncoding)),
              let keyboards = type.init().perform(ids)?.takeRetainedValue() as? [NSNumber],
              !keyboards.isEmpty else { return nil }
        return keyboards
    }

    var canDim: Bool { factor != nil && keyboards() != nil && logicalState?.intValue == 2 }

    // The duration is consumed by the next transition. Restore the system
    // default immediately, including on failure and before any suspension.
    private func transition(up: Bool, seconds: Double, keyboards: [NSNumber]) -> Bool {
        let duration = "LEPWMFactorFadeDuration" as NSString
        let state = "DisplayLogicalState" as NSString
        guard setter(client, writeSelector, NSNumber(value: seconds), duration).boolValue else { return false }
        defer { _ = setter(client, writeSelector, 0, duration) }
        guard setter(client, writeSelector, up ? 2 : 1, state).boolValue else { return false }
        if !up {
            // A global fade-out also reaches the keyboard. Keep its logical
            // state awake without setting its brightness or automatic mode.
            let send = unsafeBitCast(client.method(for: keyboardSelector), to: KeyboardSetter.self)
            for id in keyboards where !send(client, keyboardSelector, 2, state, id.uint64Value).boolValue {
                _ = setter(client, writeSelector, 2, state)
                return false
            }
        }
        return true
    }

    private static let holdSeconds = 1_000_000_000.0

    private func hold(_ ids: [NSNumber]) -> Bool {
        transition(up: false, seconds: Self.holdSeconds, keyboards: ids)
            && transition(up: true, seconds: Self.holdSeconds, keyboards: ids)
    }

    func releaseBrightness() {
        guard controlsFactor else { return }
        controlsFactor = false
        guard logicalState?.intValue == 2, let ids = keyboards() else { return }
        _ = transition(up: false, seconds: Self.holdSeconds, keyboards: ids)
        _ = transition(up: true, seconds: 0.18, keyboards: ids)
    }

    func adjust(to percent: Int) async -> Bool {
        guard (1...100).contains(percent), read() == true else { return false }
        guard logicalState?.intValue == 2, let ids = keyboards(), factor != nil else { return false }
        let target = Double(percent) / 100
        controlsFactor = true
        var success = false
        defer { if !success && !Task.isCancelled { releaseBrightness() } }
        for attempt in 0..<4 {
            guard !Task.isCancelled, let current = factor, read() == true else { return false }
            let up = current < target
            if abs(current - target) > 0.014 || percent == 100 {
                let rising = up || percent == 100
                let duration = percent == 100 ? 0.2 : (attempt == 0 ? 0.58 : 1.75)
                guard transition(up: !rising, seconds: Self.holdSeconds, keyboards: ids),
                      transition(up: rising, seconds: duration, keyboards: ids) else { return false }
                for _ in 0..<80 {
                    try? await Task.sleep(for: .milliseconds(10))
                    guard !Task.isCancelled, let actual = factor else { return false }
                    if rising ? actual >= target - 0.009 : actual <= target + 0.009 { break }
                }
            }
            if percent < 100 && !hold(ids) { return false }
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, let final = factor else { return false }
            if abs(final - target) <= 0.022 {
                controlsFactor = percent < 100
                success = true
                return true
            }
        }
        return false
    }
}
