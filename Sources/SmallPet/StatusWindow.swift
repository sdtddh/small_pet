// StatusWindow.swift —— 「狀態」視窗，分五頁：
//   狀態：等級、經驗值、戰鬥力、今天還能餵幾次、「跟著我打字 / 點擊」開關
//   地下城：出門冒險、看還要多久回來
//   拉霸：每日拉霸（畫面在 SlotMachine.swift）
//   背包：零食、收集到的服裝、戰報
//   權限：哪些功能需要 macOS 的權限、現在有沒有給、前往設定的按鈕
import AppKit
import SwiftUI
import EventKit

@MainActor
final class StatusWindowController {

    private var window: NSWindow?
    private let stats: PetStats
    private let stable: Stable
    private let slots: SlotMachine
    private let wardrobe: Wardrobe
    private let inputSync: InputSync
    private let actions: StatusActions

    init(stats: PetStats, stable: Stable, slots: SlotMachine, wardrobe: Wardrobe, inputSync: InputSync,
         onFeed: @escaping () -> Void, onSnack: @escaping () -> Void,
         onStartRun: @escaping (Dungeon) -> Void, onTrial: @escaping (Dungeon) -> Void) {
        self.stats = stats
        self.stable = stable
        self.slots = slots
        self.wardrobe = wardrobe
        self.inputSync = inputSync
        actions = StatusActions(feed: onFeed, snack: onSnack, startRun: onStartRun, trial: onTrial)
    }

    // tab：直接開在某一頁；nil 就停在上次看的那頁。
    func show(tab: StatusView.Tab? = nil) {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 700),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            w.title = "狀態"
            w.isReleasedWhenClosed = false
            w.contentView = makeContent(.status)
            w.center()
            window = w
        }
        if let tab { window?.contentView = makeContent(tab) }
        window?.bringToFront()
    }

    private func makeContent(_ tab: StatusView.Tab) -> NSView {
        NSHostingView(rootView: StatusView(stats: stats, stable: stable, slots: slots, wardrobe: wardrobe,
                                           inputSync: inputSync, actions: actions, initialTab: tab))
    }
}

extension NSWindow {
    // 我們是 .accessory App（沒有 Dock 圖示），要主動把視窗叫到前面。
    // macOS 14 起 NSApp.activate() 是「禮讓式」的：別的 App 在前面時可能被拒絕，
    // 視窗就只會開在別人後面，看起來像沒跳出來。orderFrontRegardless 不管有沒有被啟用都會蓋到最上面。
    // 從右鍵選單呼叫時選單還沒收完，所以等下一輪再做。
    func bringToFront() {
        DispatchQueue.main.async { [self] in
            if #available(macOS 14, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
            makeKeyAndOrderFront(nil)
            orderFrontRegardless()
        }
    }
}

// 視窗裡的按鈕要做的事，由 AppDelegate 提供。
struct StatusActions {
    let feed: () -> Void
    let snack: () -> Void
    let startRun: (Dungeon) -> Void
    let trial: (Dungeon) -> Void      // 試打 boss：15 秒、不算次數、不存檔、不給戰利品
}

struct StatusView: View {
    @ObservedObject var stats: PetStats
    @ObservedObject var stable: Stable
    @ObservedObject var slots: SlotMachine
    @ObservedObject var wardrobe: Wardrobe
    @ObservedObject var inputSync: InputSync
    let actions: StatusActions
    @State private var tab: Tab

    enum Tab: Hashable { case status, dungeon, slots, bag, permissions }

    init(stats: PetStats, stable: Stable, slots: SlotMachine, wardrobe: Wardrobe, inputSync: InputSync, actions: StatusActions, initialTab: Tab = .status) {
        self.stats = stats
        self.stable = stable
        self.slots = slots
        self.wardrobe = wardrobe
        self.inputSync = inputSync
        self.actions = actions
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        // 每秒重畫一次：冒險倒數、過了 0 點次數恢復，都靠這個更新。
        TimelineView(.periodic(from: .now, by: 1)) { context in
            TabView(selection: $tab) {
                statusTab.tabItem { Text("狀態") }.tag(Tab.status)
                dungeonTab(now: context.date).tabItem { Text("地下城") }.tag(Tab.dungeon)
                SlotTab(slots: slots).tabItem { Text("拉霸") }.tag(Tab.slots)
                bagTab.tabItem { Text("背包") }.tag(Tab.bag)
                permissionsTab.tabItem { Text("權限") }.tag(Tab.permissions)
            }
            .padding()
            .frame(minWidth: 360, minHeight: 700)
        }
    }

