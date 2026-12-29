import AVFoundation
import Combine
import CoreBluetooth
import Foundation

// BLE notifications may split one frame or contain several consecutive frames.
// Discard incomplete packets across errors, suspension and connection boundaries.
struct BoardInput {
    private var fragment = ""
    private var malformed = false
    private var lastButton: ContinuousClock.Instant?

    mutating func discardFragment() {
        fragment = ""
        malformed = false
    }

    mutating func advanced(at now: ContinuousClock.Instant = .now) {
        discardFragment()
        lastButton = now
    }

    mutating func decode(_ value: Data?, at now: ContinuousClock.Instant = .now) -> [String] {
        let limit = 256
        guard let value, (1...limit).contains(value.count) else {
            discardFragment()
            return []
        }
        var batches: [String] = []
        var batch = ""
        for byte in value {
            if byte == 64 {  // @ terminates one hit or button press.
                defer { discardFragment() }
                guard !malformed,
                    fragment.range(of: #"^(?:BTN|OUT|[0-9]{1,2}\.[0-9])$"#, options: .regularExpression) != nil
                else { continue }
                if fragment == "BTN" {
                    if let lastButton, lastButton.duration(to: now) < .milliseconds(450) { continue }
                    lastButton = now
                }
                // A fragment from the previous packet can put the batch over the bridge limit.
                if batch.utf8.count + fragment.utf8.count + 1 > limit {
                    batches.append(batch)
                    batch = ""
                }
                batch += fragment + "@"
            } else if fragment.isEmpty && [9, 10, 13, 32].contains(byte) {
                continue
            } else if fragment.utf8.count < 4 && (33...126).contains(byte) {
                fragment.unicodeScalars.append(UnicodeScalar(byte))
            } else {
                malformed = true
            }
        }
        if !batch.isEmpty { batches.append(batch) }
        return batches
    }
}

extension Match {
    func entries(for status: GranBoard.Status) -> [ScoreAction] {
        guard darts else { return actions }
        return actions.filter { action in
            switch action.id {
            case "dart", "visit": return !status.controlsScoring && pendingOwner == nil
            case "handoff": return !status.controlsScoring && pendingOwner != nil
            default: return true
            }
        }
    }

    var thrower: Participant? {
        if let lastThrower { return players.first { $0.id == lastThrower } }
        return players.first { $0.active || $0.winner }
    }

    var nextThrower: Participant? {
        guard status == "in_progress" else { return nil }
        if pendingOwner != nil || actions.contains(where: { $0.id == "nextLeg" }) {
            return players.first(where: \.active)
        }
        return players.count == 2 ? players.first { !$0.active } : nil
    }
}

// CoreBluetooth delivers callbacks on the main queue. A session belongs to one
// match and keeps its selected peripheral across legs, sets and short disconnects.
final class GranBoard: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Status {
        case idle, searching, connected, reconnecting, failed, finishing

        var connecting: Bool { self == .searching || self == .reconnecting }
        var controlsScoring: Bool { connecting || self == .connected }
        var disconnected: Status {
            switch self {
            case .connected, .reconnecting: return .reconnecting
            case .idle, .finishing: return .idle
            case .searching, .failed: return .failed
            }
        }
    }
    @Published private(set) var status = Status.idle
    @Published private(set) var matchID: String?
    var onFrame: ((String) -> Void)? {
        didSet { packets.discardFragment() }
    }
    private let service = CBUUID(string: "442f1570-8a00-9a28-cbe1-e1d4212d53eb")
    private let input = CBUUID(string: "442f1571-8a00-9a28-cbe1-e1d4212d53eb")
    private let output = CBUUID(string: "442f1572-8a00-9a28-cbe1-e1d4212d53eb")
    private var manager: CBCentralManager?
    private var device: CBPeripheral?
    private var light: CBCharacteristic?
    private var listener: CBCharacteristic?
    private var timer: DispatchWorkItem?
    private var animation: Task<Void, Never>?
    private var packets = BoardInput()
    private var chosen: UUID?
    private var pendingLight: Data?
    private let speaker = DartsSound()

