import Foundation

public enum KeyboardShiftMode: Equatable, Sendable {
    case off
    case shifted
    case capsLocked

    public var shouldUppercaseLetters: Bool {
        self != .off
    }

    public var isCapsLocked: Bool {
        self == .capsLocked
    }

    public mutating func handleShiftTap() {
        switch self {
        case .off:
            self = .shifted
        case .shifted:
            self = .capsLocked
        case .capsLocked:
            self = .off
        }
    }

    public mutating func handleLetterPress() {
        if self == .shifted {
            self = .off
        }
    }
}
