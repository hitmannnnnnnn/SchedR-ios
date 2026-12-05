import Foundation
import Compression

/// 最小 ZIP 读写。
///
/// 为什么自己写：
///  · iOS 没有内置 zip API（AppleArchive 只处理 .aar，不是 zip）；
///  · 备份包是本地生成、本地读取。
///
/// **写**只用 stored（JSON 为主，压缩收益有限，而且省掉一个压缩器）；
/// **读**同时支持 stored(0) 与 deflate(8) —— Android 端的 `ZipOutputStream`
/// 默认压缩，不认 deflate 就读不了 Android 的备份，跨端迁移会卡死在这一步。
enum ZipArchive {

    struct Entry: Equatable {
        var path: String
        var data: Data
    }

    enum ZipError: LocalizedError, Equatable {
        case unsupportedCompression(path: String, method: UInt16)
        case corrupt(String)
        case notFound(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedCompression(let path, let method):
                return "备份里的「\(path)」使用了压缩方式 \(method)，当前只支持不压缩的归档"
            case .corrupt(let detail):
                return "备份文件损坏：\(detail)"
            case .notFound(let path):
                return "备份里缺少「\(path)」"
            }
        }
    }

    // MARK: - 写

    static func write(_ entries: [Entry], date: Date = Date()) -> Data {
        let (dosTime, dosDate) = dosTimestamp(date)
        var output = Data()
        var central = Data()
        var records: [(entry: Entry, crc: UInt32, offset: UInt32)] = []

        for entry in entries {
            let nameBytes = Array(entry.path.utf8)
            let crc = crc32(entry.data)
            let offset = UInt32(output.count)

            // 本地文件头
            output.appendUInt32(0x0403_4b50)
            output.appendUInt16(20)                     // version needed
            output.appendUInt16(0x0800)                 // flags: UTF-8 文件名
            output.appendUInt16(0)                      // method: stored
            output.appendUInt16(dosTime)
            output.appendUInt16(dosDate)
            output.appendUInt32(crc)
            output.appendUInt32(UInt32(entry.data.count))  // 压缩后大小
            output.appendUInt32(UInt32(entry.data.count))  // 原始大小
            output.appendUInt16(UInt16(nameBytes.count))
            output.appendUInt16(0)                      // extra
            output.append(contentsOf: nameBytes)
            output.append(entry.data)

            records.append((entry, crc, offset))
        }

        let centralOffset = UInt32(output.count)
        for record in records {
            let nameBytes = Array(record.entry.path.utf8)
            central.appendUInt32(0x0201_4b50)
            central.appendUInt16(20)                    // version made by
            central.appendUInt16(20)                    // version needed
            central.appendUInt16(0x0800)
            central.appendUInt16(0)
            central.appendUInt16(dosTime)
            central.appendUInt16(dosDate)
            central.appendUInt32(record.crc)
            central.appendUInt32(UInt32(record.entry.data.count))
            central.appendUInt32(UInt32(record.entry.data.count))
            central.appendUInt16(UInt16(nameBytes.count))
            central.appendUInt16(0)                     // extra
            central.appendUInt16(0)                     // comment
            central.appendUInt16(0)                     // disk start
            central.appendUInt16(0)                     // internal attr
            central.appendUInt32(0)                     // external attr
            central.appendUInt32(record.offset)
            central.append(contentsOf: nameBytes)
        }

        output.append(central)
        output.appendUInt32(0x0605_4b50)
        output.appendUInt16(0)                          // this disk
        output.appendUInt16(0)                          // disk with central dir
        output.appendUInt16(UInt16(records.count))
        output.appendUInt16(UInt16(records.count))
        output.appendUInt32(UInt32(central.count))
        output.appendUInt32(centralOffset)
        output.appendUInt16(0)                          // comment length
        return output
    }

    // MARK: - 读

    static func read(_ data: Data) throws -> [Entry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw ZipError.corrupt("文件太短") }

        // 从尾部向前找 EOCD（0x06054b50）；注释最长 65535
        var eocd = -1
        let lowerBound = max(0, bytes.count - 22 - 65535)
        var index = bytes.count - 22
        while index >= lowerBound {
            if readUInt32(bytes, index) == 0x0605_4b50 {
                eocd = index
                break
            }
            index -= 1
        }
        guard eocd >= 0 else { throw ZipError.corrupt("找不到中央目录结尾") }

        let entryCount = Int(readUInt16(bytes, eocd + 10))
        let centralOffset = Int(readUInt32(bytes, eocd + 16))
        guard centralOffset >= 0, centralOffset <= bytes.count else {
            throw ZipError.corrupt("中央目录偏移越界")
        }

        var entries: [Entry] = []
        var cursor = centralOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= bytes.count, readUInt32(bytes, cursor) == 0x0201_4b50 else {
                throw ZipError.corrupt("中央目录项损坏")
            }
            let method = readUInt16(bytes, cursor + 10)
            let compressedSize = Int(readUInt32(bytes, cursor + 20))
            let uncompressedSize = Int(readUInt32(bytes, cursor + 24))
            let nameLength = Int(readUInt16(bytes, cursor + 28))
            let extraLength = Int(readUInt16(bytes, cursor + 30))
            let commentLength = Int(readUInt16(bytes, cursor + 32))
            let localOffset = Int(readUInt32(bytes, cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLength <= bytes.count else {
                throw ZipError.corrupt("文件名越界")
            }
            let path = String(decoding: bytes[nameStart..<(nameStart + nameLength)], as: UTF8.self)

            guard localOffset + 30 <= bytes.count, readUInt32(bytes, localOffset) == 0x0403_4b50 else {
                throw ZipError.corrupt("本地文件头损坏：\(path)")
            }
            let localNameLength = Int(readUInt16(bytes, localOffset + 26))
            let localExtraLength = Int(readUInt16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLength + localExtraLength
            guard dataStart + compressedSize <= bytes.count else {
                throw ZipError.corrupt("文件内容越界：\(path)")
            }
            let raw = Data(bytes[dataStart..<(dataStart + compressedSize)])

            let payload: Data
            switch method {
            case 0:
                payload = raw
            case 8:
                payload = try inflate(raw, expectedSize: uncompressedSize, path: path)
            default:
                throw ZipError.unsupportedCompression(path: path, method: method)
            }

            entries.append(Entry(path: path, data: payload))
            cursor = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    /// 解 deflate（ZIP 里是裸 DEFLATE 流，对应 `COMPRESSION_ZLIB`）。
    ///
    /// `compression_decode_buffer` 需要提前知道输出大小，这个值就在中央目录里
    /// （uncompressedSize）。返回 0 表示失败 —— 不能拿半个 buffer 当结果。
    private static func inflate(_ data: Data, expectedSize: Int, path: String) throws -> Data {
        guard expectedSize > 0 else {
            // 空文件：deflate 后的空流解出来就是 0 字节
            return Data()
        }
        guard !data.isEmpty else {
            throw ZipError.corrupt("「\(path)」压缩数据为空但声明大小 \(expectedSize)")
        }

        var output = [UInt8](repeating: 0, count: expectedSize)
        let written = data.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(
                &output, expectedSize,
                base, data.count,
                nil, COMPRESSION_ZLIB
            )
        }
        guard written == expectedSize else {
            throw ZipError.corrupt("「\(path)」解压失败（得到 \(written) / \(expectedSize) 字节）")
        }
        return Data(output)
    }

    // MARK: - CRC32

    private static let crcTable: [UInt32] = {
        (0..<256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (value >> 1) ^ 0xEDB8_8320 : (value >> 1)
            }
            return value
        }
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xFF)]
        }
        return crc ^ 0xFFFF_FFFF
    }

    // MARK: - 字节序工具

    private static func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    /// DOS 时间格式：日期从 1980 年起。
    ///
    /// ★ 必须拆成带类型的中间变量：把 `<<`、`|`、`/` 和 `??` 写在一个表达式里，
    ///   Swift 的类型检查器会超时（编译器直接报 unable to type-check）。
    private static func dosTimestamp(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date
        )

        let hour: UInt16 = UInt16(max(parts.hour ?? 0, 0))
        let minute: UInt16 = UInt16(max(parts.minute ?? 0, 0))
        let halfSecond: UInt16 = UInt16(max((parts.second ?? 0) / 2, 0))
        let timeWord: UInt16 = (hour << 11) | (minute << 5) | halfSecond

        let yearOffset: UInt16 = UInt16(max((parts.year ?? 1980) - 1980, 0))
        let month: UInt16 = UInt16(max(parts.month ?? 1, 1))
        let dayOfMonth: UInt16 = UInt16(max(parts.day ?? 1, 1))
        let dateWord: UInt16 = (yearOffset << 9) | (month << 5) | dayOfMonth

        return (timeWord, dateWord)
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
