import AppKit
import ApplicationServices
import Foundation

struct EditableTextTargetInspector: EditableTextTargetInspecting {
    private static let classificationAttributes: [String] = [
        kAXRoleAttribute as String,
        "AXEditable"
    ]
    nonisolated(unsafe) private static let classificationCFAttributes: CFArray = classificationAttributes as CFArray

    private static let identityAttributes: [String] = [
        kAXRoleAttribute as String,
        "AXEditable",
        "AXIdentifier",
        "AXDOMIdentifier",
        kAXSubroleAttribute as String
    ]
    nonisolated(unsafe) private static let identityCFAttributes: CFArray = identityAttributes as CFArray

    private static let restoreIdentityAttributes: [String] = [
        kAXRoleAttribute as String,
        "AXIdentifier",
        "AXDOMIdentifier",
        kAXSubroleAttribute as String
    ]
    nonisolated(unsafe) private static let restoreIdentityCFAttributes: CFArray = restoreIdentityAttributes as CFArray

    private static let selectionBatchAttributes: [String] = [
        kAXRoleAttribute as String,
        "AXEditable",
        kAXSelectedTextRangeAttribute as String,
        kAXSelectedTextAttribute as String,
        "AXIdentifier",
        "AXDOMIdentifier",
        kAXSubroleAttribute as String
    ]
    nonisolated(unsafe) private static let selectionBatchCFAttributes: CFArray = selectionBatchAttributes as CFArray

    private static let snapshotBatchAttributes: [String] = [
        kAXRoleAttribute as String,
        "AXEditable",
        kAXValueAttribute as String,
        kAXSelectedTextRangeAttribute as String,
        kAXSelectedTextAttribute as String,
        "AXIdentifier",
        "AXDOMIdentifier",
        kAXSubroleAttribute as String
    ]
    nonisolated(unsafe) private static let snapshotBatchCFAttributes: CFArray = snapshotBatchAttributes as CFArray

    private static let ancestorSelectionAttributes: [String] = [
        "AXSelectedTextMarkerRange",
        "AXSelectedChildren",
        kAXParentAttribute as String
    ]
    nonisolated(unsafe) private static let ancestorSelectionCFAttributes: CFArray = ancestorSelectionAttributes as CFArray

    private static let fragmentAttributes: [String] = [
        kAXSelectedTextAttribute as String,
        kAXValueAttribute as String,
        kAXTitleAttribute as String
    ]
    nonisolated(unsafe) private static let fragmentCFAttributes: CFArray = fragmentAttributes as CFArray

    private static let nonEditableLeafRoles: Set<String> = [
        kAXButtonRole as String,
        kAXImageRole as String,
        kAXStaticTextRole as String,
        kAXToolbarRole as String,
        kAXMenuBarRole as String,
        kAXScrollBarRole as String,
        kAXCheckBoxRole as String,
        kAXRadioButtonRole as String,
        kAXSliderRole as String,
        kAXProgressIndicatorRole as String
    ]

    func inspectCurrentTarget() -> EditableTextTargetInspection {
        guard let focusedElement = focusedElement() else {
            return .unavailable
        }
        AXUIElementReader.applyMessagingTimeout(focusedElement)
        let attrs = AXUIElementReader.copyMultipleAttributes(
            cfAttributes: Self.classificationCFAttributes,
            keys: Self.classificationAttributes,
            from: focusedElement
        )
        let role = AXUIElementReader.stringValue(from: attrs[kAXRoleAttribute as String])
        let editableAttribute = AXUIElementReader.boolValue(from: attrs["AXEditable"])
        return classifyFocusedElement(focusedElement, role: role, editableAttribute: editableAttribute)
    }

    func currentSnapshot() -> EditableTextTargetSnapshot {
        currentSnapshot(scope: .full)
    }

    func currentSnapshot(includeSelectionBounds: Bool) -> EditableTextTargetSnapshot {
        currentSnapshot(scope: includeSelectionBounds ? .full : .withoutBounds)
    }

