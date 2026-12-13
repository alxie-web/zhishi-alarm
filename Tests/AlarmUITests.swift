import XCTest
import AVFoundation

final class AlarmUITests: XCTestCase {
    @MainActor private func launch() throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("在模拟器运行，避免修改真机闹钟。")
        #endif
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["添加"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor private func create(in app: XCUIApplication, name: String) {
        app.buttons["添加"].tap()
        let field = app.textFields["闹钟名称"]
        field.tap()
        field.typeText(name)
        app.buttons["保存"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["允许", "Allow", "OK", "好"])).firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
    }

    @MainActor private func delete(_ row: XCUIElement, in app: XCUIApplication) {
        row.tap()
        let button = app.buttons["删除闹钟"]
        for _ in 0..<4 where !button.isHittable { app.swipeUp() }
        button.tap()
        app.buttons["删除"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 8))
    }

    @MainActor func testCreatePreviewDisableAndDelete() throws {
        let app = try launch()
        let marker = String(UUID().uuidString.prefix(6))
        create(in: app, name: marker)
        let match = NSPredicate(format: "label CONTAINS %@", marker)
        let row = app.buttons.matching(match).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let toggle = app.switches.matching(match).firstMatch
        XCTAssertTrue(toggle.exists)
        toggle.tap()
        row.tap()
        app.buttons["试听铃声"].tap()
        XCTAssertTrue(app.buttons["停止试听"].exists)
        app.buttons["停止试听"].tap()
        app.buttons["取消"].tap()
        delete(row, in: app)
    }

    @MainActor func testSpecificDateAlarmRoundTrip() throws {
        let app = try launch()
        app.buttons["添加"].tap()
        app.buttons["指定日期"].tap()
        let date = app.datePickers["alarmDate"]
        XCTAssertTrue(date.waitForExistence(timeout: 3))
        let holiday = app.switches["国务院放假期间停响"]
        XCTAssertEqual(holiday.value as? String, "0")
        let marker = UUID().uuidString.prefix(6)
        let name = app.textFields["闹钟名称"]
        name.tap()
        name.typeText(String(marker))
        app.buttons["保存"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS '仅一次'", String(marker))).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.buttons["指定日期"].isSelected)
        XCTAssertTrue(date.exists)
        XCTAssertEqual(holiday.value as? String, "0")
        app.buttons["取消"].tap()
        delete(row, in: app)
    }

    @MainActor func testSystemBookingWhenAuthorized() throws {
        let app = try launch()
        let marker = String(UUID().uuidString.prefix(6))
        create(in: app, name: marker)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", marker)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        defer { delete(row, in: app) }
        if app.buttons["前往系统设置"].exists {
            XCTAssertTrue(app.staticTexts["需要系统闹钟权限才能响铃。"].exists)
            throw XCTSkip("模拟器未授予 AlarmKit 权限，无法验证系统排程。")
        }
        let booked = NSPredicate(format: "label CONTAINS %@", "已排至")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: booked, object: row)], timeout: 25), .completed)
    }

    @MainActor func testMusicRowInExistingAlarm() throws {
        let app = try launch()
        let marker = String(UUID().uuidString.prefix(6))
        create(in: app, name: marker)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", marker)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.navigationBars["编辑闹钟"].waitForExistence(timeout: 3))
        let music = app.buttons["openMusic"]
        for x in [0.08, 0.5, 0.92] {
            music.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
            XCTAssertTrue(app.navigationBars["选择铃声"].waitForExistence(timeout: 3))
            XCTAssertTrue(app.buttons["tone-dawn"].exists)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(music.waitForExistence(timeout: 3))
        }
        app.buttons["取消"].tap()
        delete(row, in: app)
    }

    @MainActor func testMusicLibrarySelectionAndImportEntry() throws {
        let app = try launch()
        app.buttons["添加"].tap()
        let music = app.buttons["openMusic"]
        // Tap the value side, then the label side on a second visit.
        music.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["从「文件」选择"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["从音乐资料库选择"].exists)
        let first = app.buttons["tone-dawn"]
        let second = app.buttons["tone-joy"]
        first.tap()
        second.tap()
        XCTAssertTrue(second.isSelected)
        let playing = NSPredicate(format: "value == %@", "正在试听")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: playing, object: second)], timeout: 5), .completed)
        XCTAssertFalse(first.isSelected)
        second.tap()
        XCTAssertFalse(second.value as? String == "正在试听")
        first.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(music.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["试听铃声"].exists)
        music.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(first.value as? String == "正在试听")
    }

    func testImportedAudioUsesSelectedPassageAndSurvivesSourceRemoval() async throws {
        // The fixture is silent for the first two seconds, then plays a tone for 31 seconds.
        for ext in ["wav", "m4a"] {
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "." + ext)
            defer { try? FileManager.default.removeItem(at: url) }
            let sampleRate = 22050
            let settings: [String: Any] = ext == "wav"
                ? [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                   AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1]
                : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1]
            do {
                let file = try AVAudioFile(forWriting: url, settings: settings)
                let chunk = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(sampleRate)))
                chunk.frameLength = chunk.frameCapacity
                let channel = try XCTUnwrap(chunk.floatChannelData?[0])
                for second in 0..<33 {
                    for i in 0..<sampleRate {
                        channel[i] = second < 2 ? 0 : Float(0.4 * sin(Double(i) * 2 * .pi * 500 / Double(sampleRate)))
                    }
                    try file.write(from: chunk)
                }
            }
            let source = ImportSource(url: url, name: "本机选曲测试")
            let duration = try await MusicImport.duration(url)
            XCTAssertGreaterThan(duration, 32)
            let clip = try await MusicImport.render(source, from: 3)
            let output = try XCTUnwrap(clip.url)
            defer { try? FileManager.default.removeItem(at: output) }
            try FileManager.default.removeItem(at: url)
            let file = try AVAudioFile(forReading: output)
            XCTAssertEqual(Double(file.length) / file.processingFormat.sampleRate, 28, accuracy: 0.05)
            let first = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
            try file.read(into: first)
            let samples = try XCTUnwrap(first.floatChannelData?[0])
            XCTAssertGreaterThan((0..<Int(first.frameLength)).map { abs(samples[$0]) }.max() ?? 0, 0.15)
            let player = try AVAudioPlayer(contentsOf: output)
            XCTAssertTrue(player.prepareToPlay())
        }
    }
}
