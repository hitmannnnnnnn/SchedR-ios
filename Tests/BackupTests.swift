import XCTest
@testable import SchedR

/// 最小 ZIP 读写。
final class ZipArchiveTests: XCTestCase {

    func testCRC32KnownVector() {
        // 标准测试向量：CRC32("123456789") = 0xCBF43926
        XCTAssertEqual(ZipArchive.crc32(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(ZipArchive.crc32(Data()), 0)
    }

    func testRoundTripSingleEntry() throws {
        let entries = [ZipArchive.Entry(path: "hello.txt", data: Data("world".utf8))]
        let archive = ZipArchive.write(entries)
        let read = try ZipArchive.read(archive)

        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(read[0].path, "hello.txt")
        XCTAssertEqual(read[0].data, Data("world".utf8))
    }

    func testRoundTripMultipleEntriesWithUnicodePath() throws {
        let entries = [
            ZipArchive.Entry(path: "manifest.json", data: Data(#"{"a":1}"#.utf8)),
            ZipArchive.Entry(path: "课表缓存.json", data: Data("中文内容".utf8)),
            ZipArchive.Entry(path: "empty.bin", data: Data()),
        ]
        let archive = ZipArchive.write(entries)
        let read = try ZipArchive.read(archive)

        XCTAssertEqual(read.map(\.path), entries.map(\.path))
        XCTAssertEqual(read.map(\.data), entries.map(\.data))
    }

    func testEmptyArchive() throws {
        let archive = ZipArchive.write([])
        XCTAssertEqual(try ZipArchive.read(archive), [])
    }

    func testUnsupportedCompressionIsReportedNotSilentlyWrong() throws {
        var archive = ZipArchive.write([
            ZipArchive.Entry(path: "a.txt", data: Data("x".utf8))
        ])
        // 把中央目录里的 method 改成 12（bzip2）—— stored(0) 和 deflate(8) 都支持了，
        // 12 才是真的不支持，必须明确报错而不是给出坏数据
        let bytes = [UInt8](archive)
        var central = -1
        var index = 0
        while index + 4 <= bytes.count {
            if bytes[index] == 0x50, bytes[index + 1] == 0x4b,
               bytes[index + 2] == 0x01, bytes[index + 3] == 0x02 {
                central = index
                break
            }
            index += 1
        }
        let offset = try XCTUnwrap(central >= 0 ? central : nil, "应能找到中央目录项")
        archive[offset + 10] = 12
        archive[offset + 11] = 0

        XCTAssertThrowsError(try ZipArchive.read(archive)) { error in
            guard case ZipArchive.ZipError.unsupportedCompression(let path, let method) =
                    error else {
                return XCTFail("应明确报告不支持的压缩方式，实际：\(error)")
            }
            XCTAssertEqual(path, "a.txt")
            XCTAssertEqual(method, 12)
        }
    }

    /// `Tests/Fixtures/backup_deflate.zip` 由 Python 的 `zipfile` 以 `ZIP_DEFLATED`
    /// 生成（两个条目都是 method=8）。这是跨端恢复 Android 备份的关键路径：
    /// Android 的 `ZipOutputStream` 默认压缩。
    func testReadDeflateArchive() throws {
        let bundle = Bundle(for: ZipArchiveTests.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "backup_deflate", withExtension: "zip"),
            "测试资源缺失：backup_deflate.zip"
        )
        let entries = try ZipArchive.read(Data(contentsOf: url))

        XCTAssertEqual(entries.count, 2)

        let manifest = try XCTUnwrap(entries.first { $0.path == "manifest.json" })
        let manifestText = String(decoding: manifest.data, as: UTF8.self)
        XCTAssertEqual(manifest.data.count, 72, "中央目录里声明的原始大小")
        XCTAssertTrue(manifestText.contains("\"schemaVersion\": 1"))

        let notes = try XCTUnwrap(entries.first { $0.path == "data/notes.txt" })
        let notesText = String(decoding: notes.data, as: UTF8.self)
        XCTAssertEqual(notes.data.count, 114)
        XCTAssertTrue(notesText.contains("重复"), "中文内容解压后不能乱码")
    }

    func testDeflateArchiveRoundTripsThroughManager() throws {
        // 备份包本身用 stored 写；这里验证「读 deflate 的能力」不会破坏自读自写
        let entries = try ZipArchive.read(ZipArchive.write([
            ZipArchive.Entry(path: "a.json", data: Data("{\"x\":1}".utf8))
        ]))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(String(decoding: entries[0].data, as: UTF8.self), "{\"x\":1}")
    }

    func testCorruptArchiveThrows() {
        XCTAssertThrowsError(try ZipArchive.read(Data()))
        XCTAssertThrowsError(try ZipArchive.read(Data("not a zip at all".utf8)))
        let truncated = ZipArchive.write([
            ZipArchive.Entry(path: "a.txt", data: Data(repeating: 7, count: 100))
        ]).prefix(40)
        XCTAssertThrowsError(try ZipArchive.read(Data(truncated)))
    }
}

/// 备份 / 恢复。
final class BackupManagerTests: XCTestCase {

    private var container: URL!
    private var manager: BackupManager!

    override func setUpWithError() throws {
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)

        try Data(#"{"account":"2021001"}"#.utf8)
            .write(to: container.appendingPathComponent("settings.json"))
        try Data("cache".utf8)
            .write(to: container.appendingPathComponent("schedule_cache.json"))
        try Data("power".utf8)
            .write(to: container.appendingPathComponent("power.json"))

        manager = BackupManager(container: container, appVersion: "2.1.64")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: container)
    }

    private var backupsDir: URL { container.appendingPathComponent("backups") }

    // MARK: - 备份

    func testCreateProducesListableEntry() throws {
        let url = try manager.create(now: Date(timeIntervalSince1970: 1_766_000_000))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let entries = manager.list()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].appVersion, "2.1.64")
        XCTAssertEqual(entries[0].schemaVersion, BackupManager.schemaVersion)
        XCTAssertEqual(entries[0].includesAccounts, true)
        XCTAssertFalse(entries[0].auto)
        XCTAssertEqual(entries[0].title, "手动备份")
        XCTAssertEqual(entries[0].fileCount, 3)
    }