    var bluetoothState: CBManagerState { manager?.state ?? .unknown }
    var supportsLights: Bool {
        guard let light else { return false }
        return light.properties.contains(.write) || light.properties.contains(.writeWithoutResponse)
    }

    func toggle(_ id: String) {
        let active = matchID == id && status != .failed
        stop()
        guard !active else { return }
        matchID = id
        status = .searching
        manager = CBCentralManager(delegate: self, queue: .main)
    }

    func stop() {
        timer?.cancel()
        clearLights()
        if manager?.state == .poweredOn {
            manager?.stopScan()
            if let device { manager?.cancelPeripheralConnection(device) }
        }
        device?.delegate = nil
        device = nil
        manager?.delegate = nil
        manager = nil
        light = nil
        listener = nil
        chosen = nil
        packets = BoardInput()
        pendingLight = nil
        matchID = nil
        status = .idle
    }

    private func delay(_ seconds: TimeInterval, _ body: @escaping (GranBoard) -> Void) {
        timer?.cancel()
        let task = DispatchWorkItem { [weak self] in if let self { body(self) } }
        timer = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }

    private func lost() {
        let next = status.disconnected
        guard next != .idle else { return stop() }
        timer?.cancel()
        animation?.cancel()
        packets.discardFragment()
        light = nil
        pendingLight = nil
        listener = nil
        device?.delegate = nil
        if manager?.state == .poweredOn {
            manager?.stopScan()
            if let device, device.state != .disconnected { manager?.cancelPeripheralConnection(device) }
        }
        let power = manager?.state
        // CoreBluetooth can invalidate peripheral objects when the radio resets.
        if power != .poweredOn { device = nil }
        status = power == .unauthorized || power == .unsupported ? .failed : next
        if status == .reconnecting { delay(3) { $0.connect() } }
    }

    private func connect() {
        guard status.connecting, let manager, manager.state == .poweredOn else { return }
        packets.discardFragment()
        if let device { manager.connect(device) } else { manager.scanForPeripherals(withServices: [service]) }
        delay(25) { $0.lost() }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        switch central.state {
        case .poweredOn: connect()
        case .unknown: break
        default: lost()
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi _: NSNumber
    ) {
        guard manager === central, device == nil, status.connecting,
            chosen == nil || chosen == peripheral.identifier
        else { return }
        central.stopScan()
        device = peripheral
        connect()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard manager === central, peripheral === device, status.connecting else { return }
        peripheral.delegate = self
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if manager === central, device === peripheral { lost() }
    }

    func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
    ) {
        if manager === central, device === peripheral { lost() }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard device === peripheral, status.connecting else { return }
        guard error == nil, let found = peripheral.services?.first(where: { $0.uuid == service })
        else {
            lost()
            return
        }
        peripheral.discoverCharacteristics(nil, for: found)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard device === peripheral, status.connecting, service.uuid == self.service else { return }
        guard error == nil, let chars = service.characteristics else {
            lost()
            return
        }
        let inputs = chars.filter { $0.properties.contains(.notify) }
        guard let target = inputs.first(where: { $0.uuid == input }) ?? (inputs.count == 1 ? inputs[0] : nil)
        else {
            lost()
            return
        }
        light = chars.first { $0.uuid == output }
        listener = target
        peripheral.setNotifyValue(true, for: target)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard device === peripheral, listener === characteristic else { return }
        guard error == nil, characteristic.isNotifying else {
            lost()
            return
        }
        guard status.connecting else { return }
        timer?.cancel()
        chosen = peripheral.identifier
        status = .connected
        onFrame?("READY")
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === device, characteristic === listener, status == .connected, onFrame != nil
        else { return }
        for frame in packets.decode(error == nil ? characteristic.value : nil) { onFrame?(frame) }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard device === peripheral, peripheral.state == .connected, let light, let pendingLight else { return }
        self.pendingLight = nil
        peripheral.writeValue(pendingLight, for: light, type: .withoutResponse)
    }

