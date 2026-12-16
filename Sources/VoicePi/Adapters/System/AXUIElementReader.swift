import ApplicationServices
import Foundation

/// Low-level Accessibility attribute reader with messaging timeouts, CFTypeID guards,
/// and `AXUIElementCopyMultipleAttributeValues` IPC batching.
enum AXUIElementReader {
    static let defaultMessagingTimeoutSeconds: Float = 0.15

    nonisolated(unsafe) static let sharedSystemWideElement: AXUIElement = {
        let element = AXUIElementCreateSystemWide()
        applyMessagingTimeout(element)
        return element
    }()

    static func applyMessagingTimeout(_ element: AXUIElement, seconds: Float = defaultMessagingTimeoutSeconds) {
        AXUIElementSetMessagingTimeout(element, seconds)
    }

    /// Reads multiple AX attributes in a single Mach IPC round-trip.
    static func copyMultipleAttributes(
        _ attributes: [String],
        from element: AXUIElement
    ) -> [String: AnyObject] {
        guard !attributes.isEmpty else { return [:] }
        return copyMultipleAttributes(cfAttributes: attributes as CFArray, keys: attributes, from: element)
    }

    /// Reads multiple AX attributes using a pre-bridged `CFArray` to avoid per-call Swift->CF bridging.
    static func copyMultipleAttributes(
        cfAttributes: CFArray,
        keys: [String],
        from element: AXUIElement
    ) -> [String: AnyObject] {
        guard !keys.isEmpty else { return [:] }
        var rawValues: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            element,
            cfAttributes,
            [],
            &rawValues
        )
        guard status == .success, let cfArray = rawValues as? [AnyObject] else {
            return [:]
        }

        var result: [String: AnyObject] = [:]
        result.reserveCapacity(keys.count)
        let count = min(keys.count, cfArray.count)
        for index in 0..<count {
            let value = cfArray[index]
            // AXUIElementCopyMultipleAttributeValues fills missing/error slots with AXValue(.axError).
            if CFGetTypeID(value) == AXValueGetTypeID() {
                let axValue = unsafeBitCast(value, to: AXValue.self)
                if AXValueGetType(axValue) == .axError {
                    continue
                }
            }
            result[keys[index]] = value
        }
        return result
    }

    static func stringValue(from raw: AnyObject?) -> String? {
        raw as? String
    }

    static func boolValue(from raw: AnyObject?) -> Bool? {
        if let boolValue = raw as? Bool {
            return boolValue
        }
        if let numberValue = raw as? NSNumber {
            return numberValue.boolValue
        }
        return nil
    }

    static func stringLikeValue(from raw: AnyObject?) -> String? {
        if let stringValue = raw as? String {
            return stringValue
        }
        if let attributedValue = raw as? NSAttributedString {
            return attributedValue.string
        }
        if let numberValue = raw as? NSNumber {
            return numberValue.stringValue
        }
        return nil
    }

    static func rangeValue(from raw: AnyObject?) -> NSRange? {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = unsafeBitCast(raw, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &range), range.location >= 0, range.length >= 0 else {
            return nil
        }
        return NSRange(location: range.location, length: range.length)
    }

    static func copyStringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return nil }
        return value as? String
    }

    static func copyBoolAttribute(_ attribute: String, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return nil }
        return boolValue(from: value)
    }

    static func isAttributeSettable(_ attribute: String, on element: AXUIElement) -> Bool? {
        var isSettable = DarwinBoolean(false)
        let status = AXUIElementIsAttributeSettable(element, attribute as CFString, &isSettable)
        guard status == .success else { return nil }
        return isSettable.boolValue
    }

    static func copyStringLikeAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success, let value else { return nil }
        return stringLikeValue(from: value)
    }

    static func copyRawAttributeValue(_ attribute: String, from element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success, let value else { return nil }
        return value
    }

    static func copyElementAttribute(_ attribute: String, from element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success, let value else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    static func copyElementArrayAttribute(_ attribute: String, from element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success, let value, let values = value as? [Any] else {
            return nil
        }

        let elements = values.compactMap { item -> AXUIElement? in
            let raw = item as AnyObject
            guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            return unsafeBitCast(raw, to: AXUIElement.self)
        }
        return elements.isEmpty ? nil : elements
    }

    static func copyBounds(for range: NSRange, from element: AXUIElement) -> CGRect? {
        guard range.location >= 0, range.length > 0 else {
            return nil
        }

        var cfRange = CFRange(location: range.location, length: range.length)
        guard let parameter = AXValueCreate(.cfRange, &cfRange) else {
            return nil
        }

        var value: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            parameter,
            &value
        )
        guard status == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }

        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgRect else {
            return nil
        }

        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect), !rect.isEmpty else {
            return nil
        }

        return rect
    }
}
