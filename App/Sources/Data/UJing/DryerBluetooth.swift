import CoreBluetooth
import Foundation

/// Cypress 吹风机通道。仅匹配广播中完整的目标地址，不用 iOS 外设 UUID 冒充 MAC。
@MainActor
final class DryerBluetooth: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    private var subscribed = Set<CBUUID>()
    private var fault: String?
    private var target = Data()
    private var received = 0
    private var writePending = false
    private var groups: [UInt8: [UInt8: Packet]] = [:]
    var report: (([[String: Any]]) async throws -> Void)?
    private static let service = CBUUID(string: "6569A8E8-1C4D-A184-5C4B-3D365C6DF1F3")
    private static let tx = CBUUID(string: "195FB501-E2ED-14B0-984C-041AE69F1A39")
    private static let rx = CBUUID(string: "27BF7B55-19B2-44B3-414B-4E37809D959E")
    private static let ackTX = CBUUID(string: "6E2C0961-AB91-2481-BC4E-3D0DB126FDD7")
    private static let ackRX = CBUUID(string: "239B91E2-66A0-18BF-8D44-05515BC685C4")
    struct Failure: LocalizedError {
        var text: String
        var errorDescription: String? { text }
    }
    struct Packet {
        var frame: UInt8
        var total: UInt8
        var sequence: UInt8
        var length: UInt8
        var payload: Data
    }
    static func hex(_ text: String) -> Data? {
        guard !text.isEmpty, text.count % 2 == 0 else { return nil }
        let chars = Array(text)
        var bytes = [UInt8]()
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(chars[i...i+1]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        return Data(bytes)
    }
    static func packet(_ data: Data) -> Packet? {
        let b = [UInt8](data)
        guard b.count >= 8, b.count <= 259, b[1] > 0, b[2] > 0, b[2] <= b[1] else { return nil }
        let length = b[3] == 0 ? ((1...(b.count-4)).contains(Int(b[4])) ? b[4] : UInt8(b.count-4)) : b[3]
        return Packet(frame: b[0], total: b[1], sequence: b[2], length: length, payload: Data(b.dropFirst(4)))
    }
    static func ack(_ packets: [Packet]) -> Data? {
        guard let first = packets.first, packets.allSatisfy({ $0.frame == first.frame && $0.total == first.total }) else { return nil }
        let unique = Dictionary(packets.map { ($0.sequence, $0) }, uniquingKeysWith: { _, last in last }).values
        let mask = unique.reduce(0) { $0 ^ ((1...7).contains(Int($1.sequence)) ? (1 << Int($1.sequence)) : 0) }
        let length = unique.reduce(0) { $0 + Int($1.length) }
        return Data([first.frame, first.total, UInt8(truncatingIfNeeded: mask), UInt8(truncatingIfNeeded: length), unique.count < Int(first.total) ? 1 : 0])
    }
    private func wait(_ seconds: Double = 12, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            try Task.checkCancellation()
            if let fault { throw Failure(text: fault) }
            guard Date() < deadline else { throw Failure(text: "蓝牙操作超时，请靠近吹风机重试") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        if let fault { throw Failure(text: fault) }
    }
    func connect(mac: String) async throws {
        close()
        fault = nil
        let cleaned = mac.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        guard let bytes = Self.hex(cleaned), bytes.count == 6 else { throw Failure(text: "设备未返回有效蓝牙地址") }
        target = bytes
        central = CBCentralManager(delegate: self, queue: .main)
        try await wait { self.central.state != .unknown && self.central.state != .resetting }
        guard central.state == .poweredOn else { throw Failure(text: "请开启蓝牙并允许应用访问蓝牙") }
        central.scanForPeripherals(withServices: nil)
        defer { central.stopScan() }
        try await wait { self.peripheral != nil }
        guard let peripheral else { throw Failure(text: "未找到目标吹风机") }
        central.connect(peripheral)
        try await wait { self.subscribed.contains(Self.rx) && self.subscribed.contains(Self.ackRX) && self.characteristics[Self.tx] != nil && self.characteristics[Self.ackTX] != nil }
    }
    func send(_ frames: [Data]) async throws {
        guard !frames.isEmpty else { throw Failure(text: "服务端未下发蓝牙指令") }
        let before = received
        for frame in frames { try await write(frame, uuid: Self.tx) }
        try await wait { self.received > before }
    }
    private func write(_ data: Data, uuid: CBUUID) async throws {
        try await wait { !self.writePending }
        guard let peripheral, peripheral.state == .connected,
              let ch = characteristics[uuid], ch.properties.contains(.write),
              data.count <= peripheral.maximumWriteValueLength(for: .withResponse) else { throw Failure(text: "设备不支持所需蓝牙写入") }
        writePending = true
        peripheral.writeValue(data, for: ch, type: .withResponse)
        try await wait { !self.writePending }
    }
    func close() {
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        characteristics = [:]; subscribed = []; groups = [:]; writePending = false
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .unauthorized { fault = "未获得蓝牙权限" }
        if central.state == .poweredOff { fault = "蓝牙已关闭" }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard self.peripheral == nil else { return }
        var data = [Data]()
        if let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data { data.append(manufacturer) }
        if let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] { data.append(contentsOf: serviceData.values) }
        guard data.contains(where: { $0.range(of: target) != nil }) else { return }
        self.peripheral = peripheral
        peripheral.delegate = self
        central.stopScan()
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { peripheral.discoverServices([Self.service]) }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { fault = "蓝牙连接失败" }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) { if self.peripheral === peripheral { fault = "蓝牙连接已断开" } }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else { fault = "未找到吹风机蓝牙服务"; return }
        peripheral.discoverCharacteristics([Self.tx, Self.rx, Self.ackTX, Self.ackRX], for: service)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil else { fault = "读取蓝牙特征失败"; return }
        for ch in service.characteristics ?? [] {
            characteristics[ch.uuid] = ch
            if ch.uuid == Self.rx || ch.uuid == Self.ackRX { peripheral.setNotifyValue(true, for: ch) }
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, characteristic.isNotifying else { fault = "无法订阅蓝牙通知"; return }
        subscribed.insert(characteristic.uuid)
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil { fault = "蓝牙写入失败" }
        writePending = false
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil else { fault = "读取蓝牙通知失败"; return }
        guard characteristic.uuid == Self.rx, let data = characteristic.value, let packet = Self.packet(data) else { return }
        groups[packet.frame, default: [:]][packet.sequence] = packet
        guard let group = groups[packet.frame], group.count == Int(packet.total) else { return }
        groups[packet.frame] = nil
        let packets = group.values.sorted { $0.sequence < $1.sequence }
        Task {
            do {
                guard let report else { throw Failure(text: "蓝牙上报通道未配置") }
                try await report(packets.map { ["packagePayload": $0.payload.map { String(format: "%02X", $0) }.joined(), "packagePayloadLen": Int($0.length), "packageSerialNum": Int($0.sequence)] })
                guard let ack = Self.ack(packets) else { throw Failure(text: "蓝牙回包无效") }
                try await write(ack, uuid: Self.ackTX)
                received += 1
            } catch { fault = error.localizedDescription }
        }
    }
}