    private func write(_ bytes: [UInt8]) {
        guard manager?.state == .poweredOn, let device, let light, device.state == .connected else { return }
        if light.properties.contains(.writeWithoutResponse) {
            // Keep only the most recent LED frame while CoreBluetooth is busy.
            pendingLight = device.canSendWriteWithoutResponse ? nil : Data(bytes)
            if pendingLight == nil { device.writeValue(Data(bytes), for: light, type: .withoutResponse) }
        } else if light.properties.contains(.write) {
            device.writeValue(Data(bytes), for: light, type: .withResponse)
        }
    }

    func clearLights() {
        animation?.cancel()
        write(Array(repeating: 0, count: 20))
    }

    func corrected(_ reply: EngineReply) {
        packets.discardFragment()
        feedback(reply)
    }

    func advanced() { packets.advanced() }

    func feedback(_ reply: EngineReply?) {
        feedback(lights: reply?.boardWrites, sound: reply?.sound)
    }

    func feedback(lights: [[UInt8]]?, sound: String?) {
        if let sound { speaker.play(sound) }
        guard status == .connected, let lights, !lights.isEmpty else { return }
        animation?.cancel()
        animation = Task { @MainActor [weak self] in
            for frame in lights {
                guard !Task.isCancelled else { return }
                self?.write(frame)
                try? await Task.sleep(nanoseconds: 145_000_000)
            }
        }
    }

    func finish() {
        onFrame = nil
        guard status == .connected else { return stop() }
        status = .finishing
        Task { @MainActor [weak self, animation, matchID] in
            await animation?.value
            guard let self, self.matchID == matchID, self.status == .finishing else { return }
            self.stop()
        }
    }
}

actor DartsSound {
    private var player: AVAudioPlayer?

    nonisolated func play(_ cue: String) {
        // Synthesis and implicit audio-session activation must not block score entry.
        Task { await playCue(cue) }
    }

    private func playCue(_ cue: String) {
        guard UserDefaults.standard.object(forKey: "sounds") as? Bool != false else { return }
        let notes: [Double]
        let duration: Double
        var brass = false
        switch cue {
        case "double":
            notes = [760, 760]
            duration = 0.12
        case "triple":
            notes = [760, 760, 760]
            duration = 0.12
        case "bull":
            notes = [350, 720]
            duration = 0.14
        case "doubleBull":
            notes = [950, 620, 1250]
            duration = 0.13
        case "miss":
            notes = [280]
            duration = 0.24
        case "bust":
            notes = [330, 260, 196, 115]
            duration = 0.28
        case "legWin":
            notes = [523, 659, 784]
            duration = 0.17
            brass = true
        case "win":
            notes = [392, 523, 659, 784, 1047]
            duration = 0.20
            brass = true
        case "next":
            notes = [610, 430]
            duration = 0.09
        case "alarm":
            notes = [900, 900, 900]
            duration = 0.18
        default:
            notes = [760]
            duration = 0.14
        }
        let rate = 22050
        let count = Int(duration * Double(rate))
        let size = count * notes.count * 2
        var data = Data("RIFF".utf8)
        func int(_ n: Int, bytes: Int = 4) {
            for i in 0..<bytes { data.append(UInt8(truncatingIfNeeded: n >> (i * 8))) }
        }
        int(36 + size)
        data.append(Data("WAVEfmt ".utf8))
        int(16)
        int(1, bytes: 2)
        int(1, bytes: 2)
        int(rate)
        int(rate * 2)
        int(2, bytes: 2)
        int(16, bytes: 2)
        data.append(Data("data".utf8))
        int(size)
        for hz in notes {
            var phase = 0.0
            for i in 0..<count {
                let elapsed = Double(i) / Double(count)
                let pitch = brass || cue == "alarm" ? hz : hz * (1 - 0.67 * elapsed)
                phase += 2 * .pi * pitch / Double(rate)
                let tone = brass ? sin(phase) + 0.6 * sin(phase * 2) + 0.4 * sin(phase * 3) : sin(phase)
                let envelope = min(1.0, elapsed * 25, (1 - elapsed) * 5)
                int(Int(11000 * tone * envelope), bytes: 2)
            }
        }
        player = try? AVAudioPlayer(data: data)
        player?.play()
    }
}
