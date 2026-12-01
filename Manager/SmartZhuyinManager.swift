// 智慧注音 管理工具：放在「應用程式」資料夾，讓使用者找得到輸入法、安裝/更新/移除它。
// 編譯：Manager/build_manager.sh
import AppKit
import Carbon
import SwiftUI

let kIMEBundleID = "org.smartzhuyin.inputmethod.SmartZhuyin"
let kIMEModeID = kIMEBundleID + ".Bopomofo"
let kIMEFileName = "SmartZhuyin.app"
let kSmartPrefKey = "SmartChineseEnglishEnabled"

var installedURL: URL {
    FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Input Methods/\(kIMEFileName)")
}

var bundledURL: URL? { Bundle.main.url(forResource: "SmartZhuyin", withExtension: "app") }

func version(of url: URL) -> String? {
    guard let b = Bundle(url: url) else { return nil }
    let v = b.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    let build = b.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    return "\(v)（\(build)）"
}

/// 系統裡屬於智慧注音的輸入來源
func ourInputSources() -> [TISInputSource] {
    let filter = [kTISPropertyBundleID as String: kIMEBundleID] as CFDictionary
    guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] else { return [] }
    return list
}

func sourceID(_ s: TISInputSource) -> String {
    guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceID) else { return "" }
    return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
}

/// 結束正在執行的智慧注音（只認我們的 bundle id，不會誤殺其他輸入法）
func terminateRunningIME() {
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: kIMEBundleID) {
        app.forceTerminate()
    }
    Thread.sleep(forTimeInterval: 0.5)
}


final class Model: ObservableObject {
    @Published var installedVersion: String? = nil
    @Published var message = ""
    @Published var smartEnabled: Bool = true {
        didSet { writeSmartPref(smartEnabled) }
    }
    @Published var autoSync: Bool = SmartSync.autoSyncEnabled {
        didSet { if SmartSync.autoSyncEnabled != autoSync { SmartSync.autoSyncEnabled = autoSync } }
    }
    @Published var syncStatus = ""

    init() { refresh() }

    func refresh() {
        installedVersion = FileManager.default.fileExists(atPath: installedURL.path) ? version(of: installedURL) : nil
        let v = CFPreferencesCopyAppValue(kSmartPrefKey as CFString, kIMEBundleID as CFString) as? Bool
        if smartEnabled != (v ?? true) { smartEnabled = v ?? true }
        if autoSync != SmartSync.autoSyncEnabled { autoSync = SmartSync.autoSyncEnabled }
        if let d = SmartSync.pref(SmartSync.lastSyncDateKey) as? Date {
            let df = DateFormatter(); df.dateFormat = "M/d HH:mm"
            let w = SmartSync.pref(SmartSync.lastSyncWordsKey) as? Int ?? 0
            let r = SmartSync.pref(SmartSync.lastSyncReplacementsKey) as? Int ?? 0
            syncStatus = "上次同步：\(df.string(from: d))　常用詞 \(w) 個、文字替代 \(r) 筆"
            if let e = SmartSync.pref(SmartSync.lastSyncErrorKey) as? String { syncStatus += "\n⚠️ \(e)" }
        } else {
            syncStatus = "還沒同步過"
        }
    }

    func writeSmartPref(_ on: Bool) {
        CFPreferencesSetAppValue(kSmartPrefKey as CFString, on as CFBoolean, kIMEBundleID as CFString)
        CFPreferencesAppSynchronize(kIMEBundleID as CFString)
    }

    func install() {
        guard let src = bundledURL else { message = "❌ 工具裡找不到輸入法檔案，請重新編譯工具。"; return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: installedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let existed = fm.fileExists(atPath: installedURL.path)
            if existed {
                terminateRunningIME()
                try fm.removeItem(at: installedURL)
            }
            try fm.copyItem(at: src, to: installedURL)
            TISRegisterInputSource(installedURL as CFURL)
            for s in ourInputSources() where sourceID(s) == kIMEModeID {
                TISEnableInputSource(s)
            }
            refresh()
            message = existed
                ? "✅ 已更新。如果打字還是舊的行為，請登出再登入一次。"
                : "✅ 已安裝並加入輸入法選單。如果選單裡沒看到「智慧注音」，請登出再登入一次。"
        } catch {
            message = "❌ 安裝失敗：\(error.localizedDescription)"
        }
    }

