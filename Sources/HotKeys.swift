import AppKit

/// Watches the keyboard through an event tap. Needs the Accessibility permission.
@MainActor
final class HotKeys {
    static var shared: HotKeys?

    private let switcher: Switcher
    private var tap: CFMachPort?

    private enum Key {
        static let tab: Int64 = 48
        static let escape: Int64 = 53
        static let returnKey: Int64 = 36
        static let enter: Int64 = 76
        static let delete: Int64 = 51
        static let left: Int64 = 123
        static let right: Int64 = 124
        static let down: Int64 = 125
        static let up: Int64 = 126
    }

    init(switcher: Switcher) {
        self.switcher = switcher
    }

    /// Returns false when macOS refuses the tap, which means the permission is missing.
    func start() -> Bool {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                                          callback: tapCallback, userInfo: nil) else { return false }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Returns true to swallow the event.
    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let flags = event.flags
        let command = flags.contains(.maskCommand)
        let shift = flags.contains(.maskShift)
        let otherModifiers = !flags.intersection([.maskAlternate, .maskControl]).isEmpty

        switch type {
        case .flagsChanged:
            if switcher.isOpen && !command { switcher.triggerReleased() }
            return false

        case .keyUp:
            return switcher.isOpen

        case .keyDown:
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            guard switcher.isOpen else {
                guard key == Key.tab, command, !otherModifiers else { return false }
                switcher.open(reverse: shift)
                return true
            }
            switch key {
            case Key.tab: switcher.move(shift ? -1 : 1)
            case Key.up, Key.left: switcher.move(-1)
            case Key.down, Key.right: switcher.move(1)
            case Key.escape: switcher.cancel()
            case Key.returnKey, Key.enter: switcher.commit()
            case Key.delete: switcher.deleteBackward()
            default:
                // Read the key without Command, so Command+Q gives "q".
                guard !otherModifiers,
                      let text = NSEvent(cgEvent: event)?.charactersIgnoringModifiers,
                      let scalar = text.unicodeScalars.first,
                      !CharacterSet.controlCharacters.contains(scalar) else { break }
                if command && text.lowercased() == "q" {
                    // Holding Q must not confirm its own quit.
                    if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                        switcher.quitSelectedApp()
                    }
                } else if command && text.lowercased() == "p" {
                    switcher.togglePinOfSelected()
                } else if command, let digit = Int(text), (1...9).contains(digit) {
                    switcher.commit(at: digit - 1)
                } else {
                    switcher.type(text)
                }
            }
            return true

        default:
            return false
        }
    }
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                         refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let swallow = MainActor.assumeIsolated { HotKeys.shared?.handle(type, event) ?? false }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
