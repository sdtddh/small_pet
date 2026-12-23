// SlotMachine.swift —— 每日拉霸：拉霸幣、押注、獎項機率、存檔，以及狀態視窗的「拉霸」頁。
//
//   - 拉霸幣：每天第一次開 App（或跨過 0 點）+1；正式出門回來 50% +1，輸贏都算，試打不算。可以一直存。
//   - 押 1 / 3 / 5 枚：獎品數量不變，押越多越容易中、小獎越少、大獎機率越高。
//   - 額外出門次數不會過期，每天的次數用完才扣。
//
// 按下去就先扣幣、發獎、存檔，再播動畫：中途關掉 App 不會少拿，也不能重抽。
// 每個角色各自一份，存在 slots.json（其他角色 slots-<角色>.json）。跟坐騎一樣不放進 save.json，
// 舊版 App 才不會把它洗掉。
import AppKit
import SwiftUI

struct SlotPrize: Identifiable {
    let reels: String         // 三個（或兩個）一樣的圖案；空字串 = 沒中
    let runs, coins, snacks: Int
    let odds: [Int]           // 押 1 / 3 / 5 枚的機率（%），順序同 SlotMachine.bets

    var id: String { reels }
    var isJackpot: Bool { reels == "👑👑👑" }
    var isMiss: Bool { reels.isEmpty }
    var text: String {
        let parts = [("出門次數", runs), ("拉霸幣", coins), ("零食", snacks)].filter { $0.1 > 0 }.map { "\($0.0) +\($0.1)" }
        return parts.isEmpty ? "沒中" : (isJackpot ? "大獎！" : "") + parts.joined(separator: "、")
    }

    // 改機率時每一欄加起來要是 100，而且每枚幣平均拿回的幣要小於 1，不然會拉不完。
    static let all: [SlotPrize] = [
        SlotPrize(reels: "👑👑👑", runs: 5, coins: 5, snacks: 10, odds: [1, 4, 8]),
        SlotPrize(reels: "⚔️⚔️⚔️", runs: 2, coins: 0, snacks: 0, odds: [4, 20, 36]),
        SlotPrize(reels: "🪙🪙🪙", runs: 0, coins: 3, snacks: 0, odds: [4, 22, 30]),
        SlotPrize(reels: "🍪🍪🍪", runs: 0, coins: 0, snacks: 3, odds: [10, 30, 26]),
        SlotPrize(reels: "⚔️⚔️", runs: 1, coins: 0, snacks: 0, odds: [10, 14, 0]),
        SlotPrize(reels: "🪙🪙", runs: 0, coins: 1, snacks: 0, odds: [15, 0, 0]),
        SlotPrize(reels: "🍪🍪", runs: 0, coins: 0, snacks: 1, odds: [28, 0, 0]),
        SlotPrize(reels: "", runs: 0, coins: 0, snacks: 0, odds: [28, 10, 0]),
    ]

    // roll 是 0..<100 的亂數。
    static func pick(betIndex: Int, roll: Double) -> SlotPrize {
        var left = roll
        for prize in all {
            left -= Double(prize.odds[betIndex])
            if left < 0 { return prize }
        }
        return all.last { $0.odds[betIndex] > 0 }!
    }

    // 三個轉輪停下來的圖案：兩個一樣的配一個別的；沒中就三個都不同。
    func stops() -> [String] {
        let matched = reels.map(String.init)
        let others = Self.symbols.filter { $0 != matched.first }.shuffled()
        return (matched + others.prefix(3 - matched.count)).shuffled()
    }
    static let symbols = ["👑", "⚔️", "🪙", "🍪", "🍀"]
}

@MainActor
final class SlotMachine: ObservableObject {
    static let bets = [1, 3, 5]
    static let coinsPerDay = 1
    static let dungeonCoinChance = 0.5

    private struct State: Codable {
        var coins = 0
        var extraRuns = 0     // 拉霸拿到、還沒用掉的出門次數
        var lastDay = ""      // 最後一次領每日拉霸幣是哪一天（yyyy-MM-dd）
    }

    @Published private var state = State()
    // 畫面用（不存檔）
    @Published private(set) var reels = ["👑", "👑", "👑"]
    @Published private(set) var isSpinning = false
    @Published private(set) var lastPrize: SlotPrize?
    @Published private var hidden = (coins: 0, runs: 0)   // 轉輪還沒停，先不讓數字透露結果

    var addSnacks: (Int) -> Void = { _ in }
    var onReveal: ((SlotPrize) -> Void)?      // 轉輪停下來
    private let saveURL: URL
    private var timer: Timer?

