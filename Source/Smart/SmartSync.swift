// 智慧注音：自動同步
//
// 兩個來源，只讀取、不修改：
//   1. Mac 內建注音學過的詞  ~/Library/Dictionaries/DynamicPhraseLexicon_zh_Hant_zhuyin.db
//      → 寫進使用者詞彙檔 data.txt 的「匯入段落」（重新同步會整段覆蓋，使用者自己加的詞保留）
//   2. 文字替代（會透過 iCloud 和 iPhone 同步）  ~/Library/KeyboardServices/TextReplacements.db
//      → 寫成 text-replacements.txt，輸入法打字時套用
//
// 這個檔案同時編進「輸入法本體」和「智慧注音」管理工具。
// 輸入法每次被切換使用時呼叫 syncIfNeeded()：來源檔案沒變就什麼都不做。

import Foundation
import SQLite3

@objc(SmartSync)
public final class SmartSync: NSObject {
    // MARK: 路徑與設定

    static let imeBundleID = "org.smartzhuyin.inputmethod.SmartZhuyin"
    static let autoSyncKey = "SmartAutoSyncEnabled"
    static let lastSyncDateKey = "SmartLastSyncDate"
    static let lastSyncWordsKey = "SmartLastSyncWords"
    static let lastSyncReplacementsKey = "SmartLastSyncReplacements"
    static let lastSyncErrorKey = "SmartLastSyncError"
    static let lastSyncSignatureKey = "SmartLastSyncSignature"

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var dataFolder: URL {
        // 測試時可用環境變數指到別的資料夾，避免動到真的詞彙檔
        if let dir = ProcessInfo.processInfo.environment["SMARTZHUYIN_DATA_DIR"] { return URL(fileURLWithPath: dir) }
        return home.appendingPathComponent("Library/Application Support/SmartZhuyin")
    }
    @objc public static var dataFolderPath: String { dataFolder.path }
    static var userPhrasesFile: URL { dataFolder.appendingPathComponent("data.txt") }
    static var replacementsFile: URL { dataFolder.appendingPathComponent("text-replacements.txt") }
    static var appleLexiconURL: URL {
        if let p = ProcessInfo.processInfo.environment["SMARTZHUYIN_APPLE_LEXICON"] { return URL(fileURLWithPath: p) }
        return home.appendingPathComponent("Library/Dictionaries/DynamicPhraseLexicon_zh_Hant_zhuyin.db")
    }
    static var textReplacementsURL: URL {
        if let p = ProcessInfo.processInfo.environment["SMARTZHUYIN_TEXT_REPLACEMENTS"] { return URL(fileURLWithPath: p) }
        return home.appendingPathComponent("Library/KeyboardServices/TextReplacements.db")
    }

    static let importBegin = "# ===== 以下由「智慧注音」自動同步自 Mac 內建注音（每次同步會整段覆蓋，請勿在此段內手動加詞）====="
    static let importEnd = "# ===== 同步段落結束 ====="
    private static let legacyImportBegin = "# ===== 以下由「智慧注音」工具匯入自 Mac 內建注音"
    private static let legacyImportEnd = "# ===== 匯入段落結束 ====="

