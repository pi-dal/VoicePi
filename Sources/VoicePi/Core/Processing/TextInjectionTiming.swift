import Foundation

extension Duration {
    @inline(__always)
    var wholeMilliseconds: Int {
        if _high == 0 {
            return Int(_low / 1_000_000_000_000_000)
        }
        let components = components
        let secondsMilliseconds = components.seconds * 1_000
        let attosecondsMilliseconds = components.attoseconds / 1_000_000_000_000_000
        return Int(secondsMilliseconds + attosecondsMilliseconds)
    }
}

struct TextInjectionTiming: Equatable {
    let inputSourceSwitchSettleDelay: Duration
    let clipboardSettleDelay: Duration
    let keyPressInterval: Duration
    let postPasteSettleDelay: Duration
    let clipboardRestoreDelay: Duration
    let restoreInputSourceSettleDelay: Duration
    let baseBlockingLatencyMilliseconds: Int
    let inputSourceSwitchLatencyMilliseconds: Int

    init(
        inputSourceSwitchSettleDelay: Duration,
        clipboardSettleDelay: Duration,
        keyPressInterval: Duration,
        postPasteSettleDelay: Duration,
        clipboardRestoreDelay: Duration,
        restoreInputSourceSettleDelay: Duration
    ) {
        self.inputSourceSwitchSettleDelay = inputSourceSwitchSettleDelay
        self.clipboardSettleDelay = clipboardSettleDelay
        self.keyPressInterval = keyPressInterval
        self.postPasteSettleDelay = postPasteSettleDelay
        self.clipboardRestoreDelay = clipboardRestoreDelay
        self.restoreInputSourceSettleDelay = restoreInputSourceSettleDelay
        self.baseBlockingLatencyMilliseconds =
            clipboardSettleDelay.wholeMilliseconds
            + keyPressInterval.wholeMilliseconds
            + postPasteSettleDelay.wholeMilliseconds
        self.inputSourceSwitchLatencyMilliseconds =
            inputSourceSwitchSettleDelay.wholeMilliseconds
            + restoreInputSourceSettleDelay.wholeMilliseconds
    }

    static let `default` = TextInjectionTiming(
        // Keep the injection path responsive without collapsing the short waits
        // that certain web and IME-backed inputs need to observe clipboard and key events.
        // We keep the blocking portion modest, but leave the clipboard intact for much
        // longer so slower targets can still read the injected payload after Cmd+V lands.
        inputSourceSwitchSettleDelay: .milliseconds(60),
        clipboardSettleDelay: .milliseconds(50),
        keyPressInterval: .milliseconds(20),
        postPasteSettleDelay: .milliseconds(100),
        clipboardRestoreDelay: .milliseconds(1_500),
        restoreInputSourceSettleDelay: .milliseconds(40)
    )
}

struct TextInjectionExecutionPlan: Equatable {
    let needsInputSourceSwitch: Bool
    let timing: TextInjectionTiming

    @inline(__always)
    static func make(
        needsInputSourceSwitch: Bool,
        timing: TextInjectionTiming = .default
    ) -> TextInjectionExecutionPlan {
        TextInjectionExecutionPlan(
            needsInputSourceSwitch: needsInputSourceSwitch,
            timing: timing
        )
    }

    @inline(__always)
    var blockingLatencyMilliseconds: Int {
        timing.baseBlockingLatencyMilliseconds
            + (needsInputSourceSwitch ? timing.inputSourceSwitchLatencyMilliseconds : 0)
    }
}
