<h1 align="center">SlidePen</h1>
<p align="center"><b>把 Android 平板變成 Mac 的簡報手寫筆。Google 簡報、PowerPoint、Keynote、PDF，以及在 Meet 或 Zoom 分享的畫面，都能直接寫。</b></p>
<p align="center"><a href="README.md">English</a></p>

---

平板會即時顯示 Mac 的畫面。你用手寫筆在平板上寫，筆跡會出現在 Mac 最上層的一個透明圖層上。這個圖層不屬於任何 app，所以每個 app 都能寫，包括本身沒有畫筆的 Google 簡報簡報模式。

- **低延遲**：筆跡由平板自己畫，並且直接畫在顯示中的畫面上，寫下去就出現在筆尖下。傳給 Mac 的只有很小的座標資料。
- **USB 或 Wi‑Fi**：用 USB 時插上線就能用。用 Wi‑Fi 只要配對一次，接過 USB 會自動配對，也可以掃 QR code 配對。Wi‑Fi 連線全程加密。
- **簡報工具**：
  - 有壓力感應的筆、五種顏色、螢光筆
  - 整條擦除的橡皮擦：選橡皮擦工具，或按住 S Pen 側鍵
  - 復原、清除
  - 筆懸停時，Mac 上會出現紅色雷射點
  - 手指左右滑可以翻頁
- **繪圖板模式**：把筆切換成像 Wacom 繪圖板一樣，筆底下的 app 會收到帶壓力的真實筆訊號並自己保存筆跡，例如 PowerPoint 放映時的畫筆。
- **一般 Android 平板都能用**：在 Galaxy Tab S7+ 和 S8 Ultra 上開發與測試，其他有手寫筆的平板應該也可以。沒有筆的平板可以開「手指模式」。

## 安裝

| | |
|---|---|
| **Mac**（macOS 14 以上） | 從 [Releases](../../releases) 下載 `SlidePen.dmg`，把 SlidePen 拖進「應用程式」。 |
| **平板**（Android 11 以上） | 在平板上從 [Releases](../../releases) 下載 `SlidePen.apk`，打開來安裝。系統詢問時，允許瀏覽器「安裝不明應用程式」。 |

**第一次打開 Mac app 時**，macOS 會說無法驗證開發者，因為這個 app 沒有經過 Apple 公證。請到「應用程式」對 SlidePen 按右鍵 →「打開」→「打開」。只需要做這一次。

接著到「系統設定 → 隱私權與安全性」開啟兩個權限：

| 權限 | 用途 |
|---|---|
| **螢幕與系統錄音** | 把 Mac 畫面傳給平板。開啟後要結束 SlidePen 再重新打開才會生效。 |
| **輔助使用** | 送出 ← / → 鍵來翻頁。 |

## 連線

**Wi‑Fi**（配對一次就好）
1. Mac 和平板連上同一個網路。
2. 在 Mac 上點選單列的 **✎** →「Wi‑Fi 配對（顯示 QR code）」。
3. 在平板上點 **⚙** →「掃描 QR code 配對」。
4. 之後平板會自己找到 Mac。

**USB**（最穩定）
1. 在 Mac 上安裝 adb：`brew install android-platform-tools`。
2. 在平板上開啟「開發人員選項 → USB 偵錯」。
3. 接上線，在平板上按「允許」。

SlidePen 會自動建立連線，也會順便完成 Wi‑Fi 配對，之後拔掉線也能用。

## 使用方式

| 在平板上 | 效果 |
|---|---|
| 用筆書寫 | 筆跡出現在 Mac 畫面上 |
| 筆懸停 | Mac 上出現紅色雷射點 |
| 按住 S Pen 側鍵書寫 | 整條擦除 |
| 手指左右滑，或按 ◀ ▶ | 上一頁／下一頁 |
| ⚙ →「手指也能寫字」 | 用手指寫（沒有手寫筆的平板） |

Mac 選單列的 **✎** 選單可以：清除筆跡、設定換頁時自動清除、選擇要標註的螢幕、配對、結束 SlidePen。

### 繪圖板模式：把筆跡存進檔案

透明圖層上的筆跡不屬於投影片。想保存寫下的內容，就打開 **✎ →「繪圖板模式」**（⌘T）。這時筆會像繪圖板一樣：移動 Mac 的游標，在游標底下的 app 裡畫出有壓力的線條，由那個 app 保存筆跡。

- **PowerPoint**：開始放映，按 **⌘P** 切成畫筆再寫。按 Esc 結束時選「**保留**」，筆跡就會存進投影片。
- **繪圖軟體**（Freeform、Photoshop、Krita…）：選好筆刷直接畫。S Pen 的橡皮擦端可以當橡皮擦。
- 平板的「復原」會送出 ⌘Z；「清除」在這個模式下沒有作用，因為筆跡屬於那個 app。
- 要在 Google 簡報這類沒有畫筆的 app 上簡報時，把這個模式關掉。

### 在視訊會議中簡報（Google Meet、Zoom、Teams…）

筆跡畫在蓋住整個螢幕的透明圖層上，所以必須分享「**整個畫面**」（選你要標註的那個螢幕），對方才看得到。
如果只分享瀏覽器分頁或單一視窗（例如 Google Slides 分頁），對方看不到筆跡。

## 語言

SlidePen 會跟著系統語言顯示英文或繁體中文。只想改 SlidePen 的語言的話：Android 13 以上到「設定 → 應用程式 → SlidePen → 語言」，macOS 到「系統設定 → 一般 → 語言與地區 → 應用程式」。

## 從原始碼編譯

需要 Xcode 16 以上和 Android SDK（裝 Android Studio 就有）。

```sh
mac/build-app.sh                      # 產生 mac/build/SlidePen.app，並安裝到 /Applications
cd android && ./gradlew assembleDebug  # 產生 app/build/outputs/apk/debug/app-debug.apk
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

macOS 會把螢幕錄製權限綁在 app 的簽章上，而臨時簽章每次編譯都不一樣。如果你會常常重新編譯，先執行一次 `scripts/make-signing-cert.sh` 建立本機簽章憑證，重新編譯後權限就不會失效。

傳輸格式和 Wi‑Fi 加密方式寫在 [PROTOCOL.md](PROTOCOL.md)。

## 授權

[MIT](LICENSE)