    func currentSnapshot(scope: EditableTextTargetSnapshotScope) -> EditableTextTargetSnapshot {
        guard let focusedElement = focusedElement() else {
            return EditableTextTargetSnapshot(
                inspection: .unavailable,
                targetIdentifier: nil,
                textValue: nil,
                selectedText: nil,
                selectedTextRange: nil,
                selectedTextBoundsInScreen: nil,
                canSetSelectedTextRange: false
            )
        }

        AXUIElementReader.applyMessagingTimeout(focusedElement)

        let wantsTextValue = scope.contains(.textValue)
        let wantsSelection = scope.contains(.selectedText) || scope.contains(.selectionBounds)

        let attrs: [String: AnyObject]
        if wantsTextValue {
            attrs = AXUIElementReader.copyMultipleAttributes(
                cfAttributes: Self.snapshotBatchCFAttributes,
                keys: Self.snapshotBatchAttributes,
                from: focusedElement
            )
        } else if wantsSelection {
            attrs = AXUIElementReader.copyMultipleAttributes(
                cfAttributes: Self.selectionBatchCFAttributes,
                keys: Self.selectionBatchAttributes,
                from: focusedElement
            )
        } else {
            attrs = AXUIElementReader.copyMultipleAttributes(
                cfAttributes: Self.identityCFAttributes,
                keys: Self.identityAttributes,
                from: focusedElement
            )
        }

        let role = AXUIElementReader.stringValue(from: attrs[kAXRoleAttribute as String])
        let editableAttribute = AXUIElementReader.boolValue(from: attrs["AXEditable"])
        let inspection = classifyFocusedElement(focusedElement, role: role, editableAttribute: editableAttribute)

        let selectedTextRangeSettable: Bool?
        if scope.contains(.settableSelectedTextRange) {
            selectedTextRangeSettable = AXUIElementReader.isAttributeSettable(
                kAXSelectedTextRangeAttribute as String,
                on: focusedElement
            )
        } else {
            selectedTextRangeSettable = nil
        }

        let targetIdentifier = buildTargetIdentifier(
            for: focusedElement,
            role: role,
            explicitIdentifier: AXUIElementReader.stringValue(from: attrs["AXIdentifier"])
                ?? AXUIElementReader.stringValue(from: attrs["AXDOMIdentifier"]),
            subrole: AXUIElementReader.stringValue(from: attrs[kAXSubroleAttribute as String])
        )

        let textValue = wantsTextValue
            ? AXUIElementReader.stringLikeValue(from: attrs[kAXValueAttribute as String])
            : nil
        let selectedTextRange = wantsSelection
            ? AXUIElementReader.rangeValue(from: attrs[kAXSelectedTextRangeAttribute as String])
            : nil

        let selectedText: String?
        if wantsSelection {
            let selectedTextFromAttribute = AXUIElementReader.stringLikeValue(from: attrs[kAXSelectedTextAttribute as String])
            if let selectedTextFromAttribute, !selectedTextFromAttribute.isEmpty {
                selectedText = selectedTextFromAttribute
            } else if let selectedTextRange, selectedTextRange.length == 0 {
                // Caret with empty selection — skip document copies and ancestor walks.
                selectedText = nil
            } else if !wantsTextValue, let selectedTextRange, selectedTextRange.length > 0,
                      let parameterizedSelection = copyStringForRange(selectedTextRange, from: focusedElement),
                      !parameterizedSelection.isEmpty {
                selectedText = parameterizedSelection
            } else {
                let effectiveTextValue = textValue ?? (
                    (!wantsTextValue && selectedTextRange != nil && (selectedTextRange?.length ?? 0) > 0)
                        ? AXUIElementReader.copyStringLikeAttribute(kAXValueAttribute as String, from: focusedElement)
                        : nil
                )
                selectedText = resolveSelectedTextWithBatchedAncestors(
                    element: focusedElement,
                    textValue: effectiveTextValue,
                    range: selectedTextRange,
                    preferredSelectedText: selectedTextFromAttribute
                )
            }
        } else {
            selectedText = nil
        }

        let selectedTextBoundsInScreen: CGRect?
        if scope.contains(.selectionBounds), let selectedTextRange, selectedTextRange.length > 0 {
            selectedTextBoundsInScreen = AXUIElementReader.copyBounds(for: selectedTextRange, from: focusedElement)
        } else {
            selectedTextBoundsInScreen = nil
        }

        return EditableTextTargetSnapshot(
            inspection: inspection,
            targetIdentifier: targetIdentifier,
            textValue: textValue,
            selectedText: selectedText,
            selectedTextRange: selectedTextRange,
            selectedTextBoundsInScreen: selectedTextBoundsInScreen,
            canSetSelectedTextRange: selectedTextRangeSettable == true
        )
    }