    func uninstall() {
        guard FileManager.default.fileExists(atPath: installedURL.path) else { refresh(); return }
        for s in ourInputSources() { TISDisableInputSource(s) }
        terminateRunningIME()
        NSWorkspace.shared.recycle([installedURL]) { _, error in
            DispatchQueue.main.async {
                self.refresh()
                self.message = error == nil
                    ? "✅ 已移除（輸入法檔案已移到垃圾桶，要救回可以從垃圾桶拖回來）。登出再登入後會完全消失。"
                    : "❌ 移除失敗：\(error!.localizedDescription)"
            }
        }
    }

    func syncNow() {
        do {
            let r = try SmartSync.syncNow()
            message = "✅ 已同步：從內建注音 \(r.lexiconRows) 筆紀錄整理出 \(r.words.count) 個常用詞，文字替代 \(r.replacements.count) 筆。"
                + (r.notes.isEmpty ? "" : "\n⚠️ " + r.notes.joined(separator: "\n"))
        } catch {
            message = "❌ 同步失敗：\(error.localizedDescription)"
        }
        refresh()
    }

    func openUserPhrases() {
        let f = SmartSync.userPhrasesFile
        if !FileManager.default.fileExists(atPath: f.path) {
            try? FileManager.default.createDirectory(at: SmartSync.dataFolder, withIntermediateDirectories: true)
            try? "".write(to: f, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(f)
    }

    func reveal() {
        if FileManager.default.fileExists(atPath: installedURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([installedURL])
        } else {
            NSWorkspace.shared.open(installedURL.deletingLastPathComponent())
        }
    }

    func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct ContentView: View {
    @StateObject var model = Model()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("智慧注音").font(.title).bold()
                    Text("會自動判斷你打的是注音還是英文的輸入法").foregroundStyle(.secondary)
                }
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    if let v = model.installedVersion {
                        Label("已安裝　版本 \(v)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("尚未安裝", systemImage: "xmark.circle").foregroundStyle(.secondary)
                    }
                    if let v = bundledURL.flatMap(version(of:)) {
                        Text("這個工具內附的版本：\(v)").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("位置：~/Library/Input Methods/\(kIMEFileName)").font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }

            Toggle("自動判斷中英文", isOn: $model.smartEnabled)
                .help("關掉後就跟一般注音一樣，只打注音")

            HStack {
                Button(model.installedVersion == nil ? "安裝" : "更新／重新安裝") { model.install() }
                    .keyboardShortcut(.defaultAction)
                Button("移除") { model.uninstall() }.disabled(model.installedVersion == nil)
                Spacer()
                Button("在 Finder 中顯示") { model.reveal() }
                Button("鍵盤設定…") { model.openKeyboardSettings() }
            }

            GroupBox("同步常用詞與 iPhone 文字替代") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("自動同步", isOn: $model.autoSync)
                    Text("開著的話，每次切換到智慧注音時會檢查：Mac 內建注音學到新詞、或 iPhone 的「文字替代」有變動，就自動同步過來。只讀取，不會更動原本的資料。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(model.syncStatus).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("立即同步") { model.syncNow() }
                        Button("檢視／編輯我的詞彙…") { model.openUserPhrases() }
                        Button("文字替代設定…") { model.openKeyboardSettings() }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }

            if !model.message.isEmpty {
                Text(model.message).font(.callout).fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("使用小提示").font(.headline)
                Text("• 直接打就好：注音會變中文，英文單字會自動變英文。")
                Text("• 英文打完按空白或 Enter，再接著打中文。")
                Text("• 注音還沒打完時單按一下 Shift，可以改成英文。")
                Text("• 判錯成英文時按倒退鍵，刪到能拼成注音就會自動變回注音。")
                Text("• 文字替代：打捷徑（例如 addr）再按空白或 Enter，就會換成設定的文字。")
            }.font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 520)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
    }
}

#if IMPORT_TEST
@main
struct ImportTest {
    static func main() throws {
        let r = try SmartSync.syncNow()
        try SmartSync.syncNow()  // 同步兩次，確認不會重複疊加
        print("rows", r.lexiconRows, "words", r.words.count, "replacements", r.replacements.count, "notes", r.notes)
        print("lookup first shortcut:", r.replacements.first.map { SmartSync.replacement(forShortcut: $0.0.uppercased()) != nil } ?? false)
    }
}
#else
@main
struct SmartZhuyinManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup("智慧注音") { ContentView() }
            .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
#endif