    private var away: Bool { stats.run != nil }

    // MARK: 狀態

    private var statusTab: some View {
        VStack(spacing: 14) {
            PetPreview(sprites: wardrobe.sprites, outfits: wardrobe.equipped, look: wardrobe.look)
                .frame(width: 120, height: 120)
                .opacity(away ? 0.3 : 1)

            Text("Lv.\(stats.level)")
                .font(.system(size: 28, weight: .bold, design: .rounded))

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(stats.xp), total: Double(stats.xpNeeded))
                Text("XP \(stats.xp) / \(stats.xpNeeded)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)

            VStack(spacing: 6) {
                Label("戰鬥力 \(stats.power)（等級 \(stats.level * 10) + 服裝 \(stats.outfitBonus)）", systemImage: "bolt.fill")
                // 服裝加成自動用擁有的最強組合，跟身上穿什麼無關
                let gear = wardrobe.bestGear
                if !gear.isEmpty {
                    Text("最強組合：" + gear.map { "\(wardrobe.sprites.displayName($0)) +\($0.power ?? 0)" }.joined(separator: "、"))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 24)
                }
                Label {
                    Text("今天還能餵 \(stats.feedsLeft) 次")
                } icon: {
                    Text("🥕")
                }
            }
            .font(.callout)

            Button("餵食", action: actions.feed)
                .keyboardShortcut(.defaultAction)
                .disabled(stats.feedsLeft == 0 || away)

            Divider().padding(.horizontal, 24)
            inputSyncToggle
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    // 「跟著我打字 / 點擊」開關。鍵盤沒權限時提醒一下，點了跳到「權限」頁。
    private var inputSyncToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("跟著我打字 / 點擊", isOn: Binding(get: { inputSync.enabled }, set: { inputSync.setEnabled($0) }))
                .toggleStyle(.switch)
            Text("你在任何 App 裡打字或點滑鼠，她就跟著節奏跳舞；在電腦桌前則跟著你敲鍵盤。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if inputSync.enabled, !inputSync.keyboardAllowed {
                Button { tab = .permissions } label: {
                    Label("鍵盤還沒有權限，現在只會跟著點擊。看「權限」頁…", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: 權限

    // 每秒跟著 TimelineView 重畫，所以在系統設定裡勾了之後，這裡會自己變成「已允許」。
    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SmallPet 只在你打開相關功能時才需要權限。")
                .font(.callout)
                .foregroundStyle(.secondary)

            permissionCard(
                title: "輔助使用",
                granted: inputSync.keyboardAllowed,
                features: [
                    "跟著我打字：你打字時她跟著節奏跳舞",
                    "在電腦桌前打電腦時，手跟著你的打字節奏敲鍵盤",
                ],
                note: "只偵測「有按鍵」，不會讀你打了什麼字；密碼欄位 macOS 本來就不會送出按鍵。"
                    + "允許後幾秒內就會生效，不用重開 App。"
                    + "每次重新打包 App（./make-app.sh）後簽章會變，可能要在清單裡把 SmallPet 移除再重新加入。",
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            )

            permissionCard(
                title: "行事曆",
                granted: Self.calendarAllowed,
                features: ["行程開始前提醒你（在「專注與提醒 → 提醒設定 → 鬧鐘・行事曆」打開）"],
                note: "只讀取今天行程的時間和標題，不會修改或傳到任何地方。不打開這個功能就不會詢問。",
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("不需要權限").font(.headline)
                Label("跟著我點擊：偵測你在其他 App 點滑鼠", systemImage: "checkmark.circle")
                Label("⌥F 隱藏全部的快捷鍵", systemImage: "checkmark.circle")
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    private static var calendarAllowed: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }

    private func permissionCard(title: String, granted: Bool, features: [String], note: String, settingsURL: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                Label(granted ? "已允許" : "未允許", systemImage: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(granted ? Color.green : Color.orange)
                    .font(.callout.bold())
            }
            Text("影響的功能").font(.callout).foregroundStyle(.secondary)
            ForEach(features, id: \.self) { f in
                Label(f, systemImage: "keyboard").font(.callout)
            }
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("前往設定…") {
                if let url = URL(string: settingsURL) { NSWorkspace.shared.open(url) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.08)))
    }

    // MARK: 地下城

    private func dungeonTab(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let report = stats.report {
                reportCard(report)
            }
            if let run = stats.run, let dungeon = Dungeon.find(run.dungeonID) {
                let left = max(0, Int(run.endsAt.timeIntervalSince(now)))
                Label("正在\(dungeon.name)冒險，還要 \(left / 60):\(String(format: "%02d", left % 60))",
                      systemImage: "figure.walk")
                    .font(.headline)
            } else {
                Text("今天還能出門 \(stats.dailyRunsLeft) 次" + (slots.shownExtraRuns > 0 ? "（+額外 \(slots.shownExtraRuns) 次）" : "") + "・戰鬥力 \(stats.power)")
                    .font(.headline)
            }

            ScrollView {
            VStack(alignment: .leading, spacing: 12) {
            ForEach(Dungeon.all) { dungeon in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(dungeon.name)・\(dungeon.bossName)").font(.title3.bold())
                        timeLine(dungeon)
                        outcomeLine(dungeon)
                        lootLine(dungeon)
                        mountLine(dungeon)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Button("出發") { actions.startRun(dungeon) }
                            .disabled(away || stats.runsLeft == 0)
                        Button("試打") { actions.trial(dungeon) }
                            .controlSize(.small)
                            .disabled(away)
                            .help("打 15 秒看看\(dungeon.bossName)：不算冒險次數、不給戰利品、不存檔")
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.08)))
            }

            Text("成功可能拿到新服裝（不會重複）或零食，另外還會抽一次坐騎；失敗沒有戰利品，但挑戰次數照算，次數越多坐騎機率越高。騎著坐騎出發，冒險時間會縮短。輸贏都有 50% 機率撿到拉霸幣。「試打」只打 15 秒看看 boss，不算次數、不給戰利品。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)   // 一定要整段換行顯示，不要被截成「…」
            }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    // 上一次冒險的結果：一直留著，直到按「確認」。
    private func reportCard(_ report: GameState.Report) -> some View {
        let name = Dungeon.find(report.dungeonID)?.name ?? report.dungeonID
        let color: Color = report.won ? .green : .orange
        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: report.won ? "trophy.fill" : "xmark.octagon.fill")
                .font(.title2)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(name)：冒險\(report.won ? "成功！" : "失敗…")").font(.headline)
                Text(report.won ? "拿到\(report.reward)" : "出發時戰鬥力 \(report.power)，" + (report.reward.isEmpty ? "什麼都沒拿到" : "只撿到\(report.reward)"))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Text(report.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("確認") { stats.acknowledgeReport() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.15)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.6)))
    }