    func testAutoBackupIsMarked() throws {
        try manager.create(auto: true, now: Date(timeIntervalSince1970: 1_766_000_000))
        XCTAssertEqual(manager.list().first?.title, "自动备份")
    }

    func testCreateWithoutAccountsExcludesSensitiveFiles() throws {
        let url = try manager.create(
            includeAccounts: false, now: Date(timeIntervalSince1970: 1_766_000_000)
        )
        let entries = try ZipArchive.read(Data(contentsOf: url))
        let paths = Set(entries.map(\.path))

        XCTAssertFalse(paths.contains("settings.json"), "settings.json 含账号与加密密码")
        XCTAssertFalse(paths.contains("power.json"))
        XCTAssertTrue(paths.contains("schedule_cache.json"))
        XCTAssertTrue(paths.contains("manifest.json"))
    }

    func testCreateFailsWhenNothingToBackUp() throws {
        try FileManager.default.removeItem(at: container.appendingPathComponent("settings.json"))
        try FileManager.default.removeItem(at: container.appendingPathComponent("schedule_cache.json"))
        try FileManager.default.removeItem(at: container.appendingPathComponent("power.json"))

        XCTAssertThrowsError(try manager.create()) { error in
            XCTAssertEqual(error as? BackupManager.BackupError, .nothingToBackUp)
        }
    }

    // MARK: - 恢复

    func testRestoreWritesFilesBack() throws {
        let url = try manager.create(now: Date(timeIntervalSince1970: 1_766_000_000))

        // 破坏现有数据
        try Data("modified".utf8).write(to: container.appendingPathComponent("schedule_cache.json"))

        let outcome = try manager.restore(url, now: Date(timeIntervalSince1970: 1_766_000_100))
        XCTAssertTrue(outcome.ok)
        XCTAssertTrue(outcome.needRestart)

        let restored = try Data(contentsOf: container.appendingPathComponent("schedule_cache.json"))
        XCTAssertEqual(restored, Data("cache".utf8), "应恢复成备份里的内容")

        // 恢复前的安全备份应当存在
        let autos = manager.list().filter(\.auto)
        XCTAssertFalse(autos.isEmpty, "恢复前应自动留一份当前数据")
    }

    func testRestoreRejectsNewerSchema() throws {
        let manifest = #"{"schemaVersion":99,"fileCount":0}"#
        let archive = ZipArchive.write([
            ZipArchive.Entry(path: "manifest.json", data: Data(manifest.utf8)),
        ])
        let url = backupsDir.appendingPathComponent("future.zip")
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try archive.write(to: url)

        XCTAssertThrowsError(try manager.restore(url)) { error in
            XCTAssertEqual(error as? BackupManager.BackupError, .schemaTooNew(99))
        }
    }

    func testRestoreRejectsMissingManifest() throws {
        let archive = ZipArchive.write([
            ZipArchive.Entry(path: "settings.json", data: Data("{}".utf8)),
        ])
        let url = backupsDir.appendingPathComponent("nomanifest.zip")
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try archive.write(to: url)

        XCTAssertThrowsError(try manager.restore(url)) { error in
            XCTAssertEqual(error as? BackupManager.BackupError, .manifestMissing)
        }
    }