    private func classifyFocusedElement(
        _ element: AXUIElement,
        role: String?,
        editableAttribute: Bool?
    ) -> EditableTextTargetInspection {
        // Short-circuit `AXUIElementIsAttributeSettable(kAXValueAttribute)` when role/AXEditable already confirms `.editable`.
        if editableAttribute == true {
            return .editable
        }
        if let role, EditableTextTargetClassifier.editableRoles.contains(role), editableAttribute != false {
            return .editable
        }
        let valueAttributeSettable = AXUIElementReader.isAttributeSettable(kAXValueAttribute, on: element)
        return EditableTextTargetClassifier.classify(
            role: role,
            editableAttribute: editableAttribute,
            valueAttributeSettable: valueAttributeSettable
        )
    }

    static func resolveSelectedText(
        textValue: String?,
        range: NSRange?,
        preferredSelectedText: String?,
        fallbackRangeStrings: () -> [String],
        fallbackMarkerText: () -> String?,
        fallbackChildrenText: () -> [String]
    ) -> String? {
        if let preferredSelectedText, !preferredSelectedText.isEmpty {
            return preferredSelectedText
        }

        if let textValue, let range, range.location >= 0 {
            if range.length == 0 {
                // Native text element explicitly reported a caret with no selection — skip expensive ancestor walks!
                return nil
            }
            let nsText = textValue as NSString
            if range.location <= nsText.length, range.location + range.length <= nsText.length {
                return nsText.substring(with: range)
            }
        }

        if let fromRanges = joinedSelectedChildrenText(fallbackRangeStrings()) {
            return fromRanges
        }
        if let fromMarker = normalizedFallbackFragment(fallbackMarkerText()) {
            return fromMarker
        }
        return joinedSelectedChildrenText(fallbackChildrenText())
    }

    static func selectedTextFromValue(
        _ textValue: String?,
        range: NSRange?,
        preferredSelectedText: String? = nil,
        selectedTextRangeStrings: [String] = [],
        selectedChildrenText: [String] = [],
        selectedTextMarkerRangeText: String? = nil
    ) -> String? {
        if let preferredSelectedText, !preferredSelectedText.isEmpty {
            return preferredSelectedText
        }
        if let textValue, let range, range.location >= 0, range.length > 0 {
            let nsText = textValue as NSString
            if range.location <= nsText.length, range.location + range.length <= nsText.length {
                return nsText.substring(with: range)
            }
        }
        if let selectedTextFromRanges = joinedSelectedChildrenText(selectedTextRangeStrings) {
            return selectedTextFromRanges
        }
        if let marker = normalizedFallbackFragment(selectedTextMarkerRangeText) {
            return marker
        }
        return joinedSelectedChildrenText(selectedChildrenText)
    }

