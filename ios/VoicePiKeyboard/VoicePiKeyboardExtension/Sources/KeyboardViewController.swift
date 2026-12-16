import SwiftUI
import UIKit

/// Principal `UIInputViewController` for `VoicePiKeyboardExtension`.
///
/// Hosts `KeyboardRootView` inside a single zero-double-chin frame (~278pt base height,
/// expanding smoothly to ~298pt while the 20pt Chinese Pinyin syllable strip is visible).
/// Strictly zero audio hardware APIs and zero direct `UIApplication` references.
@MainActor
final class KeyboardViewController: UIInputViewController {

    // MARK: - Geometry Constants

    /// Exact content height: 1pt top hairline + 49pt top bar + 230pt 4-row grid = 280pt
    /// (preserves Row 4 bottom keycap shadow without clipping; zero Face ID double chin).
    static let baseExtensionHeight: CGFloat = 280
    static let pinyinStripExtraHeight: CGFloat = 20

    // MARK: - Owned Components

    private let bridge = KeyboardSessionBridge()
    private var hostingController: UIHostingController<KeyboardRootView>?
    private var heightConstraint: NSLayoutConstraint?

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = VoicePiTheme.UIColors.kbBg
        inputView?.allowsSelfSizing = true
        configureBridgeCallbacks()
        installSwiftUIRoot()
        syncEnvironmentState()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncEnvironmentState()
        bridge.startMonitoring()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        bridge.stopMonitoring()
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        syncEnvironmentState()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        syncEnvironmentState()
    }

    // MARK: - Setup

    private func installSwiftUIRoot() {
        let rootView = KeyboardRootView(bridge: bridge)
        let host = UIHostingController(rootView: rootView)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        host.sizingOptions = []

        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let dynamicHeight = view.heightAnchor.constraint(equalToConstant: Self.baseExtensionHeight)
        dynamicHeight.priority = UILayoutPriority(999)
        heightConstraint = dynamicHeight

        NSLayoutConstraint.activate([
            dynamicHeight,
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        hostingController = host
    }

    private func configureBridgeCallbacks() {
        bridge.onInsertText = { [weak self] text in
            self?.textDocumentProxy.insertText(text)
        }

        bridge.onDeleteBackward = { [weak self] count in
            guard let proxy = self?.textDocumentProxy, count > 0 else { return }
            for _ in 0..<count {
                proxy.deleteBackward()
            }
        }

        bridge.onAdvanceInputMode = { [weak self] in
            self?.advanceToNextInputMode()
        }

        bridge.onAttachInputModeListTarget = { [weak self] button in
            guard let self else { return }
            button.addTarget(
                self,
                action: #selector(UIInputViewController.handleInputModeList(from:with:)),
                for: .allTouchEvents
            )
        }

        bridge.onOpenHostApp = { [weak self] url in
            self?.openHostApp(url: url) ?? false
        }

        bridge.onHeightNeedsUpdate = { [weak self] showsPinyinStrip in
            self?.updatePreferredHeight(showsPinyinStrip: showsPinyinStrip)
        }

        bridge.documentContextBeforeInput = { [weak self] in
            self?.textDocumentProxy.documentContextBeforeInput
        }
    }

    private func syncEnvironmentState() {
        bridge.hasFullAccess = hasFullAccess
        bridge.needsInputModeSwitchKey = needsInputModeSwitchKey
        let returnType = textDocumentProxy.returnKeyType ?? .default
        bridge.handleHostTextContextChanged(returnKeyType: returnType)
    }

    private func updatePreferredHeight(showsPinyinStrip: Bool) {
        let targetHeight = Self.baseExtensionHeight
            + (showsPinyinStrip ? Self.pinyinStripExtraHeight : 0)
        guard heightConstraint?.constant != targetHeight else { return }
        heightConstraint?.constant = targetHeight
        view.setNeedsLayout()
    }

    // MARK: - Cold-Start Responder Chain Helper

    /// Isolated responder-chain URL handoff for cold-starting the VoicePi host app
    /// (`voicepi://session/start`) without referencing `UIApplication` directly under
    /// `APPLICATION_EXTENSION_API_ONLY = YES`.
    @discardableResult
    private func openHostApp(url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        typealias OpenURLIMP = @convention(c) (
            AnyObject,
            Selector,
            NSURL,
            NSDictionary,
            (@convention(block) (Bool) -> Void)?
        ) -> Void

        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector),
               let method = current.method(for: selector) {
                let openFunction = unsafeBitCast(method, to: OpenURLIMP.self)
                openFunction(current, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }
}
