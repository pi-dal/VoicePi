import AVFoundation
import CoreAudio
import Foundation

struct AudioInputDevice: Equatable, Identifiable, Sendable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

struct ResolvedMicrophoneSelection: Equatable, Sendable {
    let activeDevice: AudioInputDevice?
    let displayLabel: String
    let isSelectedDeviceDisconnected: Bool
}

enum AudioInputDevices {
    static let didChangeNotification = Notification.Name("VoicePiAudioInputDevicesDidChange")

    nonisolated(unsafe) private static var isObserving = false

    static func resolveSelection(
        preferredUID: String?,
        preferredName: String?,
        availableDevices: [AudioInputDevice],
        defaultInputName: String?
    ) -> ResolvedMicrophoneSelection {
        let trimmedUID = preferredUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedUID.isEmpty {
            let label = (defaultInputName?.isEmpty == false)
                ? "System Default (\(defaultInputName!))"
                : "System Default"
            return ResolvedMicrophoneSelection(
                activeDevice: nil,
                displayLabel: label,
                isSelectedDeviceDisconnected: false
            )
        }

        if let matched = availableDevices.first(where: { $0.uid == trimmedUID }) {
            return ResolvedMicrophoneSelection(
                activeDevice: matched,
                displayLabel: matched.name,
                isSelectedDeviceDisconnected: false
            )
        }

        let fallbackName = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let labelName = (fallbackName?.isEmpty == false) ? fallbackName! : "Saved Microphone"
        return ResolvedMicrophoneSelection(
            activeDevice: nil,
            displayLabel: "\(labelName) (not connected)",
            isSelectedDeviceDisconnected: true
        )
    }

    static func availableInputDevices() -> [AudioInputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        ) == noErr, size > 0 else {
            return []
        }

        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &ids
        ) == noErr else {
            return []
        }

        return ids.compactMap { id in
            guard !isHidden(id),
                  inputChannelCount(id) > 0,
                  let uid = copyStringProperty(id, selector: kAudioDevicePropertyDeviceUID),
                  let name = copyStringProperty(id, selector: kAudioObjectPropertyName)
            else {
                return nil
            }
            return AudioInputDevice(id: id, uid: uid, name: name)
        }
    }

    static func device(uid: String) -> AudioInputDevice? {
        availableInputDevices().first { $0.uid == uid }
    }

    static func defaultInputDeviceName() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        ) == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return nil
        }
        return copyStringProperty(deviceID, selector: kAudioObjectPropertyName)
    }

    /// Sets a CoreAudio input device on `engine.inputNode.audioUnit` before querying its bus format.
    /// Returns `true` when applied cleanly, or `false` if the device could not be bound.
    static func applyInputDevice(_ deviceID: AudioDeviceID, to engine: AVAudioEngine) -> Bool {
        guard let audioUnit = engine.inputNode.audioUnit else {
            return false
        }
        var mutableID = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        return status == noErr
    }

    @MainActor
    static func startObservingChanges() {
        guard !isObserving else { return }
        isObserving = true

        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                DispatchQueue.main
            ) { _, _ in
                NotificationCenter.default.post(name: didChangeNotification, object: nil)
            }
        }
    }

    private static func isHidden(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIsHidden,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var hidden: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &hidden) == noErr else {
            return false
        }
        return hidden != 0
    }

    private static func inputChannelCount(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else {
            return 0
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(
            raw.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func copyStringProperty(
        _ id: AudioObjectID,
        selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let value
        else {
            return nil
        }
        return value.takeRetainedValue() as String
    }
}
