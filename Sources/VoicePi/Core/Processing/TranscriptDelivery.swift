import Foundation

enum EditableTextTargetInspection: Equatable {
    case editable
    case notEditable
    case unavailable
}

enum TranscriptDelivery {
    enum Route: Equatable {
        case emptyResult
        case injectableTarget
        case fallbackPanel
    }

    static func route(
        for text: String,
        targetInspection: EditableTextTargetInspection
    ) -> Route {
        route(
            for: text,
            targetInspection: targetInspection,
            isSecureEventInputEnabled: false,
            expectedApplicationPID: nil,
            currentApplicationPID: nil
        )
    }

    static func route(
        for text: String,
        targetInspection: EditableTextTargetInspection,
        isSecureEventInputEnabled: Bool,
        expectedApplicationPID: pid_t?,
        currentApplicationPID: pid_t?
    ) -> Route {
        guard hasNonWhitespace(text) else {
            return .emptyResult
        }

        if isSecureEventInputEnabled {
            return .fallbackPanel
        }

        if let expectedApplicationPID,
           let currentApplicationPID,
           expectedApplicationPID != currentApplicationPID {
            return .fallbackPanel
        }

        switch targetInspection {
        case .editable:
            return .injectableTarget
        case .notEditable, .unavailable:
            return .fallbackPanel
        }
    }

    private static func hasNonWhitespace(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        var copy = text
        let asciiCheck: Bool? = copy.withUTF8 { buf in
            guard let base = buf.baseAddress else { return false }
            let count = buf.count
            var i = 0
            while i < count {
                let b = base[i]
                if b >= 0x80 { return nil }
                if !DictionaryScalarClassifier.isASCIIWhitespace(b) { return true }
                i += 1
            }
            return false
        }
        if let asciiCheck { return asciiCheck }
        for scalar in text.unicodeScalars where !DictionaryScalarClassifier.isWhitespaceOrNewline(scalar) {
            return true
        }
        return false
    }
}
