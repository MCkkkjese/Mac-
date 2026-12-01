// SmartZhuyin：中英自動判斷的整合測試（實際把按鍵送進 KeyHandler）
import XCTest

@testable import McBopomofo

class SmartZhuyinTests: XCTestCase {
    var handler = KeyHandler()
    private var saved: (Bool, KeyboardLayout, Bool, Bool, Bool) = (true, .standard, false, false, false)

    override func setUpWithError() throws {
        saved = (
            Preferences.smartChineseEnglishEnabled, Preferences.keyboardLayout,
            Preferences.associatedPhrasesEnabled, Preferences.chineseConversionEnabled,
            Preferences.switchInputSourceUponShiftLetterKeyComboEnabled
        )
        Preferences.smartChineseEnglishEnabled = true
        Preferences.keyboardLayout = .standard
        Preferences.associatedPhrasesEnabled = false
        Preferences.chineseConversionEnabled = false
        Preferences.switchInputSourceUponShiftLetterKeyComboEnabled = false
        LanguageModelManager.loadDataModels()
        handler = KeyHandler()
        handler.inputMode = .bopomofo
        handler.syncWithPreferences()
    }

    override func tearDownWithError() throws {
        Preferences.smartChineseEnglishEnabled = saved.0
        Preferences.keyboardLayout = saved.1
        Preferences.associatedPhrasesEnabled = saved.2
        Preferences.chineseConversionEnabled = saved.3
        Preferences.switchInputSourceUponShiftLetterKeyComboEnabled = saved.4
    }

    /// 依序送出按鍵；回傳「已送出的文字」與「目前組字區」
    @discardableResult
    func type(_ keys: String, state: inout InputState) -> String {
        var committed = ""
        var current = state
        defer { state = current }
        for ch in keys {
            let key = String(ch)
            let code: UInt16 = ch == "⌫" ? 8 : ch == "⏎" ? 13 : charCode(key)
            let text = ch == "⌫" ? "\u{8}" : ch == "⏎" ? "\r" : key
            let keyCode: UInt16 = ch == "⌫" ? 51 : ch == "⏎" ? KeyCode.enter.rawValue : 0
            let input = KeyHandlerInput(
                inputText: text, keyCode: keyCode, charCode: code, flags: [], isVerticalMode: false)
            handler.handle(input: input, state: current) { newState in
                if let c = newState as? InputState.Committing { committed += c.poppedText }
                current = newState
            } errorCallback: {}
        }
        return committed
    }

    func composing(_ state: InputState) -> String {
        (state as? InputState.NotEmpty)?.composingBuffer ?? ""
    }

    func testEnglishWordIsDetected() {
        var state: InputState = InputState.Empty()
        let out = type("hello ", state: &state)
        XCTAssertEqual(out, "hello ")
        XCTAssertTrue(state is InputState.Empty, "\(state)")
    }

    func testEnglishWhileTypingShowsLetters() {
        var state: InputState = InputState.Empty()
        type("hel", state: &state)
        XCTAssertEqual(composing(state), "hel")
    }

    func testChineseStillWorks() {
        var state: InputState = InputState.Empty()
        let out = type("su3cl3", state: &state)
        XCTAssertEqual(out, "")
        XCTAssertEqual(composing(state), "你好")
    }

    func testChineseThenEnglishCommitsChineseFirst() {
        var state: InputState = InputState.Empty()
        let out = type("ji3m/4iphone⏎", state: &state)
        XCTAssertEqual(out, "我用iphone")
    }

    func testWordWithNoFirstToneOnSpace() {
        var state: InputState = InputState.Empty()
        XCTAssertEqual(type("go ", state: &state), "go ")
    }

    func testFirstToneChineseOnSpace() {
        var state: InputState = InputState.Empty()
        type("rup ", state: &state)  // ㄐㄧㄣ → 今/金…
        XCTAssertFalse(composing(state).isEmpty)
        XCTAssertFalse(composing(state).contains("rup"))
    }

    func testUppercaseStartsEnglish() {
        var state: InputState = InputState.Empty()
        XCTAssertEqual(type("Hi ", state: &state), "Hi ")
    }

    func testBackspaceBackToZhuyin() {
        var state: InputState = InputState.Empty()
        type("he", state: &state)  // ㄘ + ㄍ → 英文 "he"
        XCTAssertEqual(composing(state), "he")
        type("⌫", state: &state)  // 剩 h → 回到注音 ㄘ
        XCTAssertEqual(composing(state), "ㄘ")
        type("8 ", state: &state)  // ㄘㄚ → 擦
        XCTAssertFalse(composing(state).isEmpty)
        XCTAssertFalse(composing(state).contains("h"))
    }

