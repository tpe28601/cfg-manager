# Changelog — Agents Cfg Manager

## [Unreleased]

- 讓工具在 Hub 裡用自己的瀏覽器執行緒（回應加 `Origin-Agent-Cluster: ?1`）：別的工具忙碌時，這個工具和 Hub 不會跟著停住。
- 打包時，標籤或檔名樣式有路徑或 Windows 不允許的字元會直接顯示錯誤，ZIP 不會再存到輸出資料夾以外的地方。檔名樣式不能再包含子資料夾，要換位置請改輸出資料夾。
- 還原時會略過更多不安全的路徑（帶冒號、`NUL` 等裝置名稱、以點或空白結尾），略過的檔案會列在失敗清單。以前 `NUL` 會算成還原成功，但其實沒有寫入。

## v1.3.0 (2026-12-23)

### 新介面（ui-kit 4.0）

- 改成 4 個分頁：打包、還原、部署複製、紀錄。設定檔移到頁首的下拉選單，⋯ 選單可以另存、覆寫、改名、刪除。改了條件會顯示「未儲存的變更」。
- 拿掉「預覽（Dry-Run）」按鈕：改了來源、範圍或目標就自動預覽，顯示檔案數、大小、找不到和已排除的數量。執行前如果預覽過期，會先重算。
- 打包範圍改成一列一項：開關、排除樣式標籤、每項的檔數和大小；內建範圍改成「專案／全域／專案＋全域」切換。
- 執行按鈕放在底部固定列；執行中按鈕會鎖住，頁首顯示「處理中…」，不再誤報「伺服器未回應」。
- 還原頁可以拖放 ZIP（到打包資料夾和紀錄裡找同名檔）、從「最近打包」選，並顯示打包資訊。原本位置在這台電腦上不存在時，不能選「原本位置」。
- 「歷史」改成「紀錄」：按日期分組、可以篩選，顯示失敗的檔案，每筆有「複製指令」「用同樣條件再做一次」「複製路徑」。
- 還原的選檔視窗只列 .zip。打包、還原、複製的路徑各自記住，不會互相蓋掉；「最近用過」只記成功執行或從挑選器選的路徑。
- 對話框和通知改用 ui-kit 的 `tbConfirm`、`tbPrompt`、`tbToast`；頁面不再用行內 style。

### 修正

- 範圍只有一項時，預覽、打包試跑和複製試跑會壞掉（伺服器把清單回成單一物件）。
- 項目路徑可以用 `..` 或絕對路徑跳出來源資料夾，連沒勾選的 `auth.json` 都可能被收進去。現在新增時和執行時都會擋下。
- 載入、刪除設定檔時沒有檢查名稱，可以讀到或刪到資料夾外的檔案。
- 試跑會建立不存在的來源和目標資料夾。現在試跑只回報「會建立」；部署複製的來源不存在時直接報錯。
- 覆蓋檔案時先把原檔搬去備份再寫入，寫入失敗時原檔會不見。現在先寫到暫存檔再替換，備份改用複製。
- 部分檔案失敗時畫面仍顯示「完成」、紀錄記成成功。現在分成成功、部分失敗、失敗，並列出失敗的檔案；例外也會寫進紀錄。
- 紀錄裡的命令列指令重現不了（少了範圍、`-IncludeAuth`、`-NoBackup`，路徑有單引號會壞）。現在用設定檔執行時帶 `-Profile`；範圍單純時帶 `-Item`；其他情況提示「先存成設定檔」。
- 檔名樣式沒有 `<ts>` 時，同名 ZIP 會直接被刪掉。現在會先問；命令列加 `-Yes` 才直接覆蓋。
- 存設定檔時同名會直接蓋掉。現在要用「用目前畫面覆寫」。
- 還原和複製的紀錄大小都是 0 B，動作名稱顯示英文。
- 錯誤訊息直接顯示 .NET 的英文例外，所有錯誤都回 400。現在常見錯誤改成中文；輸入錯誤回 400／404／409，程式錯誤回 500。
- 查詢字串的路徑被解碼兩次，路徑有 `%` 時會讀錯檔。
- 命令列 `-Mode unpack`／`-Mode copy` 加 `-DryRun` 時，預覽完會掉進互動選單。
- 由 Hub 啟動時，自動檢查更新不再回傳 403，瀏覽器主控台不再出現錯誤訊息。
- 單獨使用時的更新程式同步為目前的共用版本。