    // 這個地下城還剩哪些服裝沒拿到：拿過的顯示名稱，沒拿過的顯示 ???；全拿完就只會掉零食。
    // 還沒畫好的服裝（素材裡沒有）不算，因為抽到也只會給零食。
    private func lootLine(_ dungeon: Dungeon) -> some View {
        let all = wardrobe.sprites.manifest.outfits
        let outfits = dungeon.loot.compactMap { id in all.first { $0.id == id } }
        let left = outfits.filter { !stats.owns($0.id) }
        let names = outfits.enumerated().reduce(Text("")) { text, item in
            // 拿到過才知道是什麼，還沒掉過的只顯示 ???
            let owned = stats.owns(item.element.id)
            let name = Text(owned ? item.element.name : "???")
                .foregroundColor(owned ? .primary : .secondary)
            return item.offset == 0 ? name : text + Text("、").foregroundColor(.secondary) + name
        }
        // 第一行剩幾件、第二行名稱（擠在同一行時名稱會被拆開換行）
        let summary = outfits.isEmpty
            ? Text("掉落：零食").foregroundColor(.secondary)
            : left.isEmpty
            ? Text("掉落：全收集了，只會掉零食").foregroundColor(.secondary)
            : Text("掉落：").foregroundColor(.secondary) + Text("還差 \(left.count)/\(outfits.count) 件").foregroundColor(.orange)
        return VStack(alignment: .leading, spacing: 1) {
            summary
            if !outfits.isEmpty { names }
        }
        .font(.callout)
            .help("成功後先抽新服裝或零食，抽到新服裝再從還沒拿到的服裝裡抽一件，不會重複")
    }

