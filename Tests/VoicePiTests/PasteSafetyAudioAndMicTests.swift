import Foundation
import Testing
@testable import VoicePi

struct PasteSafetyAudioAndMicTests {
    // MARK: - Paste Safety & App Switch / Secure Input Guard

    @Test
    func transcriptDeliveryRoutesToFallbackWhenSecureInputIsActive() {
        #expect(
            TranscriptDelivery.route(
                for: "hello world",
                targetInspection: .editable,
                isSecureEventInputEnabled: true,
                expectedApplicationPID: 100,
                currentApplicationPID: 100
            ) == .fallbackPanel
        )
    }

    @Test
    func transcriptDeliveryRoutesToFallbackWhenFrontmostAppChangedDuringDictation() {
        #expect(
            TranscriptDelivery.route(
                for: "hello world",
                targetInspection: .editable,
                isSecureEventInputEnabled: false,
                expectedApplicationPID: 100,
                currentApplicationPID: 200
            ) == .fallbackPanel
        )
    }

    @Test
    func transcriptDeliveryInjectsWhenEditableSameAppAndNotSecureInput() {
        #expect(
            TranscriptDelivery.route(
                for: "hello world",
                targetInspection: .editable,
                isSecureEventInputEnabled: false,
                expectedApplicationPID: 100,
                currentApplicationPID: 100
            ) == .injectableTarget
        )
    }

    @Test
    func returnAfterPasteOnlyFiresWhenEnabledSameAppAndNotSecureInput() {
        #expect(
            TextInjector.shouldPostReturnKey(
                pressReturnAfterPaste: true,
                expectedApplicationPID: 100,
                currentApplicationPID: 100,
                isSecureEventInputEnabled: false
            )
        )
        #expect(
            TextInjector.shouldPostReturnKey(
                pressReturnAfterPaste: false,
                expectedApplicationPID: 100,
                currentApplicationPID: 100,
                isSecureEventInputEnabled: false
            ) == false
        )
        #expect(
            TextInjector.shouldPostReturnKey(
                pressReturnAfterPaste: true,
                expectedApplicationPID: 100,
                currentApplicationPID: 200,
                isSecureEventInputEnabled: false
            ) == false
        )
        #expect(
            TextInjector.shouldPostReturnKey(
                pressReturnAfterPaste: true,
                expectedApplicationPID: 100,
                currentApplicationPID: 100,
                isSecureEventInputEnabled: true
            ) == false
        )
    }

    // MARK: - CoreAudio Microphone Selection Resolution

    @Test
    func microphoneSelectionResolvesSystemDefaultConnectedAndDisconnectedDevices() {
        let builtIn = AudioInputDevice(id: 1, uid: "uid-builtin", name: "MacBook Pro Microphone")
        let usb = AudioInputDevice(id: 2, uid: "uid-usb", name: "Shure MV7")

        let defaultSelection = AudioInputDevices.resolveSelection(
            preferredUID: nil,
            preferredName: nil,
            availableDevices: [builtIn, usb],
            defaultInputName: "MacBook Pro Microphone"
        )
        #expect(defaultSelection.activeDevice == nil)
        #expect(defaultSelection.isSelectedDeviceDisconnected == false)
        #expect(defaultSelection.displayLabel == "System Default (MacBook Pro Microphone)")

        let connectedSelection = AudioInputDevices.resolveSelection(
            preferredUID: "uid-usb",
            preferredName: "Shure MV7",
            availableDevices: [builtIn, usb],
            defaultInputName: "MacBook Pro Microphone"
        )
        #expect(connectedSelection.activeDevice == usb)
        #expect(connectedSelection.isSelectedDeviceDisconnected == false)
        #expect(connectedSelection.displayLabel == "Shure MV7")

        let unpluggedSelection = AudioInputDevices.resolveSelection(
            preferredUID: "uid-airpods",
            preferredName: "AirPods Pro",
            availableDevices: [builtIn, usb],
            defaultInputName: "MacBook Pro Microphone"
        )
        #expect(unpluggedSelection.activeDevice == nil)
        #expect(unpluggedSelection.isSelectedDeviceDisconnected == true)
        #expect(unpluggedSelection.displayLabel == "AirPods Pro (not connected)")
    }

    // MARK: - System Audio Muter Element Selection

    @Test
    func systemAudioMuterPrefersMainElementAndSkipsAlreadyMutedOutputs() {
        let mainUnmuted = SystemAudioMuter.elementsToMute(elementStates: [
            (element: 0, isSettable: true, isAlreadyMuted: false),
            (element: 1, isSettable: true, isAlreadyMuted: false),
            (element: 2, isSettable: true, isAlreadyMuted: false)
        ])
        #expect(mainUnmuted == [0])

        let mainAlreadyMuted = SystemAudioMuter.elementsToMute(elementStates: [
            (element: 0, isSettable: true, isAlreadyMuted: true),
            (element: 1, isSettable: true, isAlreadyMuted: false)
        ])
        #expect(mainAlreadyMuted.isEmpty)

        let perChannelFallback = SystemAudioMuter.elementsToMute(elementStates: [
            (element: 0, isSettable: false, isAlreadyMuted: false),
            (element: 1, isSettable: true, isAlreadyMuted: false),
            (element: 2, isSettable: true, isAlreadyMuted: false)
        ])
        #expect(perChannelFallback == [1, 2])
    }
}
