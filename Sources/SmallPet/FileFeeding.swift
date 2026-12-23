// FileFeeding.swift —— 拖檔案餵她：哪些能吃、確認視窗、移到垃圾桶、吐出來（還原）。
//
// 只會「移到垃圾桶」，從不永久刪除：磁碟沒有垃圾桶時 trashItem 會失敗，檔案留在原地。
import AppKit

@MainActor
final class FileFeeding {

    struct Eaten { let original: URL; let trashed: URL }

    // 上一餐吃了什麼，「吐出來」用。只記到 App 結束為止。
    private(set) var lastMeal: [Eaten] = []

    // MARK: - 能不能吃

    // 不能吃的原因（她會說出來）；nil = 可以吃。
    static func refusal(for urls: [URL]) -> String? {
        guard !urls.isEmpty else { return "這個我不會吃…" }
        for url in urls {
            if let reason = refusal(for: url) { return reason }
        }
        return nil
    }

    private static func refusal(for url: URL) -> String? {
        let path = url.standardizedFileURL.path
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path
        let library = home + "/Library"

        if (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true { return "整顆磁碟我吃不下啦！" }
        if path.split(separator: "/").contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) { return "這個已經在垃圾桶裡了" }

        // 家目錄本身（和它的上層）、系統幫你建好的資料夾
        if contains(path, home) { return "這是你的家，不能吃！" }
        let standard = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications"]
        if standard.contains(where: { path == "\(home)/\($0)" }) { return "這個資料夾很重要，不能吃！" }

        if path.hasPrefix(home + "/.") { return "這是設定檔，不能吃！" }   // ~/.ssh、~/.zshrc…

        // 系統的東西；「資源庫」裡只有雲端硬碟的檔案可以吃
        if path == "/Applications" || ["/System", "/Library", "/usr", "/bin", "/sbin", "/etc", "/private/etc"].contains(where: { contains($0, path) }) {
            return "這是系統的東西，不能吃！"
        }
        if contains(library, path) {
            // 雲端硬碟的根目錄（例如 com~apple~CloudDocs）本身不能吃，裡面的才可以
            let cloud = ["\(library)/Mobile Documents", "\(library)/CloudStorage"]
            let insideCloud = cloud.contains { path.hasPrefix($0 + "/") && path.dropFirst($0.count + 1).contains("/") }
            if !insideCloud { return "這是 App 在用的東西，不能吃！" }
        }

        // 她自己（正在執行的程式）
        let me = [Bundle.main.bundleURL, Bundle.main.executableURL].compactMap { $0?.standardizedFileURL.path }
        if me.contains(where: { contains(path, $0) }) { return "這是我自己啦！" }
        return nil
    }

    // child 是不是 folder 本身或在它裡面。
    private static func contains(_ folder: String, _ child: String) -> Bool {
        child == folder || child.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    // 她手上拿什麼：丟的全是資料夾就吃資料夾，其他（包括混著丟、.app 這類看起來像檔案的）吃文件。
    static func food(for urls: [URL]) -> FileFood {
        urls.allSatisfy { isDirectory($0) && !NSWorkspace.shared.isFilePackage(atPath: $0.path) } ? .folder : .paper
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    // MARK: - 確認

    // 吃之前一定先問。預設按鈕（Return）是取消：視窗會搶焦點，免得你正在打字時不小心按到。
    static func confirm(_ urls: [URL]) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = urls.count == 1 ? "要餵她吃「\(urls[0].lastPathComponent)」嗎？" : "要餵她吃這 \(urls.count) 個項目嗎？"
        var lines: [String] = []
        if urls.count > 1 {
            lines = urls.prefix(6).map { "・" + $0.lastPathComponent }
            if urls.count > 6 { lines.append("…還有 \(urls.count - 6) 個") }
            lines.append("")
        }
        if urls.contains(where: isDirectory) { lines.append("資料夾會連同裡面的所有東西一起吃掉。") }
        lines.append("吃掉的檔案會移到垃圾桶，不會永久刪除。")
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "餵她吃").hasDestructiveAction = true
        alert.buttons[0].keyEquivalent = "\r"

        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        if previous != .current { previous?.activate() }   // 焦點還給你原本在用的 App
        return answer == .alertSecondButtonReturn
    }

    // MARK: - 吃 / 吐出來

    // 移到垃圾桶，回傳沒吃成的。
    func eat(_ urls: [URL]) -> (eaten: Int, failed: [URL]) {
        var eaten: [Eaten] = []
        var failed: [URL] = []
        for url in urls {
            do {
                var trashed: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
                if let trashed { eaten.append(Eaten(original: url, trashed: trashed as URL)) }
            } catch {
                NSLog("移到垃圾桶失敗：\(error)")
                failed.append(url)
            }
        }
        if failed.count < urls.count { lastMeal = eaten }
        return (urls.count - failed.count, failed)
    }

    // 把上一餐放回原本的位置。原位置已經有同名檔案的話不會蓋掉，留在垃圾桶。
    func spitOut() -> (restored: Int, failed: Int) {
        var failed: [Eaten] = []
        for item in lastMeal {
            do {
                try FileManager.default.moveItem(at: item.trashed, to: item.original)
            } catch {
                NSLog("還原失敗：\(error)")
                failed.append(item)
            }
        }
        let restored = lastMeal.count - failed.count
        lastMeal = failed
        return (restored, failed.count)
    }
}
