//
//  waterUITests.swift
//  waterUITests
//
//  Created by 瀧澤孔介 on 2025/07/07.
//

import XCTest

final class waterUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    @MainActor
    func testOnboardingFlow() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP"
        ]
        app.launch()
        sleep(3)

        // Phase 0: Welcome
        let s0 = XCTAttachment(screenshot: app.screenshot())
        s0.name = "Phase0_Welcome"; s0.lifetime = .keepAlways; add(s0)

        let beginBtn = app.buttons["はじめる"].firstMatch
        XCTAssertTrue(beginBtn.waitForExistence(timeout: 10), "はじめるボタンが見つかりません")
        beginBtn.tap()
        sleep(2)

        // Phase 1: Features
        let s1 = XCTAttachment(screenshot: app.screenshot())
        s1.name = "Phase1_Features"; s1.lifetime = .keepAlways; add(s1)

        let nextBtn = app.buttons["次へ"].firstMatch
        XCTAssertTrue(nextBtn.waitForExistence(timeout: 5), "次へボタンが見つかりません")
        nextBtn.tap()
        sleep(2)

        // Phase 2: Terms
        let s2 = XCTAttachment(screenshot: app.screenshot())
        s2.name = "Phase2_Terms"; s2.lifetime = .keepAlways; add(s2)
    }

    @MainActor
    func testOnboardingIntroSequence() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP"
        ]
        app.launch()

        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        usleep(300_000)
        capture("Intro_00_Black")

        usleep(1_500_000)
        capture("Intro_01_Start")

        usleep(350_000)
        capture("Intro_02_Peek")

        usleep(300_000)
        capture("Intro_03_BlinkBack")

        usleep(900_000)
        capture("Intro_04_OpenWide")

        usleep(1_000_000)
        capture("Intro_05_Welcome")
    }

    @MainActor
    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            // This measures how long it takes to launch your application.
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }

    @MainActor
    func testPostSheetCloseWithSingleTapWhileKeyboardVisible() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-terms_agreed_v1", "YES",
            "-AppleLanguages", "(ja)",
            "-AppleLocale", "ja_JP"
        ]
        app.launch()

        let postButton = app.buttons["つぶやく"].firstMatch
        XCTAssertTrue(postButton.waitForExistence(timeout: 12), "投稿ボタンが見つかりません")
        postButton.tap()

        let closeButton = app.buttons["閉じる"].firstMatch
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5), "閉じるボタンが見つかりません")

        // TextEditorの自動フォーカスでキーボード表示される想定（表示待ち）
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)

        closeButton.tap()

        // 1タップで投稿シートが閉じること
        XCTAssertFalse(closeButton.waitForExistence(timeout: 1.2), "1回目タップ後もシートが閉じていません")
    }
}