    // 建議戰力和要花的時間；騎著坐騎的話顯示縮短後的時間。
    private func timeLine(_ dungeon: Dungeon) -> some View {
        let mount = stable.riding
        let minutes = (dungeon.minutes * (1 - (mount?.timeCut ?? 0))).formatted(.number.precision(.fractionLength(0...1)))
        let time = Text("建議戰力 \(dungeon.recommendedPower)・\(minutes) 分鐘").foregroundColor(.secondary)
        let cut = mount.map { Text("（\($0.name) \($0.timeCutText)）").foregroundColor(.green) }
        return (cut.map { time + $0 } ?? time).font(.callout)
    }

    // 坐騎：挑戰過幾次、下一次打贏的機率；收服了就顯示名字。
    private func mountLine(_ dungeon: Dungeon) -> some View {
        let tries = stable.attempts(dungeon)
        let chance = stable.chance(dungeon)
        let percent = (chance * 100).formatted(.number.precision(.fractionLength(0...1)))
        let text = stable.owns(dungeon.id)
            ? Text("坐騎：\(Mount.find(dungeon.id)?.name ?? "")（已收服）").foregroundColor(.primary)
            : Text("坐騎：???・已挑戰 \(tries) 次・").foregroundColor(.secondary)
                + Text(chance >= 1 ? "下次打贏必得！" : "下次打贏 \(percent)%").foregroundColor(.orange)
        return text.font(.callout)
            .help("每挑戰一次（輸贏都算）機率就會提高，第 \(dungeon.mountPity) 次起打贏必得")
    }

    // 成功率，以及成功後拿到新服裝的機率（服裝都拿到了就只會掉零食，不顯示）。
    private func outcomeLine(_ dungeon: Dungeon) -> some View {
        let success = Text("成功率 \(Int((dungeon.successChance(power: stats.power) * 100).rounded()))%")
        let all = wardrobe.sprites.manifest.outfits
        let left = dungeon.loot.contains { id in !stats.owns(id) && all.contains { $0.id == id } }
        let chance = Text("・成功後新服裝 \(Int((dungeon.outfitChance * 100).rounded()))%").foregroundColor(.secondary)
        return (left ? success + chance : success).font(.callout)
    }

    // MARK: 背包

    // 點一下騎上去，再點一下下來。還沒收服的是灰色剪影。
    private func mountButton(_ mount: Mount) -> some View {
        let owned = stable.owns(mount.id)
        let riding = stable.riding?.id == mount.id
        return Button { stable.ride(riding ? nil : mount.id) } label: {
            VStack(spacing: 2) {
                Image(nsImage: MountArt.icon(mount.id))
                    .renderingMode(owned ? .original : .template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.gray.opacity(0.4))
                Text(owned ? mount.name : "???").font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                Text("時間 \(mount.timeCutText)").font(.caption2).foregroundStyle(owned ? Color.green : .secondary)
            }
            .padding(4)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(riding ? Color.accentColor.opacity(0.2) : Color.gray.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!owned)
        .help(owned ? (riding ? "點一下下來" : "點一下騎上去") + "。騎著出發，地下城時間 \(mount.timeCutText)" : "在\(Dungeon.find(mount.id)?.name ?? "")打贏有機會收服")
    }

    private var bagTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("🍪 零食 ×\(stats.snacks)").font(.title3)
                Spacer()
                Button("吃零食", action: actions.snack)
                    .disabled(stats.snacks == 0 || away)
            }
            Text("吃零食跟餵食一樣 +\(PetStats.xpPerFeed) XP，而且不佔今天的餵食次數。")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                Text("🪙 拉霸幣 ×\(slots.coins)").font(.title3)
                Spacer()
                Button("去拉霸") { tab = .slots }
            }

            let won = wardrobe.sprites.manifest.outfits.filter { stats.owns($0.id) }
            Text("地下城收集的服裝").font(.headline)
            Text(won.isEmpty ? "還沒有" : won.map(\.name).joined(separator: "、"))
                .font(.callout)
                .foregroundStyle(won.isEmpty ? .secondary : .primary)

            Text("坐騎").font(.headline)
            HStack(spacing: 6) {
                ForEach(Mount.all) { mount in mountButton(mount) }
            }

            Text("戰報").font(.headline)
            if stats.state.log.isEmpty {
                Text("還沒有冒險紀錄").font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(stats.state.log) { entry in
                            HStack(alignment: .top) {
                                Text(entry.date, format: .dateTime.month().day().hour().minute())
                                    .foregroundStyle(.secondary)
                                Text(entry.text)
                            }
                            .font(.callout)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }
}