    private static func normalizedFallbackFragment(_ fragment: String?) -> String? {
        let trimmed = fragment?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func joinedSelectedChildrenText(_ fragments: [String]) -> String? {
        let cleanedFragments = fragments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanedFragments.isEmpty else { return nil }
        return cleanedFragments.joined(separator: "\n")
    }

    func restoreSelectionRange(targetIdentifier: String?, range: NSRange) -> Bool {
        guard let focusedElement = focusedElement() else { return false }
        AXUIElementReader.applyMessagingTimeout(focusedElement)

        let attrs = AXUIElementReader.copyMultipleAttributes(
            cfAttributes: Self.restoreIdentityCFAttributes,
            keys: Self.restoreIdentityAttributes,
            from: focusedElement
        )
        let role = AXUIElementReader.stringValue(from: attrs[kAXRoleAttribute as String])
        let currentTargetIdentifier = buildTargetIdentifier(
            for: focusedElement,
            role: role,
            explicitIdentifier: AXUIElementReader.stringValue(from: attrs["AXIdentifier"])
                ?? AXUIElementReader.stringValue(from: attrs["AXDOMIdentifier"]),
            subrole: AXUIElementReader.stringValue(from: attrs[kAXSubroleAttribute as String])
        )
        if let targetIdentifier, currentTargetIdentifier != targetIdentifier {
            return false
        }

        guard range.location >= 0, range.length >= 0 else { return false }
        guard AXUIElementReader.isAttributeSettable(kAXSelectedTextRangeAttribute as String, on: focusedElement) == true else {
            return false
        }

        var cfRange = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }

        let status = AXUIElementSetAttributeValue(
            focusedElement,
            kAXSelectedTextRangeAttribute as CFString,
            value
        )
        return status == .success
    }

    private func focusedElement() -> AXUIElement? {
        let systemWideElement = AXUIElementReader.sharedSystemWideElement
        var focusedElementReference: CFTypeRef?

        let focusStatus = AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElementReference
        )

        if focusStatus == .success,
           let focusedElementReference,
           CFGetTypeID(focusedElementReference) == AXUIElementGetTypeID() {
            return unsafeBitCast(focusedElementReference, to: AXUIElement.self)
        }

