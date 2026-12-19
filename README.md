# Agents Cfg Manager

打包、還原和部署 AI agent 的設定檔，例如 `opencode.json`、`AGENTS.md`、`Ai-Data\` 和 `.opencode\`。

[文件](https://tpe28601.github.io/Dev-Toolbox/cfg-manager) · [下載最新版](https://github.com/tpe28601/cfg-manager/releases/latest) · [CHANGELOG](CHANGELOG.md)

![Agents Cfg Manager 主畫面](https://tpe28601.github.io/Dev-Toolbox/shots/cfg-manager/pack-1.png)

## 功能

- **打包**：把選定的設定檔壓成一個 ZIP，附檔案清單。
- **解壓還原**：還原到原位置或另一個專案。
- **部署複製**：直接把設定複製到另一個資料夾。
- **設定檔**：把常用的來源和範圍存起來，網頁和 CLI 共用。

所有動作都可以先預覽，只新增或覆蓋，不會刪除檔案；覆蓋前會備份。`auth.json` 預設不收錄。

## 需求

- Windows 10 或 11。
- Windows PowerShell 5.1 或 7.x，不需要其他套件。

## 安裝與更新

- **透過 [Dev-Toolbox Hub](https://github.com/tpe28601/Dev-Toolbox)**：在「管理工具」安裝，更新也由 Hub 管理。
- **單獨使用**：到 [Releases](https://github.com/tpe28601/cfg-manager/releases/latest) 下載 ZIP，解壓後執行 `Run-Agents-Cfg-Manager-Web.bat`。有新版時頁首會出現下載圖示。

## 快速開始

1. 執行 `Run-Agents-Cfg-Manager-Web.bat`，瀏覽器會開啟網頁（預設 port 8712）。
2. 在「打包」填來源根目錄，勾選要收的項目。
3. 按「預覽（Dry-Run）」確認清單，再按「執行打包」。

命令列選單用 `Run-Agents-Cfg-Manager.bat`，腳本可以直接呼叫：

```powershell
.\Agents-Cfg-Manager.ps1 -Mode pack -SourceRoot C:\src\sample -OutZip C:\out\cfg.zip -DryRun
```

## 文件

- [常用操作](https://tpe28601.github.io/Dev-Toolbox/cfg-manager#常用操作)、[安全規則](https://tpe28601.github.io/Dev-Toolbox/cfg-manager#安全規則)
- [CLI](https://tpe28601.github.io/Dev-Toolbox/cfg-manager#cli)、[疑難排解](https://tpe28601.github.io/Dev-Toolbox/cfg-manager#疑難排解)

## 資料存放位置

`%LOCALAPPDATA%\DevToolbox\agents-cfg-manager\`，包含設定檔、歷史和預設的輸出資料夾。可以用環境變數 `DEVTOOLBOX_DATA` 或 `-DataDir` 換位置。

## 開發與測試

目前沒有自動測試。修改後請用 `-DryRun` 對照預覽結果，再用假資料夾實際跑一次打包、還原和複製。

## 授權

[MIT](LICENSE)。介面圖示來自 [Lucide](https://lucide.dev)（ISC 授權）。
