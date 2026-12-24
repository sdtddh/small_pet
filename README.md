# SmallPet 🐾

住在 macOS 桌面上的 Q 版寵物：**阿米婭**、**理芽**、**凱留**，可以隨時切換。
她會自己散步、坐下、睡覺、打電腦，也能換裝、打地下城，順便提醒你喝水和休息。

## 安裝

需要 macOS 13 以上、Apple Silicon。

1. 到 [Releases](https://github.com/sdtddh/small_pet/releases/latest) 下載 zip，解壓縮後把 `SmallPet.app` 拖到「應用程式」
2. 第一次開啟請**按右鍵 → 打開**

還是被擋下來的話，執行：

```bash
xattr -dr com.apple.quarantine /Applications/SmallPet.app
```

## 怎麼玩

| 操作 | 效果 |
|---|---|
| 單擊 / 雙擊 | 說句話 / 跳一下 |
| 拖曳 | 抓起來，甩手就會飛出去 |
| 拖到家具上 | 吃飯、打電腦、睡覺、幫植物澆水 |
| 把檔案拖給她 | 確認後吃掉（移到垃圾桶，可以「吐出來」） |
| 右鍵，或選單列的 🐾 | 打開選單，所有功能都在這裡 |
| `⌥F` | 隱藏 / 顯示全部 |
| `⌥G` | 播放 / 停止全螢幕特效 |

## 功能

- **換裝**：髮型、衣服、帽子、眼鏡、翅膀等，自由搭配
- **練等**：每天餵 2 次，累積經驗升級
- **地下城**：5 個地下城，打贏 boss 拿服裝、零食和坐騎；點 boss 可以加快戰鬥
- **每日拉霸**：每天送 1 枚拉霸幣，抽零食和額外出門次數
- **專注與提醒**：番茄鐘、倒數、鬧鐘、喝水、行事曆行程
- **跟著你打字**：你打字或點滑鼠，她就跟著節奏跳舞

家具可以左右拖動，往下拉收起來，往上拉則打開小工具：

| 家具 | 往上拉 |
|---|---|
| 餐桌 | 吃飯 |
| 電腦桌 | 計算機 |
| 床 | 關閉螢幕 |
| 床頭櫃 | CPU 和記憶體狀態 |
| 時鐘 | 番茄鐘 |

## 權限與存檔

- **輔助使用**：「跟著你打字」要用。只偵測有沒有按鍵，不讀內容。更新 App 後若失效，移除 SmallPet 再重新加入
- **行事曆**：行程提醒要用，只讀取、不修改
- 每個角色的進度分開，插畫版和原本的角色共用；存在 `~/Library/Application Support/SmallPet/`

## 開發

需要 Xcode Command Line Tools（`xcode-select --install`）。

```bash
swift run                      # 編譯並執行
SMALLPET_FAST=1 swift run      # 測試用：地下城的分鐘變成秒
./make-app.sh                  # 打包成 SmallPet.app
swift Tools/generate-bunny.swift kyaru   # 重新產生素材（會覆蓋共用素材）
```

- 程式在 `Sources/SmallPet/`，每個檔案開頭都有說明
- 台詞在 `Resources/characters/<角色>/phrases.json`，直接加減句子即可
- 新增服裝、角色和素材格式，見[舊版的詳細說明](https://github.com/sdtddh/small_pet/blob/5e716ef/README.md#換外觀--加衣服)

## 聲明

非商業的粉絲同人作品，不包含官方圖片。素材由程式繪製，插畫版角色的原圖由 AI 生成。
角色版權：阿米婭屬於 Hypergryph / Yostar，理芽屬於 KAMITSUBAKI STUDIO / KTB，凱留屬於 Cygames。