        return fallbackFocusedElementFromFrontmostWindow()
    }

    private func fallbackFocusedElementFromFrontmostWindow() -> AXUIElement? {
        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication else {
            return nil
        }

        let applicationElement = AXUIElementCreateApplication(frontmostApplication.processIdentifier)
        AXUIElementReader.applyMessagingTimeout(applicationElement)
        guard let windowElement =
            AXUIElementReader.copyElementAttribute(kAXFocusedWindowAttribute as String, from: applicationElement)
            ?? AXUIElementReader.copyElementAttribute(kAXMainWindowAttribute as String, from: applicationElement)
        else {
            return nil
        }

        return bestWritableDescendant(from: windowElement)
    }

    private func bestWritableDescendant(from rootElement: AXUIElement) -> AXUIElement? {
        let maxVisitedElements = 128
        let deadline = ProcessInfo.processInfo.systemUptime + 0.05
        var visitedCount = 0
        var queue: [(element: AXUIElement, depth: Int)] = [(rootElement, 0)]
        queue.reserveCapacity(maxVisitedElements)
        var headIndex = 0
        var bestMatch: (element: AXUIElement, candidate: EditableTextTargetFallbackCandidate)?

        while headIndex < queue.count, visitedCount < maxVisitedElements {
            if visitedCount > 0 && (visitedCount & 15) == 0 && ProcessInfo.processInfo.systemUptime >= deadline {
                break
            }

            let (element, depth) = queue[headIndex]
            headIndex += 1
            visitedCount += 1

            let attrs = AXUIElementReader.copyMultipleAttributes(
                cfAttributes: Self.classificationCFAttributes,
                keys: Self.classificationAttributes,
                from: element
            )
            let role = AXUIElementReader.stringValue(from: attrs[kAXRoleAttribute as String])
            let editableAttribute = AXUIElementReader.boolValue(from: attrs["AXEditable"])
            let skipSettableProbes = editableAttribute == false
                || (editableAttribute != true && role.map { Self.nonEditableLeafRoles.contains($0) } == true)
            let candidate = EditableTextTargetFallbackCandidate(
                role: role,
                editableAttribute: editableAttribute,
                valueAttributeSettable: skipSettableProbes
                    ? false
                    : AXUIElementReader.isAttributeSettable(kAXValueAttribute, on: element),
                selectedTextRangeAttributeSettable: skipSettableProbes
                    ? false
                    : AXUIElementReader.isAttributeSettable(
                        kAXSelectedTextRangeAttribute as String,
                        on: element
                    ),
                depth: depth
            )

            if let resolvedBest = bestMatch?.candidate {
                if EditableTextTargetFallbackResolver.isBetter(candidate, than: resolvedBest) {
                    bestMatch = (element, candidate)
                }
            } else if candidate.valueAttributeSettable == true || candidate.selectedTextRangeAttributeSettable == true {
                bestMatch = (element, candidate)
            }

            // Early exit upon finding an unambiguous writable native text field/area.
            if EditableTextTargetFallbackResolver.isIdealEditableControl(candidate) {
                return element
            }

            let remainingBudget = maxVisitedElements - visitedCount - (queue.count - headIndex)
            if remainingBudget > 0,
               let children = AXUIElementReader.copyElementArrayAttribute(kAXChildrenAttribute as String, from: element) {
                for child in children.prefix(remainingBudget) {
                    queue.append((child, depth + 1))
                }
            }
        }

        return bestMatch?.element
    }

    private func copySelectedTextRangeStrings(from element: AXUIElement) -> [String] {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangesAttribute as CFString, &value)
        guard status == .success, let values = value as? [Any] else { return [] }

        return values.compactMap { item in
            guard CFGetTypeID(item as CFTypeRef) == AXValueGetTypeID() else { return nil }
            let axValue = unsafeBitCast(item as CFTypeRef, to: AXValue.self)
            guard AXValueGetType(axValue) == .cfRange else { return nil }

            var range = CFRange()
            guard AXValueGetValue(axValue, .cfRange, &range), range.location >= 0, range.length > 0 else {
                return nil
            }

            var parameterRange = range
            guard let parameter = AXValueCreate(.cfRange, &parameterRange) else { return nil }

            var stringValue: CFTypeRef?
            let stringStatus = AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                parameter,
                &stringValue
            )
            guard stringStatus == .success, let stringValue else { return nil }
            return AXUIElementReader.stringLikeValue(from: stringValue)
        }
    }

    private func copyStringForRange(_ range: NSRange, from element: AXUIElement) -> String? {
        guard range.location >= 0, range.length > 0 else { return nil }
        var parameterRange = CFRange(location: range.location, length: range.length)
        guard let parameter = AXValueCreate(.cfRange, &parameterRange) else { return nil }
        var stringValue: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            parameter,
            &stringValue
        )
        guard status == .success, let stringValue else { return nil }
        return AXUIElementReader.stringLikeValue(from: stringValue)
    }

    private func resolveSelectedTextWithBatchedAncestors(
        element: AXUIElement,
        textValue: String?,
        range: NSRange?,
        preferredSelectedText: String?
    ) -> String? {
        var cachedChildrenFragments: [String]?
        var didWalkAncestors = false

        func walkAncestorsOnce() -> String? {
            didWalkAncestors = true
            var currentElement: AXUIElement? = element
            var depth = 0
            var firstSelectedChildren: [AXUIElement]?

            while depth <= 6, let resolved = currentElement {
                let attrs = AXUIElementReader.copyMultipleAttributes(
                    cfAttributes: Self.ancestorSelectionCFAttributes,
                    keys: Self.ancestorSelectionAttributes,
                    from: resolved
                )
                if let markerRange = attrs["AXSelectedTextMarkerRange"] {
                    if let text = copyStringForTextMarkerRange(markerRange, from: resolved, attribute: "AXStringForTextMarkerRange")
                        ?? copyStringForTextMarkerRange(markerRange, from: resolved, attribute: "AXAttributedStringForTextMarkerRange"),
                       let normalized = Self.normalizedFallbackFragment(text) {
                        return normalized
                    }
                }
                if firstSelectedChildren == nil, let rawChildren = attrs["AXSelectedChildren"] as? [Any] {
                    let elements = rawChildren.compactMap { item -> AXUIElement? in
                        let raw = item as AnyObject
                        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
                        return unsafeBitCast(raw, to: AXUIElement.self)
                    }
                    if !elements.isEmpty {
                        firstSelectedChildren = elements
                    }
                }
                if let parentRaw = attrs[kAXParentAttribute as String],
                   CFGetTypeID(parentRaw) == AXUIElementGetTypeID() {
                    currentElement = unsafeBitCast(parentRaw, to: AXUIElement.self)
                } else {
                    currentElement = nil
                }
                depth += 1
            }

            if let firstSelectedChildren {
                var visited = 0
                let maxFragmentVisits = 64
                var fragments: [String] = []
                for child in firstSelectedChildren where visited < maxFragmentVisits {
                    collectTextFragments(from: child, depthRemaining: 3, visited: &visited, maxVisits: maxFragmentVisits, into: &fragments)
                }
                cachedChildrenFragments = fragments
            }
            return nil
        }

        return Self.resolveSelectedText(
            textValue: textValue,
            range: range,
            preferredSelectedText: preferredSelectedText,
            fallbackRangeStrings: { copySelectedTextRangeStrings(from: element) },
            fallbackMarkerText: { walkAncestorsOnce() },
            fallbackChildrenText: {
                if !didWalkAncestors { _ = walkAncestorsOnce() }
                return cachedChildrenFragments ?? []
            }
        )
    }

    private func copyStringForTextMarkerRange(
        _ markerRange: CFTypeRef,
        from element: AXUIElement,
        attribute: String
    ) -> String? {
        var value: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, markerRange, &value)
        guard status == .success, let value else { return nil }
        return AXUIElementReader.stringLikeValue(from: value)
    }

    private func collectTextFragments(
        from element: AXUIElement,
        depthRemaining: Int,
        visited: inout Int,
        maxVisits: Int,
        into fragments: inout [String]
    ) {
        guard visited < maxVisits else { return }
        visited += 1

        let attrs = AXUIElementReader.copyMultipleAttributes(
            cfAttributes: Self.fragmentCFAttributes,
            keys: Self.fragmentAttributes,
            from: element
        )
        for key in Self.fragmentAttributes {
            if let text = AXUIElementReader.stringLikeValue(from: attrs[key])?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                fragments.append(text)
                return
            }
        }

        guard depthRemaining > 0,
              visited < maxVisits,
              let children = AXUIElementReader.copyElementArrayAttribute(kAXChildrenAttribute as String, from: element)
        else {
            return
        }

        for child in children where visited < maxVisits {
            collectTextFragments(
                from: child,
                depthRemaining: depthRemaining - 1,
                visited: &visited,
                maxVisits: maxVisits,
                into: &fragments
            )
        }
    }

    private func buildTargetIdentifier(
        for element: AXUIElement,
        role: String?,
        explicitIdentifier: String?,
        subrole: String?
    ) -> String? {
        var processID: pid_t = 0
        let processStatus = AXUIElementGetPid(element, &processID)
        let processComponent = processStatus == .success ? String(processID) : "unknown"

        if let explicitIdentifier = explicitIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicitIdentifier.isEmpty {
            return "\(processComponent):\(explicitIdentifier)"
        }

        let roleComponent = role?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
        let subroleComponent = subrole?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let subroleComponent, !subroleComponent.isEmpty {
            return "\(processComponent):\(roleComponent):\(subroleComponent)"
        }
        return "\(processComponent):\(roleComponent)"
    }
}