### 命令列

- 新增 `-NamePattern`；設定檔會記住檔名樣式和部署複製的來源、目標。
- 有檔案失敗時結束代碼是 1。
- `-Item a,b` 用 `-File` 呼叫時也會正確拆開。

### 測試

- 新增 `tests\CfgCore.Tests.ps1`（Pester 5，18 項），涵蓋上面的修正。

## v1.2.4 (2026-11-15)

- 獨立版更新儲存在啟動資料夾下的 `updates/`。搬移整個資料夾時會保留目前版本。
- 從 Hub 的工具資料夾直接啟動時，會使用同一份 Hub 更新目錄。

## v1.2.3 (2026-11-15)

- 修正：玻璃主題下，下拉選單展開後的選項看不清楚；選項改用不透明的頁面底色與一般文字顏色（同步 ui-kit）。

## v1.2.2 (2026-11-15)

- 打包、解壓還原、部署複製、設定檔與歷史統一採用共用表單、按鈕、表格與通知樣式。
- 確認操作與儲存設定檔改用同主題的對話框，窄視窗可在表格區域內捲動。
- 獨立開啟使用石墨深淺色，嵌入時跟隨 Hub 的外觀。

## v1.2.0 (2026-11-13)

### 改名：Opencode Cfg Manager → Agents Cfg Manager

- 顯示名稱改為 Agents Cfg Manager（`tool.json`、頁首、`<title>`、`/api/info`、README）。
- 工具 id 改為 `agents-cfg-manager`（原 `opencode-cfg-manager`）。
- 入口檔改名：`Cfg-Manager.ps1` → `Agents-Cfg-Manager.ps1`、`Cfg-Manager-Web.ps1` → `Agents-Cfg-Manager-Web.ps1`、
  `Run-Cfg-Manager.bat` → `Run-Agents-Cfg-Manager.bat`、`Run-Cfg-Manager-Web.bat` → `Run-Agents-Cfg-Manager-Web.bat`。
  自訂的排程或捷徑若直接呼叫舊檔名，請改用新檔名。
- 資料夾改為 `%LOCALAPPDATA%\DevToolbox\agents-cfg-manager`（`%DEVTOOLBOX_DATA%` 下同理）。
  第一次啟動時若新資料夾不存在、舊的 `opencode-cfg-manager` 存在，會整份複製過來；舊資料夾保留不刪，確認無誤後可自行刪除。
- 打包檔名預設樣式改為 `agents-cfg_<ts>_<label>.zip`（已存的設定檔裡自訂的樣式不受影響）。
- 在 Dev-Toolbox 中的子模組資料夾改為 `tools/Agents-Cfg-Manager`；GitHub repo 名稱（`cfg-manager`）不變。

### 變更

- 頂部改用與 Git Ref Manager 一致的兩列配置，實際 port 放在連線狀態左側，分頁獨立成一列。

## v1.1.2 (2026-11-11)

- 寬螢幕配置：移除 `main` 的 1180px 上限，內容隨視窗撐滿，左右 padding 改 clamp 響應式

## v1.1.1 (2026-11-10)

- Dev-Toolbox 嵌入支援：`?embedded=1` 時隱藏品牌與 port 資訊（Hub 已顯示），保留分頁導覽
- 導入 Dev-Toolbox 設計系統：`ui/ui-kit.css`（`Sync-UiKit.ps1` 同步），連結於 `style.css` 之前；
  `:root` 補 `color-scheme: dark`（本工具只有深色）

## v1.1.0 (2026-11-10)

- TOOL-SPEC v1 合規：`tool.json`、啟動印 `READY` 行、`-ParentPid` 跟隨 Hub 結束、
  `-DataDir` 與 `%LOCALAPPDATA%\DevToolbox\opencode-cfg-manager`（舊 profiles／history 首次自動搬移）、
  `GET /api/health`、`GET /api/info`、安全標頭與 Host／Origin／`X-Toolbox-Request` 檢查
- 錯誤回應統一為 `{ ok:false, error:{ code, message, detail } }`；前端同步
- `-OpenBrowser` 改為明顯開啟瀏覽器（舊 `-NoBrowser` 移除）；雙擊 Run-Web.bat 預設開瀏覽器
- packs 預設輸出改到資料目錄下的 `packs\`

## v1.0.0

- 初版：CLI 與 Web 的打包／部署／設定檔管理
