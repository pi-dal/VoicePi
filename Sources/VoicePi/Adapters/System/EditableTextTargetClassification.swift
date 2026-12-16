import ApplicationServices
import Foundation

struct EditableTextTargetSnapshot: Equatable {
    let inspection: EditableTextTargetInspection
    let targetIdentifier: String?
    let textValue: String?
    let selectedText: String?
    let selectedTextRange: NSRange?
    let selectedTextBoundsInScreen: CGRect?
    let canSetSelectedTextRange: Bool

    init(
        inspection: EditableTextTargetInspection,
        targetIdentifier: String?,
        textValue: String?,
        selectedText: String? = nil,
        selectedTextRange: NSRange? = nil,
        selectedTextBoundsInScreen: CGRect? = nil,
        canSetSelectedTextRange: Bool = false
    ) {
        self.inspection = inspection
        self.targetIdentifier = targetIdentifier
        self.textValue = textValue
        self.selectedText = selectedText
        self.selectedTextRange = selectedTextRange
        self.selectedTextBoundsInScreen = selectedTextBoundsInScreen
        self.canSetSelectedTextRange = canSetSelectedTextRange
    }
}

struct EditableTextTargetSnapshotScope: OptionSet, Equatable {
    let rawValue: UInt8

    static let textValue = EditableTextTargetSnapshotScope(rawValue: 1 << 0)
    static let selectedText = EditableTextTargetSnapshotScope(rawValue: 1 << 1)
    static let selectionBounds = EditableTextTargetSnapshotScope(rawValue: 1 << 2)
    static let settableSelectedTextRange = EditableTextTargetSnapshotScope(rawValue: 1 << 3)

    /// Only target editability and identity (zero `kAXValueAttribute` document copies or selection fallback walks).
    static let targetIdentityOnly: EditableTextTargetSnapshotScope = []
    /// Selection capture without unconditionally copying the entire `kAXValueAttribute` document buffer.
    static let selectionCapture: EditableTextTargetSnapshotScope = [.selectedText]
    static let withoutBounds: EditableTextTargetSnapshotScope = [.textValue, .selectedText, .settableSelectedTextRange]
    static let full: EditableTextTargetSnapshotScope = [.textValue, .selectedText, .selectionBounds, .settableSelectedTextRange]
}

protocol EditableTextTargetInspecting {
    func inspectCurrentTarget() -> EditableTextTargetInspection
    func currentSnapshot() -> EditableTextTargetSnapshot
    func currentSnapshot(includeSelectionBounds: Bool) -> EditableTextTargetSnapshot
    func currentSnapshot(scope: EditableTextTargetSnapshotScope) -> EditableTextTargetSnapshot
    func restoreSelectionRange(targetIdentifier: String?, range: NSRange) -> Bool
}

extension EditableTextTargetInspecting {
    func currentSnapshot(includeSelectionBounds _: Bool) -> EditableTextTargetSnapshot {
        currentSnapshot()
    }

    func currentSnapshot(scope: EditableTextTargetSnapshotScope) -> EditableTextTargetSnapshot {
        currentSnapshot(includeSelectionBounds: scope.contains(.selectionBounds))
    }
}

struct EditableTextTargetClassifier {
    static let editableRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
        "AXSearchField"
    ]

    static func classify(
        role: String?,
        editableAttribute: Bool?,
        valueAttributeSettable: Bool?
    ) -> EditableTextTargetInspection {
        if editableAttribute == true {
            return .editable
        }

        if valueAttributeSettable == true {
            return .editable
        }

        if let role, editableRoles.contains(role), editableAttribute != false {
            return .editable
        }

        if role != nil || editableAttribute != nil || valueAttributeSettable != nil {
            return .notEditable
        }

        return .unavailable
    }

    static func isPreferredEditableRole(_ role: String?) -> Bool {
        guard let role else { return false }
        return editableRoles.contains(role)
    }
}

struct EditableTextTargetFallbackCandidate: Equatable {
    let role: String?
    let editableAttribute: Bool?
    let valueAttributeSettable: Bool?
    let selectedTextRangeAttributeSettable: Bool?
    let depth: Int
}

enum EditableTextTargetFallbackResolver {
    static func bestCandidate(
        in candidates: [EditableTextTargetFallbackCandidate]
    ) -> EditableTextTargetFallbackCandidate? {
        candidates.max { lhs, rhs in
            compare(lhs, rhs) == .orderedAscending
        }
    }

    static func isBetter(
        _ candidate: EditableTextTargetFallbackCandidate,
        than incumbent: EditableTextTargetFallbackCandidate
    ) -> Bool {
        compare(incumbent, candidate) == .orderedAscending
    }

    static func isIdealEditableControl(_ candidate: EditableTextTargetFallbackCandidate) -> Bool {
        EditableTextTargetClassifier.isPreferredEditableRole(candidate.role)
            && candidate.editableAttribute == true
            && candidate.valueAttributeSettable == true
            && candidate.selectedTextRangeAttributeSettable == true
    }

    private static func compare(
        _ lhs: EditableTextTargetFallbackCandidate,
        _ rhs: EditableTextTargetFallbackCandidate
    ) -> ComparisonResult {
        let lhsScore = score(for: lhs)
        let rhsScore = score(for: rhs)

        if lhsScore != rhsScore {
            return lhsScore < rhsScore ? .orderedAscending : .orderedDescending
        }

        if lhs.depth != rhs.depth {
            return lhs.depth < rhs.depth ? .orderedAscending : .orderedDescending
        }

        return .orderedSame
    }

    private static func score(for candidate: EditableTextTargetFallbackCandidate) -> Int {
        var score = 0

        let inspection = EditableTextTargetClassifier.classify(
            role: candidate.role,
            editableAttribute: candidate.editableAttribute,
            valueAttributeSettable: candidate.valueAttributeSettable
        )

        switch inspection {
        case .editable:
            score += 1_000
        case .notEditable:
            score += 100
        case .unavailable:
            return 0
        }

        if EditableTextTargetClassifier.isPreferredEditableRole(candidate.role) {
            score += 300
        }
        if candidate.editableAttribute == true {
            score += 250
        }
        if candidate.valueAttributeSettable == true {
            score += 200
        }
        if candidate.selectedTextRangeAttributeSettable == true {
            score += 100
        }

        score += candidate.depth
        return score
    }
}
