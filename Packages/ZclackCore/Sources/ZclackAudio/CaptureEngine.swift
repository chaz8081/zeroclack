@preconcurrency import AVFoundation
import CoreAudio
import Synchronization

/// The parts of `AVAudioEngine` that `MicrophoneSource` uses, so its restart logic can be
/// tested with a fake. `MicrophoneSource` calls these one at a time (never concurrently).
protocol CaptureEngine: AnyObject, Sendable {
    /// The input's current format. A sample rate or channel count of 0 means no input device.
    var inputFormat: AVAudioFormat { get }
    var isRunning: Bool { get }
    /// True when the default input device is Bluetooth (or Bluetooth LE), or can't be read.
    var inputMayBeBluetooth: Bool { get }
    /// `block` runs on an audio thread for each captured buffer, in `format`.
    func installTap(format: AVAudioFormat, _ block: @escaping @Sendable (AVAudioPCMBuffer) -> Void)
    func removeTap()
    /// Allocates what `start()` needs without starting audio input: the microphone stays off
    /// and macOS shows no microphone indicator.
    func prepare()
    func start() throws
    func stop()
    /// Replaces the engine with a fresh one, which sees the current input hardware.
    func rebuild()
    /// `handler` runs on an arbitrary thread when the audio hardware configuration changes
    /// (`AVAudioEngineConfigurationChange`). The engine has stopped itself by then.
    func setConfigurationChangeHandler(_ handler: @escaping @Sendable () -> Void)
}

/// `AVAudioEngine`'s input node, with its configuration-change notification.
final class SystemCaptureEngine: CaptureEngine, @unchecked Sendable {
    // Mutable state is only touched by MicrophoneSource's serialized calls, except `handler`,
    // which the notification reads from any thread.
    private var engine = AVAudioEngine()
    private var observer: (any NSObjectProtocol)?
    private var tapInstalled = false
    private let handler = Mutex<(@Sendable () -> Void)?>(nil)

    init() { observe() }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var inputFormat: AVAudioFormat { engine.inputNode.outputFormat(forBus: 0) }
    var isRunning: Bool { engine.isRunning }

    var inputMayBeBluetooth: Bool {
        guard let transport = Self.defaultInputTransportType() else { return true }
        return Self.isBluetooth(transportType: transport)
    }

    static func isBluetooth(transportType: UInt32) -> Bool {
        transportType == kAudioDeviceTransportTypeBluetooth || transportType == kAudioDeviceTransportTypeBluetoothLE
    }

    /// The default input device's `kAudioDevicePropertyTransportType`, or nil if unreadable.
    static func defaultInputTransportType() -> UInt32? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown
        else { return nil }
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyTransportType
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return nil }
        return transport
    }

    func installTap(format: AVAudioFormat, _ block: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in block(buffer) }
        tapInstalled = true
    }

    func removeTap() {
        // Skipped when there is no tap: the first `inputNode` access builds the node (~100 ms).
        guard tapInstalled else { return }
        engine.inputNode.removeTap(onBus: 0)
        tapInstalled = false
    }

    func prepare() { engine.prepare() }
    func start() throws { try engine.start() }
    func stop() { engine.stop() }

    func rebuild() {
        removeTap()
        engine.stop()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        engine = AVAudioEngine()
        observe()
    }

    func setConfigurationChangeHandler(_ handler: @escaping @Sendable () -> Void) {
        self.handler.withLock { $0 = handler }
    }

    private func observe() {
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            let handler = self?.handler.withLock { $0 }
            handler?()
        }
    }
}