    func testShiftTapTurnsPendingZhuyinIntoEnglish() {
        var state: InputState = InputState.Empty()
        type("up", state: &state)  // ㄧㄣ
        XCTAssertEqual(composing(state), "ㄧㄣ")
        XCTAssertTrue(handler.smartToggle(stateCallback: { state = $0 }))
        XCTAssertEqual(composing(state), "up")
    }

    // MARK: 文字替代

    func withReplacements(_ lines: String, _ body: () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smartzhuyin-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? lines.write(to: dir.appendingPathComponent("text-replacements.txt"), atomically: true, encoding: .utf8)
        setenv("SMARTZHUYIN_DATA_DIR", dir.path, 1)
        Thread.sleep(forTimeInterval: 3.2)  // 讓查詢快取過期，重新讀檔
        defer {
            unsetenv("SMARTZHUYIN_DATA_DIR")
            try? FileManager.default.removeItem(at: dir)
        }
        body()
    }

    func testTextReplacementEnglishShortcut() {
        withReplacements("addr\t台北市測試路1號\nomw\tOn my way!\n") {
            var state: InputState = InputState.Empty()
            XCTAssertEqual(type("addr ", state: &state), "台北市測試路1號 ")
            XCTAssertEqual(type("OMW⏎", state: &state), "On my way!")
            XCTAssertEqual(type("hello ", state: &state), "hello ")
        }
    }

    func testTextReplacementShortcutThatLooksLikeZhuyin() {
        // ji = ㄨㄛ 是合法注音，但因為是使用者設定的捷徑，空白鍵時優先替換
        withReplacements("ji\t我的信箱\n") {
            var state: InputState = InputState.Empty()
            XCTAssertEqual(type("ji ", state: &state), "我的信箱 ")
        }
    }

    func testTextReplacementChineseShortcutOnEnter() {
        withReplacements("你好\t您好，很高興認識你\n") {
            var state: InputState = InputState.Empty()
            XCTAssertEqual(type("su3cl3⏎", state: &state), "您好，很高興認識你")
        }
    }

    // MARK: 中英快速切換

    func testEnglishThenZhuyinWithoutSpace() {
        var state: InputState = InputState.Empty()
        let out = type("iphoneji3", state: &state)
        XCTAssertEqual(out, "iphone")
        XCTAssertEqual(composing(state), "我")
    }

    func testChineseEnglishChineseInOneGo() {
        var state: InputState = InputState.Empty()
        let out = type("ji3m/4iphoneji3", state: &state)
        XCTAssertEqual(out, "我用iphone")
        XCTAssertEqual(composing(state), "我")
    }

    func testSplitPrefersKnownEnglishWord() {
        Thread.sleep(forTimeInterval: 1.5)  // 等英文字典在背景載入完
        var state: InputState = InputState.Empty()
        let out = type("hellosu3", state: &state)
        XCTAssertEqual(out, "hello")
        XCTAssertEqual(composing(state), "你")
    }

    func testEnglishWithDigitsStaysEnglish() {
        var state: InputState = InputState.Empty()
        XCTAssertEqual(type("win7 ", state: &state), "win7 ")
    }

    func testMp3IsAmbiguousAndStaysChinese() {
        // mp = ㄩㄣ，mp3 = ㄩㄣˇ（允）是合法注音，維持中文；要打 mp3 可先單按 Shift
        var state: InputState = InputState.Empty()
        type("mp3", state: &state)
        XCTAssertFalse(composing(state).contains("mp"))
    }

    func testEnglishWordThenPunctuation() {
        var state: InputState = InputState.Empty()
        XCTAssertEqual(type("go, ", state: &state), "go, ")
    }

    func testEnglishWordThenEnter() {
        var state: InputState = InputState.Empty()
        XCTAssertEqual(type("go⏎", state: &state), "go")
    }

    func testLettersWithImpossibleToneBecomeEnglish() {
        var state: InputState = InputState.Empty()
        XCTAssertEqual(type("go3 ", state: &state), "go3 ")
    }

    func testChineseWithSymbolKeysStillChinese() {
        var state: InputState = InputState.Empty()
        type("5j/ ru84", state: &state)  // 中 架
        XCTAssertEqual(composing(state).count, 2)
        XCTAssertFalse(composing(state).contains("j"))
    }
}