    // 設定存在輸入法的偏好設定網域，輸入法和管理工具兩邊都讀得到
    static func pref(_ key: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, imeBundleID as CFString)
    }
    static func setPref(_ key: String, _ value: Any?) {
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList?, imeBundleID as CFString)
        CFPreferencesAppSynchronize(imeBundleID as CFString)
    }
    @objc public static var autoSyncEnabled: Bool {
        get { (pref(autoSyncKey) as? Bool) ?? true }
        set { setPref(autoSyncKey, newValue) }
    }

    // MARK: 同步

    public struct Result {
        public var lexiconRows = 0
        public var words: [(String, String)] = []
        public var replacements: [(String, String)] = []
        public var notes: [String] = []
    }

    private static let queue = DispatchQueue(label: "SmartSync")
    private static var lastCheck = Date.distantPast

    /// 輸入法啟用時呼叫：至少間隔 30 秒，來源檔沒變就跳過；在背景執行，不會卡打字
    @objc public static func syncIfNeeded() {
        guard autoSyncEnabled else { return }
        queue.async {
            guard Date().timeIntervalSince(lastCheck) > 30 else { return }
            lastCheck = Date()
            let sig = sourceSignature()
            if sig == pref(lastSyncSignatureKey) as? String,
               FileManager.default.fileExists(atPath: replacementsFile.path) { return }
            _ = try? syncNow()
        }
    }

    /// 立即同步（管理工具的按鈕也是呼叫這個）
    @discardableResult
    public static func syncNow() throws -> Result {
        var r = Result()
        var errors: [String] = []
        do {
            let (rows, words) = try readAppleLexicon()
            r.lexiconRows = rows
            r.words = words
            try writeImportedWords(words)
        } catch {
            errors.append("內建注音：\(error.localizedDescription)")
        }
        do {
            r.replacements = try readTextReplacements()
            try writeReplacements(r.replacements)
        } catch {
            errors.append("文字替代：\(error.localizedDescription)")
        }
        setPref(lastSyncDateKey, Date())
        setPref(lastSyncWordsKey, r.words.count)
        setPref(lastSyncReplacementsKey, r.replacements.count)
        setPref(lastSyncErrorKey, errors.isEmpty ? nil : errors.joined(separator: "\n"))
        setPref(lastSyncSignatureKey, sourceSignature())
        r.notes = errors
        if r.words.isEmpty && r.replacements.isEmpty && !errors.isEmpty {
            throw NSError(domain: "SmartSync", code: 9, userInfo: [NSLocalizedDescriptionKey: errors.joined(separator: "\n")])
        }
        return r
    }

    /// 來源檔（含 SQLite 的 -wal）的修改時間與大小，用來判斷有沒有更新
    static func sourceSignature() -> String {
        var parts: [String] = []
        for base in [appleLexiconURL, textReplacementsURL] {
            for suffix in ["", "-wal"] {
                let path = base.path + suffix
                if let a = try? FileManager.default.attributesOfItem(atPath: path) {
                    let t = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                    let s = (a[.size] as? NSNumber)?.intValue ?? 0
                    parts.append("\(path)|\(t)|\(s)")
                }
            }
        }
        return parts.joined(separator: ";")
    }

    // MARK: 讀 SQLite（先複製到暫存資料夾再讀，絕不動原檔）

    private static func withCopiedDatabase<T>(_ url: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw err(1, "找不到資料檔（可能從沒使用過）。")
        }
        let tmp = fm.temporaryDirectory.appendingPathComponent("smartzhuyin-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let copy = tmp.appendingPathComponent("copy.db")
        try fm.copyItem(at: url, to: copy)
        for ext in ["-wal", "-shm"] {
            let side = URL(fileURLWithPath: url.path + ext)
            if fm.fileExists(atPath: side.path) {
                try fm.copyItem(at: side, to: URL(fileURLWithPath: copy.path + ext))
            }
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            throw err(2, "無法開啟資料檔。")
        }
        defer { sqlite3_close(db) }
        return try body(db)
    }

    private static func err(_ code: Int, _ msg: String) -> NSError {
        NSError(domain: "SmartSync", code: code, userInfo: [NSLocalizedDescriptionKey: msg])
    }

    private static func blobUTF16(_ stmt: OpaquePointer, _ col: Int32) -> String {
        guard let p = sqlite3_column_blob(stmt, col) else { return "" }
        let data = Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, col)))
        return String(data: data, encoding: .utf16LittleEndian) ?? ""
    }

    private static func text(_ stmt: OpaquePointer, _ col: Int32) -> String? {
        guard let p = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: p)
    }

    /// Mac 內建注音學過的詞 → [(詞, 讀音)]，只收兩個字以上
    static func readAppleLexicon() throws -> (Int, [(String, String)]) {
        try withCopiedDatabase(appleLexiconURL) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT Reading, Surface, Syllables, WordLengths FROM Words ORDER BY Seed DESC", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                throw err(3, "資料格式和預期不同（macOS 可能改版了）。")
            }
            defer { sqlite3_finalize(stmt) }
            var rows = 0
            var words: [(String, String)] = []
            var seen = Set<String>()
            while sqlite3_step(stmt) == SQLITE_ROW {
                rows += 1
                let reading = Array(blobUTF16(stmt, 0)), surface = Array(blobUTF16(stmt, 1))
                let sylLens = blobUTF16(stmt, 2).unicodeScalars.map { Int($0.value) - 48 }
                let wordLens = blobUTF16(stmt, 3).unicodeScalars.map { Int($0.value) - 48 }
                var syllables: [String] = []
                var i = 0
                for n in sylLens {
                    guard n > 0, i + n <= reading.count else { break }
                    // Apple 用 ˉ 標一聲，小麥一聲不標
                    syllables.append(String(reading[i..<i + n]).replacingOccurrences(of: "ˉ", with: ""))
                    i += n
                }
                guard i == reading.count, syllables.count == surface.count,
                      wordLens.allSatisfy({ $0 > 0 }), wordLens.reduce(0, +) == surface.count else { continue }
                var pos = 0
                for len in wordLens {
                    defer { pos += len }
                    guard len >= 2 else { continue }
                    let word = String(surface[pos..<pos + len])
                    let read = syllables[pos..<pos + len].joined(separator: "-")
                    if seen.insert(word + " " + read).inserted { words.append((word, read)) }
                }
            }
            return (rows, words)
        }
    }

    /// 文字替代 → [(捷徑, 片語)]，排除已刪除的
    static func readTextReplacements() throws -> [(String, String)] {
        try withCopiedDatabase(textReplacementsURL) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT ZSHORTCUT, ZPHRASE FROM ZTEXTREPLACEMENTENTRY WHERE IFNULL(ZWASDELETED,0)=0 ORDER BY ZTIMESTAMP", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                throw err(3, "資料格式和預期不同（macOS 可能改版了）。")
            }
            defer { sqlite3_finalize(stmt) }
            var out: [(String, String)] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let s = text(stmt, 0), let p = text(stmt, 1), !s.isEmpty, !p.isEmpty else { continue }
                out.append((s, p))
            }
            return out
        }
    }

    // MARK: 寫檔

    static func writeImportedWords(_ words: [(String, String)]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dataFolder, withIntermediateDirectories: true)
        var t = (try? String(contentsOf: userPhrasesFile, encoding: .utf8)) ?? ""
        let original = t
        t = removeSection(t, begin: importBegin, end: importEnd)
        t = removeSection(t, begin: legacyImportBegin, end: legacyImportEnd)
        if !t.isEmpty && !t.hasSuffix("\n") { t += "\n" }
        t += importBegin + "\n# 共 \(words.count) 個詞\n"
        for (w, r) in words { t += "\(w) \(r)\n" }
        t += importEnd + "\n"
        // 內容沒變就不寫，避免輸入法無謂地重新載入詞庫
        if t != original { try t.write(to: userPhrasesFile, atomically: true, encoding: .utf8) }
    }

    private static func removeSection(_ text: String, begin: String, end: String) -> String {
        var t = text
        guard let b = t.range(of: begin) else { return t }
        // 從開始標記所在那一行開頭，刪到結束標記那一行（含換行）；找不到結束標記就刪到檔尾
        let lineStart = t[..<b.lowerBound].lastIndex(of: "\n").map { t.index(after: $0) } ?? t.startIndex
        var removeEnd = t.endIndex
        if let e = t.range(of: end, range: b.upperBound..<t.endIndex) {
            removeEnd = e.upperBound
            if removeEnd < t.endIndex, t[removeEnd] == "\n" { removeEnd = t.index(after: removeEnd) }
        }
        t.removeSubrange(lineStart..<removeEnd)
        return t
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r")
    }

    private static func unescape(_ s: String) -> String {
        var out = ""
        var it = s.makeIterator()
        while let c = it.next() {
            guard c == "\\", let n = it.next() else { out.append(c); continue }
            switch n {
            case "n": out.append("\n")
            case "t": out.append("\t")
            case "r": out.append("\r")
            default: out.append(n)
            }
        }
        return out
    }

    static func writeReplacements(_ items: [(String, String)]) throws {
        try FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true)
        var t = "# 自動同步自 macOS「文字替代」（和 iPhone 透過 iCloud 同步）。請到 系統設定 → 鍵盤 → 文字替代 修改，這裡改了會被覆蓋。\n"
        for (s, p) in items { t += escape(s) + "\t" + escape(p) + "\n" }
        try t.write(to: replacementsFile, atomically: true, encoding: .utf8)
    }

    // MARK: 打字時查詢文字替代（輸入法用）

    private static var cache: [String: String] = [:]
    private static var cacheMTime: Date?
    private static var cacheCheckedAt = Date.distantPast
    private static let cacheLock = NSLock()

    /// 捷徑 → 片語；不分大小寫。找不到回傳 nil
    @objc public static func replacement(forShortcut shortcut: String) -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if Date().timeIntervalSince(cacheCheckedAt) > 3 {
            cacheCheckedAt = Date()
            let mtime = (try? FileManager.default.attributesOfItem(atPath: replacementsFile.path))?[.modificationDate] as? Date
            if mtime != cacheMTime {
                cacheMTime = mtime
                cache = loadReplacements()
            }
        }
        return cache[shortcut.lowercased()]
    }

    static func loadReplacements() -> [String: String] {
        guard let t = try? String(contentsOf: replacementsFile, encoding: .utf8) else { return [:] }
        var m: [String: String] = [:]
        for line in t.split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix("#") {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            m[unescape(String(parts[0])).lowercased()] = unescape(String(parts[1]))
        }
        return m
    }
}