    init(today: String = PetStats.today()) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmallPet", isDirectory: true)
        saveURL = dir.appendingPathComponent(Character.isOriginal ? "slots.json" : "slots-\(Character.current).json")
        if let data = try? Data(contentsOf: saveURL) {
            if let saved = try? JSONDecoder().decode(State.self, from: data) {
                state = saved
            } else {
                // 讀不懂就先搬到旁邊，不要讓下次存檔蓋掉。
                let aside = saveURL.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))")
                try? FileManager.default.moveItem(at: saveURL, to: aside)
                NSLog("拉霸存檔讀取失敗，已改名為 \(aside.lastPathComponent)")
            }
        }
        claimDaily(today: today)
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in   // App 一直開著過了 0 點
            MainActor.assumeIsolated { self?.claimDaily() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    var coins: Int { state.coins - hidden.coins }
    var extraRuns: Int { state.extraRuns }
    var shownExtraRuns: Int { state.extraRuns - hidden.runs }

    // 今天的拉霸幣：一天一次，沒開 App 的日子不補。
    func claimDaily(today: String = PetStats.today()) {
        guard state.lastDay != today else { return }
        state.lastDay = today
        state.coins += Self.coinsPerDay
        save()
    }

    // 正式出門回來時呼叫一次。roll 給測試用。
    func finishedRun(roll: Double = .random(in: 0..<1)) -> Bool {
        guard roll < Self.dungeonCoinChance else { return false }
        state.coins += 1
        save()
        return true
    }

    func useExtraRun() {
        guard state.extraRuns > 0 else { return }
        state.extraRuns -= 1
        save()
    }

    // 拉一次。幣不夠或還在轉就不做事。
    @discardableResult
    func spin(betIndex: Int, roll: Double = .random(in: 0..<100), animated: Bool = true) -> SlotPrize? {
        let bet = Self.bets[betIndex]
        guard !isSpinning, state.coins >= bet else { return nil }
        let prize = SlotPrize.pick(betIndex: betIndex, roll: roll)
        state.coins += prize.coins - bet
        state.extraRuns += prize.runs
        save()
        if prize.snacks > 0 { addSnacks(prize.snacks) }

        let stops = prize.stops()
        lastPrize = nil
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            reels = stops
            reveal(prize)
            return prize
        }
        hidden = (prize.coins, prize.runs)
        isSpinning = true
        Task { [weak self] in
            // 由左到右一個一個停。
            for step in 0..<24 {
                guard let self else { return }
                self.reels = (0..<3).map { i in
                    step >= 11 + i * 6 ? stops[i] : SlotPrize.symbols[(step + i * 2) % SlotPrize.symbols.count]
                }
                try? await Task.sleep(for: .milliseconds(70))
            }
            self?.reveal(prize)
        }
        return prize
    }

    private func reveal(_ prize: SlotPrize) {
        hidden = (0, 0)
        isSpinning = false
        lastPrize = prize
        onReveal?(prize)
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: saveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(state).write(to: saveURL, options: .atomic)
        } catch {
            NSLog("拉霸存檔失敗：\(error)")
        }
    }
}

// MARK: - 「拉霸」頁

struct SlotTab: View {
    @ObservedObject var slots: SlotMachine
    @AppStorage("slotBet") private var savedBet = 0

    private var bet: Int { min(max(savedBet, 0), SlotMachine.bets.count - 1) }

    var body: some View {
        let need = SlotMachine.bets[bet] - slots.coins
        VStack(spacing: 14) {
            Text("🪙 拉霸幣 ×\(slots.coins)").font(.title2.bold())

            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { i in
                    Text(slots.reels[i])
                        .font(.system(size: 44))
                        .frame(width: 84, height: 84)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.12)))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(slots.lastPrize?.isJackpot == true ? Color.orange : Color.gray.opacity(0.35),
                                          lineWidth: slots.lastPrize?.isJackpot == true ? 3 : 1))
                }
            }
            .accessibilityHidden(true)

            Text(slots.isSpinning ? "轉動中…" : slots.lastPrize?.text ?? "押越多枚越容易中")
                .font(.headline)
                .foregroundStyle(slots.lastPrize.map { !$0.isMiss } ?? false ? .orange : .primary)

            Picker("押注", selection: $savedBet) {
                ForEach(0..<SlotMachine.bets.count, id: \.self) { i in
                    let miss = SlotPrize.all.last!.odds[i]
                    Text("押 \(SlotMachine.bets[i]) 枚・\(miss == 0 ? "必中" : "\(100 - miss)%")").tag(i)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(slots.isSpinning)

            Button { slots.spin(betIndex: bet) } label: {
                Text(need > 0 && !slots.isSpinning ? "還差 \(need) 枚" : "拉！").frame(width: 120)
            }
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(slots.isSpinning || need > 0)

            VStack(spacing: 0) {
                ForEach(SlotPrize.all) { prize in
                    let odds = prize.odds[bet]
                    HStack {
                        Text(prize.isMiss ? "其他" : prize.reels).frame(width: 74, alignment: .leading)
                        Text(prize.text).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Text(odds == 0 ? "–" : "\(odds)%").monospacedDigit()
                    }
                    .foregroundStyle(odds == 0 ? .secondary : .primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(slots.lastPrize?.id == prize.id ? Color.orange.opacity(0.2) : .clear)
                    Divider()
                }
            }
            .font(.callout)

            Text("每天第一次開啟送 \(SlotMachine.coinsPerDay) 枚；出門冒險回來有 \(Int(SlotMachine.dungeonCoinChance * 100))% 機率撿到 1 枚（輸贏都算，試打不算）。拉到的出門次數不會過期，目前有 \(slots.shownExtraRuns) 次。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }
}
