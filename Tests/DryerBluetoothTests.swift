import XCTest
@testable import TGYou

@MainActor
final class DryerBluetoothTests: XCTestCase {
    // 全部为合成协议数据，不代表真实机柜验证。
    func testRejectsInvalidHexAndPacket() {
        XCTAssertNil(DryerBluetooth.hex("0"))
        XCTAssertNil(DryerBluetooth.hex("GG"))
        XCTAssertNil(DryerBluetooth.packet(Data([0, 0, 1, 0, 1, 2, 3, 4])))
    }
    func testPacketAndAckComplete() throws {
        let raw = try XCTUnwrap(DryerBluetooth.hex("010101040A0B0C0D"))
        let packet = try XCTUnwrap(DryerBluetooth.packet(raw))
        XCTAssertEqual(packet.length, 4)
        XCTAssertEqual(DryerBluetooth.ack([packet, packet]), Data([1, 1, 2, 4, 0]))
    }
    func testPartialAckAndFrameIsolation() {
        let packet = DryerBluetooth.Packet(frame: 1, total: 2, sequence: 1, length: 4, payload: Data([0]))
        XCTAssertEqual(DryerBluetooth.ack([packet]), Data([1, 2, 2, 4, 1]))
        var other = packet; other.frame = 2
        XCTAssertNil(DryerBluetooth.ack([packet, other]))
    }
    func testCommandBatchSharesFrameNumber() throws {
        let rows: [[String: Any]] = [
            ["packageSerialNum": 1, "packagePayLength": 1, "packagePayload": "AB"],
            ["packageSerialNum": 2, "packagePayLength": 1, "packagePayload": "CD"]
        ]
        let frames = try DryerOrderState.commandFrames(rows, number: 9)
        XCTAssertEqual(frames, [Data([9, 2, 1, 1, 171]), Data([9, 2, 2, 1, 205])])
        XCTAssertThrowsError(try DryerOrderState.commandFrames(nil, number: 0))
    }
}
