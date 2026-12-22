import CoreAudio
import Foundation

/// Temporarily mutes the default macOS output device while recording and restores its prior state
/// when recording finishes or cancels. Never unmutes a device that was already muted by the user.
final class SystemAudioMuter {
    private var mutedDeviceID: AudioDeviceID?
    private var mutedElements: [AudioObjectPropertyElement] = []

    deinit {
        restore()
    }

    static func elementsToMute(
        elementStates: [(element: UInt32, isSettable: Bool, isAlreadyMuted: Bool)]
    ) -> [UInt32] {
        var selected: [UInt32] = []
        for state in elementStates {
            guard state.isSettable else { continue }
            if state.isAlreadyMuted {
                if state.element == kAudioObjectPropertyElementMain {
                    return []
                }
                continue
            }
            selected.append(state.element)
            if state.element == kAudioObjectPropertyElementMain {
                break
            }
        }
        return selected
    }

    func muteIfNeeded() {
        guard mutedDeviceID == nil else { return }
        guard let deviceID = defaultOutputDeviceID() else { return }

        let candidates: [AudioObjectPropertyElement] = [kAudioObjectPropertyElementMain, 1, 2]
        var states: [(element: UInt32, isSettable: Bool, isAlreadyMuted: Bool)] = []

        for element in candidates {
            var address = muteAddress(element: element)
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            var settable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr else {
                continue
            }
            var currentMute: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &currentMute) == noErr else {
                continue
            }
            states.append((element: element, isSettable: settable.boolValue, isAlreadyMuted: currentMute != 0))
        }

        let targetElements = Self.elementsToMute(elementStates: states)
        guard !targetElements.isEmpty else { return }

        var actuallyMuted: [AudioObjectPropertyElement] = []
        var muteOn: UInt32 = 1
        let size = UInt32(MemoryLayout<UInt32>.size)
        for element in targetElements {
            var address = muteAddress(element: element)
            if AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &muteOn) == noErr {
                actuallyMuted.append(element)
            }
        }

        if !actuallyMuted.isEmpty {
            mutedDeviceID = deviceID
            mutedElements = actuallyMuted
        }
    }

    func restore() {
        guard let deviceID = mutedDeviceID else { return }
        let elements = mutedElements
        mutedDeviceID = nil
        mutedElements = []

        var muteOff: UInt32 = 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        for element in elements {
            var address = muteAddress(element: element)
            _ = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &muteOff)
        }
    }

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return nil
        }
        return deviceID
    }

    private func muteAddress(element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
    }
}