    func testRestoreRejectsPathTraversal() throws {
        // 构造一个含 ../ 的恶意包
        let archive = ZipArchive.write([
            ZipArchive.Entry(
                path: "manifest.json",
                data: Data(#"{"schemaVersion":1,"fileCount":1}"#.utf8)
            ),
            ZipArchive.Entry(path: "../evil.txt", data: Data("x".utf8)),
        ])
        let url = backupsDir.appendingPathComponent("evil.zip")
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try archive.write(to: url)

        XCTAssertThrowsError(try manager.restore(url)) { error in
            XCTAssertEqual(
                error as? BackupManager.BackupError, .unsafePath("../evil.txt"),
                "必须拦住越界路径，不能写到容器外"
            )
        }
    }

    /// 跨端恢复：Android 端用 `ZipOutputStream` 默认压缩，
    /// 所以「能恢复 deflate 包」是 Android → iOS 迁移的关键路径。
    ///
    /// 样本 `backup_deflate.zip` 由 Python `zipfile` 以 ZIP_DEFLATED 生成，
    /// 里面是 manifest.json 与 data/notes.txt（含子目录）。
    func testRestoreDeflateArchiveWithSubdirectory() throws {
        let bundle = Bundle(for: ZipArchiveTests.self)
        let source = try XCTUnwrap(
            bundle.url(forResource: "backup_deflate", withExtension: "zip")
        )
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let url = backupsDir.appendingPathComponent("android.zip")
        try FileManager.default.copyItem(at: source, to: url)

        let outcome = try manager.restore(url, now: Date(timeIntervalSince1970: 1_766_000_200))
        XCTAssertTrue(outcome.ok)

        let restored = try Data(
            contentsOf: container.appendingPathComponent("data/notes.txt")
        )
        let text = String(decoding: restored, as: UTF8.self)
        XCTAssertEqual(restored.count, 114)
        XCTAssertTrue(text.contains("重复"), "子目录里的 deflate 内容也要正确落盘")

        // manifest.json 属于备份包本身，restore 有意不写进容器 ——
        // 它不是应用数据，下次 create 会重新生成一份
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: container.appendingPathComponent("manifest.json").path
            ),
            "manifest 不应被当成数据文件落进容器"
        )
    }

    /// 恢复后再备份一次，内容应当与恢复进来的东西一致（往返不丢数据）
    func testRestoreThenBackupRoundTrip() throws {
        let bundle = Bundle(for: ZipArchiveTests.self)
        let source = try XCTUnwrap(
            bundle.url(forResource: "backup_deflate", withExtension: "zip")
        )
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let url = backupsDir.appendingPathComponent("android2.zip")
        try FileManager.default.copyItem(at: source, to: url)

        _ = try manager.restore(url, now: Date(timeIntervalSince1970: 1_766_000_300))
        let second = try manager.create(auto: false, includeAccounts: true,
                                        now: Date(timeIntervalSince1970: 1_766_000_400))

        let entries = try ZipArchive.read(Data(contentsOf: second))
        let notes = try XCTUnwrap(entries.first { $0.path == "data/notes.txt" })
        XCTAssertEqual(notes.data.count, 114, "恢复进来的文件必须能再被备份出去")
    }

    // MARK: - 清理

    func testPruneKeepsNewest() throws {
        for offset in 0..<12 {
            try manager.create(
                now: Date(timeIntervalSince1970: 1_766_000_000 + Double(offset * 60))
            )
        }
        let entries = manager.list()
        XCTAssertEqual(entries.count, BackupManager.keepCount, "只保留最新 8 份")
        // 列表按时间倒序，最后一份应当是第 12 次创建
        XCTAssertEqual(entries.first?.createdAt, entries.map(\.createdAt).max())
    }

    func testDelete() throws {
        let url = try manager.create(now: Date(timeIntervalSince1970: 1_766_000_000))
        XCTAssertTrue(manager.delete(url))
        XCTAssertTrue(manager.list().isEmpty)
    }

    // MARK: - 自动备份

    func testAutoBackupRunsWhenNeverDone() {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let url = manager.autoBackupIfNeeded(now: now)
        XCTAssertNotNil(url, "从没备份过应当执行一次")
        XCTAssertTrue(manager.loadMeta().lastAutoAt > 0, "要记下执行时间")
    }

    func testAutoBackupSkipsWithinInterval() {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        _ = manager.autoBackupIfNeeded(now: now)

        XCTAssertNil(
            manager.autoBackupIfNeeded(now: now.addingTimeInterval(3600)),
            "一小时内不应重复备份"
        )
        XCTAssertNotNil(
            manager.autoBackupIfNeeded(now: now.addingTimeInterval(25 * 3600)),
            "超过 24 小时应当再备份一次"
        )
    }

    func testAutoBackupRespectsToggle() {
        manager.setAutoEnabled(false)
        XCTAssertFalse(manager.autoEnabled)
        XCTAssertNil(manager.autoBackupIfNeeded(now: Date(timeIntervalSince1970: 1_766_000_000)))
        XCTAssertTrue(manager.list().isEmpty)

        manager.setAutoEnabled(true)
        XCTAssertNotNil(manager.autoBackupIfNeeded(now: Date(timeIntervalSince1970: 1_766_000_000)))
    }

    func testMetaIsPersistedAcrossInstances() {
        manager.setAutoEnabled(false)
        let another = BackupManager(container: container, appVersion: "2.1.64")
        XCTAssertFalse(another.autoEnabled, "开关要落盘，而不是只存在内存里")
    }

    // MARK: - 恢复的两阶段与失败语义

    /// 路径越界必须在**动真实数据之前**被拦住：
    /// 一个包里同时有合法条目和越界条目时，合法条目也不能先被写进去。
    func testTraversalIsRejectedBeforeTouchingData() throws {
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try Data("原始内容".utf8).write(to: container.appendingPathComponent("settings.json"))

        let archive = ZipArchive.write([
            ZipArchive.Entry(path: "manifest.json",
                             data: Data(#"{"schemaVersion":1,"fileCount":2}"#.utf8)),
            ZipArchive.Entry(path: "settings.json", data: Data("新内容".utf8)),
            ZipArchive.Entry(path: "../evil.txt", data: Data("x".utf8)),
        ])
        let url = backupsDir.appendingPathComponent("mixed.zip")
        try archive.write(to: url)

        XCTAssertThrowsError(try manager.restore(url))
        let kept = try Data(contentsOf: container.appendingPathComponent("settings.json"))
        XCTAssertEqual(String(decoding: kept, as: UTF8.self), "原始内容",
                       "有越界条目时，合法条目也不该被写入")
    }

    /// 成功恢复后不该留下临时目录
    func testStagingDirectoryIsCleanedUp() throws {
        let url = try manager.create(now: Date(timeIntervalSince1970: 1_766_000_500))
        _ = try manager.restore(url, now: Date(timeIntervalSince1970: 1_766_000_600))

        let leftovers = (try? FileManager.default.contentsOfDirectory(
            at: container, includingPropertiesForKeys: nil
        ))?.filter { $0.lastPathComponent.hasPrefix(".restore-staging-") } ?? []
        XCTAssertTrue(leftovers.isEmpty, "应清理临时目录")
    }

    /// 恢复失败时的错误信息必须说清三件事：已恢复几个、哪一步失败、怎么回滚
    func testPartialRestoreErrorMessage() throws {
        let safety = URL(fileURLWithPath: "/tmp/backup.zip")
        let error = BackupManager.RestoreError.partial(
            restored: 3, total: 10, failure: "data/notes.txt：磁盘已满", safetyBackup: safety
        )
        let message = try XCTUnwrap(error.errorDescription)

        XCTAssertTrue(message.contains("3"), "要说已恢复几个")
        XCTAssertTrue(message.contains("10"), "要说总共几个")
        XCTAssertTrue(message.contains("data/notes.txt"), "要说哪一步失败")
        XCTAssertTrue(message.contains("半恢复"), "要明确提示当前状态")
        XCTAssertTrue(message.contains("回滚"), "要告诉用户怎么退回去")
    }

    /// 一个都没恢复成功时，文案要说明「容器未被改动」
    func testPartialRestoreMessageWhenNothingRestored() throws {
        let error = BackupManager.RestoreError.partial(
            restored: 0, total: 5, failure: "第一个文件就失败", safetyBackup: nil
        )
        let message = try XCTUnwrap(error.errorDescription)
        XCTAssertTrue(message.contains("没有被改动"))
        XCTAssertTrue(message.contains("没能生成"), "没备份成功也要说清楚")
    }

    /// 恢复成功后，文件内容应与备份里一致（两阶段不能把内容弄丢）
    func testTwoPhaseRestoreKeepsContent() throws {
        try Data("备份里的内容".utf8).write(to: container.appendingPathComponent("notes.txt"))
        let url = try manager.create(now: Date(timeIntervalSince1970: 1_766_000_700))

        try Data("被改坏的内容".utf8).write(to: container.appendingPathComponent("notes.txt"))
        let outcome = try manager.restore(url, now: Date(timeIntervalSince1970: 1_766_000_800))
        XCTAssertTrue(outcome.ok)

        let restored = try Data(contentsOf: container.appendingPathComponent("notes.txt"))
        XCTAssertEqual(String(decoding: restored, as: UTF8.self), "备份里的内容")
    }
}
