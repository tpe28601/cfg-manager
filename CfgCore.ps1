# ============================================================
#  CfgCore.ps1 - Agents Cfg Manager 共用核心函式
#  CLI (Agents-Cfg-Manager.ps1) 與 Web (Agents-Cfg-Manager-Web.ps1) 共用同一套邏輯
#  相容 PowerShell 5.1 與 7.x
# ============================================================

if (-not ('System.IO.Compression.ZipFile' -as [type])) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
}
if (-not ('System.IO.Compression.ZipArchiveMode' -as [type])) {
    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
}

$script:OcfToolVersion = '1.3.0'
$script:OcfPrefix      = 'files/'
$script:OcfRoot        = $PSScriptRoot

# ---------- 資料目錄（TOOL-SPEC 第 6 節）：-DataDir > DEVTOOLBOX_DATA > %LOCALAPPDATA%\DevToolbox\<id> ----------
# 舊版資料放在工具資料夾（profiles\、job-history.jsonl、packs\），第一次啟動時複製到新位置（不刪舊檔）。
$script:OcfDataDir = $null

function Initialize-OcfData([string]$Override) {
    $base = if ($env:DEVTOOLBOX_DATA) { $env:DEVTOOLBOX_DATA }
            elseif ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'DevToolbox' }
            else { Join-Path $env:TEMP 'DevToolbox' }
    $dir = if ($Override) { [System.IO.Path]::GetFullPath($Override) } else { Join-Path $base 'agents-cfg-manager' }
    # v1.2.0 改名：舊 id 的資料夾（opencode-cfg-manager）在新資料夾不存在時整份複製過來，舊資料夾保留不刪
    if (-not $Override -and -not (Test-Path -LiteralPath $dir)) {
        $renamed = Join-Path $base 'opencode-cfg-manager'
        if (Test-Path -LiteralPath $renamed) { Copy-Item -LiteralPath $renamed -Destination $dir -Recurse }
    }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $profiles = Join-Path $dir 'profiles'
    if ((Test-Path -LiteralPath $profiles) -ne $true) {
        $legacy = Join-Path $script:OcfRoot 'profiles'
        if (Test-Path -LiteralPath $legacy) { Copy-Item -LiteralPath $legacy -Destination $profiles -Recurse }
        else { New-Item -ItemType Directory -Path $profiles -Force | Out-Null }
    }
    $hist = Join-Path $dir 'history.jsonl'
    if (-not (Test-Path -LiteralPath $hist)) {
        $legacyHist = Join-Path $script:OcfRoot 'job-history.jsonl'
        if (Test-Path -LiteralPath $legacyHist) { Copy-Item -LiteralPath $legacyHist -Destination $hist }
    }
    $script:OcfDataDir    = $dir
    $script:OcfProfileDir = $profiles
    $script:OcfHistoryFile = $hist
    $dir
}
Initialize-OcfData | Out-Null

# ---------- 基本路徑 ----------

function Get-OcfGlobalConfigRoot { Join-Path $env:USERPROFILE '.config\opencode' }
function Get-OcfShareRoot        { Join-Path $env:USERPROFILE '.local\share\opencode' }
function Get-OcfPacksDir {
    $d = Join-Path $script:OcfDataDir 'packs'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    $d
}
function Get-OcfSuggestedSourceRoot {
    $last = Get-OcfLastProfile
    if ($last -and $last.sourceRoot -and (Test-Path -LiteralPath $last.sourceRoot)) { return $last.sourceRoot }
    $env:USERPROFILE
}

# ---------- 預設範圍 ----------

function Get-OcfDefaultItems {
    @(
        [pscustomobject]@{ path='opencode.json';  enabled=$true; exclude=@() }
        [pscustomobject]@{ path='opencode.jsonc'; enabled=$true; exclude=@() }
        [pscustomobject]@{ path='AGENTS.md';      enabled=$true; exclude=@() }
        [pscustomobject]@{ path='Ai-Data';        enabled=$true; exclude=@() }
        [pscustomobject]@{ path='.opencode';      enabled=$true; exclude=@() }
    )
}

function Get-OcfGlobalItems {
    @(
        [pscustomobject]@{ path='opencode.jsonc'; enabled=$true; exclude=@() }
        [pscustomobject]@{ path='opencode.json';  enabled=$true; exclude=@() }
        [pscustomobject]@{ path='cli.json';       enabled=$true; exclude=@() }
        [pscustomobject]@{ path='service.json';   enabled=$true; exclude=@() }
        [pscustomobject]@{ path='package.json';   enabled=$true; exclude=@() }
        [pscustomobject]@{ path='skills';         enabled=$true; exclude=@() }
        [pscustomobject]@{ path='skill';          enabled=$true; exclude=@() }
        [pscustomobject]@{ path='agents';         enabled=$true; exclude=@() }
        [pscustomobject]@{ path='agent';          enabled=$true; exclude=@() }
        [pscustomobject]@{ path='commands';       enabled=$true; exclude=@() }
        [pscustomobject]@{ path='command';        enabled=$true; exclude=@() }
        [pscustomobject]@{ path='modes';          enabled=$true; exclude=@() }
        [pscustomobject]@{ path='plugins';        enabled=$true; exclude=@() }
    )
}

function Get-OcfAllItems {
    @(Get-OcfDefaultItems) + @(Get-OcfGlobalItems | ForEach-Object {
        [pscustomobject]@{ path=$_.path; enabled=$false; exclude=$_.exclude; base=(Get-OcfGlobalConfigRoot) }
    })
}

function Get-OcfItemsByPreset {
    param([string]$Preset)
    switch ($Preset) {
        'project' { @(Get-OcfDefaultItems) }
        'global'  { @(Get-OcfGlobalItems) }
        'all'     { @(Get-OcfAllItems) }
        default   { @(Get-OcfDefaultItems) }
    }
}

# ---------- 小工具 ----------

function Write-OcfText {
    param([string]$Path, [string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}
function Read-OcfText {
    param([string]$Path)
    [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}
function ConvertTo-OcfJson { param($Object,[int]$Depth=12) (ConvertTo-Json -InputObject $Object -Depth $Depth -Compress:$false) }

# 使用者看得懂的錯誤：帶錯誤代碼與 HTTP 狀態，Web 端據此回 400/404/409，其他例外回 500
function Throw-OcfUser {
    param([Parameter(Mandatory)][string]$Message, [string]$Code = 'BAD_REQUEST', [int]$Status = 400)
    $ex = New-Object System.InvalidOperationException($Message)
    $ex.Data['ocfCode'] = $Code
    $ex.Data['ocfStatus'] = $Status
    throw $ex
}

# 把 .NET 例外轉成中文短句（失敗清單、紀錄與錯誤訊息共用）
function Format-OcfError {
    param($Err)
    $ex = if ($Err -is [System.Management.Automation.ErrorRecord]) { $Err.Exception } else { $Err }
    while ($ex -is [System.Management.Automation.MethodInvocationException] -and $ex.InnerException) { $ex = $ex.InnerException }
    if ($null -eq $ex) { return '未知錯誤' }
    if ($ex.Data -and $ex.Data['ocfCode']) { return $ex.Message }
    $msg = [string]$ex.Message
    if ($ex -is [System.UnauthorizedAccessException]) { return '沒有權限（檔案可能是唯讀，或需要系統管理員權限）' }
    if ($ex -is [System.IO.FileNotFoundException])     { return '找不到檔案' }
    if ($ex -is [System.IO.DirectoryNotFoundException]) { return '找不到資料夾' }
    if ($ex -is [System.IO.PathTooLongException])      { return '路徑太長' }
    if ($ex -is [System.IO.IOException]) {
        if ($msg -match 'being used by another process|另一個程序|另一个进程') { return '檔案正被其他程式使用' }
        if ($msg -match 'not enough space|disk full|磁碟空間') { return '磁碟空間不足' }
        return "讀寫失敗：$msg"
    }
    if ($ex -is [System.IO.InvalidDataException]) { return 'ZIP 檔損壞或不是 ZIP' }
    if ($ex -is [System.ArgumentException] -and $msg -match 'path|路徑|Illegal characters') { return "路徑格式不正確：$msg" }
    $msg
}

# 項目路徑只能是來源底下的相對路徑：不能是磁碟機代號、UNC、/ 開頭，也不能有 .. 這一層
function Test-OcfItemPath {
    param([string]$Path)
    if (-not $Path -or -not $Path.Trim()) { return $false }
    if ($Path -match '^[a-zA-Z]:' -or $Path -match '^[\\/]') { return $false }
    if ($Path -match '(^|[\\/])\.\.([\\/]|$)') { return $false }
    if ($Path -match '[<>"|]') { return $false }
    $true
}

# 單一檔名或資料夾名稱：不能有路徑分隔、冒號（NTFS 資料流）、萬用字元、控制字元，
# 不能以點或空白結尾（Windows 會去掉，「.. 」會變成「..」），也不能是 NUL、CON 這類裝置名稱
function Test-OcfLeafName {
    param([string]$Name)
    if (-not $Name -or $Name -match '[<>:"/\\|?*\x00-\x1f]' -or $Name -match '[. ]$') { return $false }
    $Name -notmatch '^(con|prn|aux|nul|com\d|lpt\d) *(\.|$)'
}

# ZIP 內容的相對路徑（\ 分隔）：每一層都要是合法名稱
function Test-OcfEntryPath {
    param([string]$Rel)
    if (-not $Rel) { return $false }
    foreach ($part in $Rel.Split('\')) { if (-not (Test-OcfLeafName $part)) { return $false } }
    $true
}

# PowerShell 單引號字串：' 要寫成 ''
function ConvertTo-OcfPsQuote { param([string]$Text) "'" + ($Text -replace "'", "''") + "'" }

function Format-OcfBytes {
    param([object]$Bytes)
    if ($null -eq $Bytes) { return '-' }
    $b = [double]$Bytes
    if ($b -lt 1KB)  { return "$b B" }
    if ($b -lt 1MB)  { return ('{0:N1} KB' -f ($b/1KB)) }
    if ($b -lt 1GB)  { return ('{0:N1} MB' -f ($b/1MB)) }
    ('{0:N2} GB' -f ($b/1GB))
}

function Convert-OcfItem {
    param($Item)
    $p = ''; $en = $true; $ex = @(); $base = ''
    if ($Item -is [string]) { $p = $Item }
    elseif ($null -ne $Item) {
        if ($null -ne $Item.path)    { $p = [string]$Item.path }
        if ($null -ne $Item.enabled) { $en = [bool]$Item.enabled }
        if ($null -ne $Item.exclude) { $ex = @($Item.exclude | Where-Object { $_ }) }
        if ($null -ne $Item.base)    { $base = [string]$Item.base }
    }
    [pscustomobject]@{ path=$p; enabled=$en; exclude=@($ex); base=$base }
}

function Test-OcfSkipPath {
    param([string]$Rel)
    $segs = $Rel -split '[\\/]'
    foreach ($s in $segs) { if ($s -ieq 'node_modules') { return $true } }
    $leaf = $segs[$segs.Count-1]
    foreach ($n in @('opencode.db','opencode.db-shm','opencode.db-wal')) { if ($leaf -ieq $n) { return $true } }
    return $false
}

function Test-OcfMatchExclude {
    param([string]$Name, [string[]]$Patterns)
    foreach ($pat in @($Patterns)) { if ($Name -like $pat) { return $true } }
    return $false
}

function Test-OcfInside {
    param([string]$Inner, [string]$Outer)
    $n1 = (Get-OcfFullN $Inner); $n2 = (Get-OcfFullN $Outer)
    if (-not $n1 -or -not $n2) { return $false }
    if ($n1 -ieq $n2) { return $true }
    $a = $n1.ToLowerInvariant().Replace('/', '\'); $b = $n2.ToLowerInvariant().Replace('/', '\').TrimEnd('\')
    return $a.StartsWith($b + '\')
}
function Get-OcfFullN {
    param([string]$Path)
    if (-not $Path) { return $null }
    try {
        if (Test-Path -LiteralPath $Path) { return (Get-Item -LiteralPath $Path -Force).FullName.TrimEnd('\') }
        return [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    } catch { return $null }
}

function New-OcfTargetRoot {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
    (Get-Item -LiteralPath $Path -Force).FullName.TrimEnd('\')
}

# 解析目標資料夾：存在就回完整路徑；不存在時試跑只回報「會建立」，正式執行才建立
function Resolve-OcfTargetRoot {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Path, [switch]$DryRun, [string]$What = '目標資料夾')
    if (-not $Path -or -not $Path.Trim()) { Throw-OcfUser "請填$What" 'TARGET_REQUIRED' }
    if (Test-Path -LiteralPath $Path -PathType Leaf) { Throw-OcfUser "$What 是一個檔案，不是資料夾：$Path" 'TARGET_IS_FILE' }
    if (Test-Path -LiteralPath $Path -PathType Container) {
        return [pscustomobject]@{ Full = (Get-Item -LiteralPath $Path -Force).FullName.TrimEnd('\'); WillCreate = $false }
    }
    $full = try { [System.IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { Throw-OcfUser "$What 路徑格式不正確：$Path" 'BAD_PATH' }
    if (-not $DryRun) { $full = New-OcfTargetRoot -Path $full }
    [pscustomobject]@{ Full = $full; WillCreate = $true }
}

# 先寫到同資料夾的暫存檔，再換掉原檔。備份用複製，寫入失敗時原檔還在。
function Write-OcfFileSafely {
    param(
        [Parameter(Mandatory)][string]$Dest,
        [Parameter(Mandatory)][scriptblock]$Writer,   # 參數：暫存檔路徑
        [string]$BackupPath
    )
    $dir = Split-Path -Parent $Dest
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = Join-Path $dir ('.' + [System.IO.Path]::GetFileName($Dest) + '.' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.acm-tmp')
    $backedUp = $false
    try {
        & $Writer $tmp
        if (Test-Path -LiteralPath $Dest) {
            if ($BackupPath) {
                $bpd = Split-Path -Parent $BackupPath
                if ($bpd -and -not (Test-Path -LiteralPath $bpd)) { New-Item -ItemType Directory -Path $bpd -Force | Out-Null }
                [System.IO.File]::Copy($Dest, $BackupPath, $true)
                $backedUp = $true
            }
            [System.IO.File]::Replace($tmp, $Dest, [NullString]::Value)
        } else {
            [System.IO.File]::Move($tmp, $Dest)
        }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
    $backedUp
}

function Get-OcfComposeZipPath {
    param([string]$ZipDir, [string]$NamePattern, [string]$Label, [string]$OutZip)
    if ($OutZip) { return [System.IO.Path]::GetFullPath($OutZip) }
    if (-not $ZipDir) { $ZipDir = Get-OcfPacksDir }
    if (-not $Label)  { $Label = 'project' }
    if (-not $NamePattern) { $NamePattern = 'agents-cfg_<ts>_<label>.zip' }
    $name = $NamePattern.Replace('<ts>', (Get-Date -Format 'yyyyMMdd-HHmmss')).Replace('<label>', $Label)
    if (-not (Test-OcfLeafName $name)) {
        Throw-OcfUser "ZIP 檔名不合法：$name。標籤和檔名樣式不能有 \ / : * ? `" < > |，也不能帶路徑；要換資料夾請改輸出資料夾" 'BAD_ZIP_NAME'
    }
    [System.IO.Path]::GetFullPath((Join-Path $ZipDir $name))
}

# ---------- 解析項目 → 實際檔案清單 ----------

function Resolve-OcfItems {
    param(
        [Parameter(Mandatory)][string]$SourceRoot,
        [AllowEmptyCollection()][object[]]$Items
    )
    if (-not $SourceRoot) { Throw-OcfUser '請填來源資料夾' 'SOURCE_REQUIRED' }
    if (-not (Test-Path -LiteralPath $SourceRoot -PathType Container)) { Throw-OcfUser "來源資料夾不存在：$SourceRoot" 'SOURCE_NOT_FOUND' }
    $rootFull = (Get-Item -LiteralPath $SourceRoot -Force).FullName.TrimEnd('\')
    $rootLen  = $rootFull.Length

    $seen  = @{}
    $files = New-Object System.Collections.Generic.List[object]
    $stats = New-Object System.Collections.Generic.List[object]

    foreach ($raw in @($Items)) {
        $it = Convert-OcfItem -Item $raw
        if (-not $it.path) { continue }
        $stat = [pscustomobject]@{ Path=$it.path; Found=$false; Count=0; Bytes=[long]0; Error=$null; Excluded=0 }
        if (-not $it.enabled) { $stat.Error = '(未啟用)'; $stats.Add($stat); continue }
        if (-not (Test-OcfItemPath $it.path)) { $stat.Error = '路徑不合法：要填來源底下的相對路徑，不能用磁碟機代號或「..」'; $stats.Add($stat); continue }

        # 指定 base 時（all preset 的全域項目）改從該根解析，並改寫相對路徑
        $srcBase = $rootFull; $srcBaseLen = $rootLen; $relOverride = $null
        if ($it.base) {
            if (-not (Test-Path -LiteralPath $it.base)) { $stat.Error = "base 不存在: $($it.base)"; $stats.Add($stat); continue }
            $srcBase = (Get-Item -LiteralPath $it.base -Force).FullName.TrimEnd('\')
            $srcBaseLen = $srcBase.Length
            $relOverride = '~\.config\opencode'
        }

        $safeBase = $srcBase.Replace('[','`[').Replace(']','`]')
        $pattern  = Join-Path $safeBase $it.path
        $targets  = @(Get-Item -Path $pattern -Force -ErrorAction SilentlyContinue)
        if ($targets.Count -eq 0) { $stat.Error = '找不到（略過）'; $stats.Add($stat); continue }
        $stat.Found = $true

        foreach ($t in $targets) {
            $collect = New-Object System.Collections.Generic.List[object]
            if ($t.PSIsContainer) {
                foreach ($f in (Get-ChildItem -LiteralPath $t.FullName -Recurse -Force -ErrorAction SilentlyContinue)) {
                    if ($f.PSIsContainer) { continue }
                    if (Test-OcfMatchExclude $f.Name $it.exclude) { $stat.Excluded++; continue }
                    $collect.Add($f)
                }
            } else {
                if (-not (Test-OcfMatchExclude $t.Name $it.exclude)) { $collect.Add($t) } else { $stat.Excluded++ }
            }
            foreach ($f in $collect) {
                # 保險：萬一透過連結跑到來源外面，就不收
                if (-not $f.FullName.ToLowerInvariant().StartsWith($srcBase.ToLowerInvariant() + [System.IO.Path]::DirectorySeparatorChar) -and
                    -not $f.FullName.ToLowerInvariant().StartsWith($srcBase.ToLowerInvariant() + '\')) { continue }
                $rel = if ($relOverride) { Join-Path $relOverride $f.FullName.Substring($srcBaseLen+1) } else { $f.FullName.Substring($srcBaseLen+1) }
                if (Test-OcfSkipPath $rel) { continue }
                $key = $rel.ToLowerInvariant()
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                $files.Add([pscustomobject]@{ Rel=$rel; Full=$f.FullName; Length=$f.Length })
                $stat.Count++; $stat.Bytes += $f.Length
            }
        }
        $stats.Add($stat)
    }

    $total = [long]0; foreach ($f in $files) { $total += $f.Length }
    [pscustomobject]@{
        SourceRoot = $rootFull
        Files      = $files.ToArray()
        Items      = $stats.ToArray()
        Count      = $files.Count
        TotalBytes = $total
    }
}

# ---------- 打包 ----------

function Pack-Ocf {
    param(
        [Parameter(Mandatory)][string]$SourceRoot,
        [string]$OutZip,
        [string]$ZipDir,
        [string]$NamePattern,
        [AllowEmptyCollection()][object[]]$Items,
        [string]$Label = 'project',
        [switch]$IncludeAuth,
        [switch]$Overwrite,
        [switch]$DryRun
    )
    $resolved = Resolve-OcfItems -SourceRoot $SourceRoot -Items $Items

    # 選擇性收錄 auth.json（放在 .share\ 下，還原時可手動搬回 ~/.local/share/opencode）
    $authFile = $null
    if ($IncludeAuth) {
        $authPath = Join-Path (Get-OcfShareRoot) 'auth.json'
        if (Test-Path -LiteralPath $authPath) {
            $ai = Get-Item -LiteralPath $authPath -Force
            $authFile = [pscustomobject]@{ Rel='.share\auth.json'; Full=$ai.FullName; Length=$ai.Length }
        }
    }

    $allFiles = @($resolved.Files)
    if ($authFile) { $allFiles += $authFile }

    $authMissing = [bool]($IncludeAuth -and -not $authFile)
    $zipPath = Get-OcfComposeZipPath -ZipDir $ZipDir -NamePattern $NamePattern -Label $Label -OutZip $OutZip
    $totalBytes = [long](($allFiles | Measure-Object -Property Length -Sum).Sum)
    if ($DryRun) {
        return [pscustomobject]@{
            DryRun=$true; SourceRoot=$resolved.SourceRoot
            Items=$resolved.Items; Files=$allFiles
            Count=$allFiles.Count; TotalBytes=$totalBytes
            ZipOut=$zipPath; ZipExists=(Test-Path -LiteralPath $zipPath); AuthMissing=$authMissing
        }
    }

    if ($allFiles.Count -eq 0) { Throw-OcfUser '沒有可打包的檔案，請確認來源和範圍' 'NOTHING_TO_PACK' }
    if ((Test-Path -LiteralPath $zipPath) -and -not $Overwrite) {
        Throw-OcfUser "已經有同名的 ZIP：$zipPath" 'ZIP_EXISTS' 409
    }
    $zipParent = Split-Path -Parent $zipPath
    if ($zipParent -and -not (Test-Path -LiteralPath $zipParent)) { New-Item -ItemType Directory -Path $zipParent -Force | Out-Null }
    # 先寫暫存檔，成功後才換掉同名舊檔
    $zipTmp = $zipPath + '.acm-tmp'
    if (Test-Path -LiteralPath $zipTmp) { Remove-Item -LiteralPath $zipTmp -Force }

    $manifest = [ordered]@{
        tool        = 'agents-cfg-manager'
        version     = $script:OcfToolVersion
        created     = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        sourceRoot  = $resolved.SourceRoot
        label       = $Label
        includeAuth = [bool]$IncludeAuth
        fileCount   = $allFiles.Count
        totalBytes  = $totalBytes
        files       = @($allFiles | ForEach-Object { $_.Rel } | Sort-Object)
    }

    $failed = New-Object System.Collections.Generic.List[string]
    $zip = [System.IO.Compression.ZipFile]::Open($zipTmp, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $me = $zip.CreateEntry('manifest.json')
        $ms = $me.Open()
        $mb = [System.Text.Encoding]::UTF8.GetBytes((ConvertTo-OcfJson $manifest))
        $ms.Write($mb, 0, $mb.Length); $ms.Dispose()

        foreach ($f in $allFiles) {
            $entryName = $script:OcfPrefix + $f.Rel.Replace('\','/')
            try {
                [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.Full, $entryName) | Out-Null
            } catch {
                $failed.Add("$($f.Rel)：$(Format-OcfError $_)")
            }
        }
    } finally { $zip.Dispose() }

    if ($failed.Count -gt 0 -and $failed.Count -eq $allFiles.Count) {
        Remove-Item -LiteralPath $zipTmp -Force -ErrorAction SilentlyContinue
        Throw-OcfUser "打包失敗，所有檔案都讀不到。第一筆：$($failed[0])" 'PACK_FAILED'
    }
    try {
        if (Test-Path -LiteralPath $zipPath) { [System.IO.File]::Replace($zipTmp, $zipPath, [NullString]::Value) }
        else { [System.IO.File]::Move($zipTmp, $zipPath) }
    } finally {
        if (Test-Path -LiteralPath $zipTmp) { Remove-Item -LiteralPath $zipTmp -Force -ErrorAction SilentlyContinue }
    }

    [pscustomobject]@{
        DryRun=$false; Zip=$zipPath
        Count=($allFiles.Count - $failed.Count); Skipped=$failed.Count
        SourceBytes=$totalBytes
        ZipBytes=(Get-Item -LiteralPath $zipPath).Length
        Failures=$failed.ToArray(); AuthMissing=$authMissing
    }
}

# ---------- 讀 zip ----------

function Read-OcfZip {
    param([Parameter(Mandatory)][string]$Zip)
    if (-not $Zip) { Throw-OcfUser '請選擇 ZIP 檔' 'ZIP_REQUIRED' }
    if (-not (Test-Path -LiteralPath $Zip -PathType Leaf)) { Throw-OcfUser "找不到 ZIP 檔：$Zip" 'ZIP_NOT_FOUND' 404 }
    $z = [System.IO.Compression.ZipFile]::OpenRead((Get-OcfFullN $Zip))
    try {
        $manifest = $null
        $me = $z.GetEntry('manifest.json')
        if ($me) {
            $sr = New-Object System.IO.StreamReader($me.Open(), [System.Text.Encoding]::UTF8)
            try { $manifest = ConvertFrom-Json $sr.ReadToEnd() } finally { $sr.Dispose() }
        }
        $files = @($z.Entries | Where-Object { $_.FullName.StartsWith($script:OcfPrefix) -and -not $_.FullName.EndsWith('/') } |
            ForEach-Object { [pscustomobject]@{ Rel=$_.FullName.Substring($script:OcfPrefix.Length).Replace('/','\'); Length=$_.Length } })
    } finally { $z.Dispose() }
    [pscustomobject]@{
        Zip=$Zip; Manifest=$manifest; Count=$files.Count
        Bytes=(($files | Measure-Object -Property Length -Sum).Sum)
        Files=$files
    }
}

# ---------- 解壓 ----------

function Expand-Ocf {
    param(
        [Parameter(Mandatory)][string]$Zip,
        [Parameter(Mandatory)][AllowEmptyString()][string]$TargetRoot,
        [switch]$DryRun,
        [switch]$NoBackup
    )
    $data = Read-OcfZip -Zip $Zip
    if (-not $data.Manifest) { Throw-OcfUser '這個 ZIP 沒有 manifest.json，不是本工具打包的' 'NOT_OCF_ZIP' }
    $tr = Resolve-OcfTargetRoot -Path $TargetRoot -DryRun:$DryRun -What '還原目標資料夾'
    $rootFull = $tr.Full

    $z = [System.IO.Compression.ZipFile]::OpenRead((Get-OcfFullN $Zip))
    try {
        $plan = New-Object System.Collections.Generic.List[object]
        $new = 0; $over = 0
        $bad = New-Object System.Collections.Generic.List[string]
        foreach ($fe in $data.Files) {
            if (-not (Test-OcfEntryPath $fe.Rel)) { $bad.Add($fe.Rel); continue }
            $dest = Join-Path $rootFull $fe.Rel
            $entry = $z.GetEntry($script:OcfPrefix + $fe.Rel.Replace('\','/'))
            if (-not $entry) { continue }
            $exists = (-not $tr.WillCreate) -and (Test-Path -LiteralPath $dest)
            if ($exists) { $over++ } else { $new++ }
            $plan.Add([pscustomobject]@{ Rel=$fe.Rel; Entry=$entry; Dest=$dest; Exists=$exists; Length=[long]$entry.Length })
        }

        if ($DryRun) {
            return [pscustomobject]@{
                DryRun=$true; TargetRoot=$rootFull; WillCreate=$tr.WillCreate; Manifest=$data.Manifest
                Count=$plan.Count; New=$new; Overwrite=$over; UnsafeSkipped=$bad.Count
                Bytes=[long](($plan | Measure-Object -Property Length -Sum).Sum)
                OverwriteList=@($plan | Where-Object { $_.Exists } | ForEach-Object { $_.Rel } | Select-Object -First 200)
            }
        }

        $ts = Get-Date -Format 'yyyyMMdd-HHmmss'
        $backupRoot = $null; $backed = 0; $written = 0; $bytes = [long]0
        $failed = New-Object System.Collections.Generic.List[string]
        foreach ($rel in $bad) { $failed.Add("${rel}：路徑不安全，已略過") }
        foreach ($p in $plan) {
            try {
                $bp = $null
                if ($p.Exists -and -not $NoBackup) {
                    if (-not $backupRoot) { $backupRoot = Join-Path $rootFull ("_backup\restore-$ts") }
                    $bp = Join-Path $backupRoot $p.Rel
                }
                $entry = $p.Entry
                if (Write-OcfFileSafely -Dest $p.Dest -BackupPath $bp -Writer { param($tmp) [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $tmp, $true) }) { $backed++ }
                $written++; $bytes += $p.Length
            } catch { $failed.Add("$($p.Rel)：$(Format-OcfError $_)") }
        }
    } finally { $z.Dispose() }

    [pscustomobject]@{
        DryRun=$false; TargetRoot=$rootFull; Count=$written; Bytes=$bytes
        New=$new; Overwrite=$over; BackedUp=$backed; BackupRoot=$backupRoot; Failures=$failed.ToArray()
    }
}

# ---------- 目錄 → 目錄部署複製 ----------

function Copy-Ocf {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$SourceRoot,
        [Parameter(Mandatory)][AllowEmptyString()][string]$TargetRoot,
        [AllowEmptyCollection()][object[]]$Items,
        [switch]$DryRun,
        [switch]$NoBackup
    )
    if (-not $SourceRoot) { Throw-OcfUser '請填來源資料夾' 'SOURCE_REQUIRED' }
    if (-not (Test-Path -LiteralPath $SourceRoot -PathType Container)) { Throw-OcfUser "來源資料夾不存在：$SourceRoot" 'SOURCE_NOT_FOUND' }
    $srcFull = (Get-Item -LiteralPath $SourceRoot -Force).FullName.TrimEnd('\')
    # 先只解析、不建立，檢查完才建立目標
    $tr = Resolve-OcfTargetRoot -Path $TargetRoot -DryRun -What '目標資料夾'
    $tgtFull = $tr.Full
    if ($srcFull -ieq $tgtFull) { Throw-OcfUser '來源和目標是同一個資料夾' 'SAME_FOLDER' }
    if (Test-OcfInside $tgtFull $srcFull) { Throw-OcfUser "目標在來源裡面，會一直複製到自己：$tgtFull" 'TARGET_INSIDE_SOURCE' }
    if (Test-OcfInside $srcFull $tgtFull) { Throw-OcfUser "來源在目標裡面，會一直複製到自己：$srcFull" 'SOURCE_INSIDE_TARGET' }

    $resolved = Resolve-OcfItems -SourceRoot $srcFull -Items $Items

    $plan = New-Object System.Collections.Generic.List[object]
    $new = 0; $over = 0
    foreach ($f in $resolved.Files) {
        $dest = Join-Path $tgtFull $f.Rel
        $exists = (-not $tr.WillCreate) -and (Test-Path -LiteralPath $dest)
        if ($exists) { $over++ } else { $new++ }
        $plan.Add([pscustomobject]@{ Rel=$f.Rel; Src=$f.Full; Dest=$dest; Exists=$exists; Length=[long]$f.Length })
    }

    if ($DryRun) {
        return [pscustomobject]@{
            DryRun=$true; SourceRoot=$srcFull; TargetRoot=$tgtFull; WillCreate=$tr.WillCreate
            Items=$resolved.Items; Count=$plan.Count; New=$new; Overwrite=$over; Bytes=[long]$resolved.TotalBytes
            OverwriteList=@($plan | Where-Object { $_.Exists } | ForEach-Object { $_.Rel } | Select-Object -First 200)
        }
    }

    if ($tr.WillCreate) { $tgtFull = New-OcfTargetRoot -Path $tgtFull }
    $ts = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backupRoot = $null; $backed = 0; $written = 0; $bytes = [long]0
    $failed = New-Object System.Collections.Generic.List[string]
    foreach ($p in $plan) {
        try {
            $bp = $null
            if ($p.Exists -and -not $NoBackup) {
                if (-not $backupRoot) { $backupRoot = Join-Path $tgtFull ("_backup\deploy-$ts") }
                $bp = Join-Path $backupRoot $p.Rel
            }
            $src = $p.Src
            if (Write-OcfFileSafely -Dest $p.Dest -BackupPath $bp -Writer { param($tmp) [System.IO.File]::Copy($src, $tmp, $true) }) { $backed++ }
            $written++; $bytes += $p.Length
        } catch { $failed.Add("$($p.Rel)：$(Format-OcfError $_)") }
    }

    [pscustomobject]@{
        DryRun=$false; SourceRoot=$srcFull; TargetRoot=$tgtFull; Count=$written; Bytes=$bytes
        New=$new; Overwrite=$over; BackedUp=$backed; BackupRoot=$backupRoot; Failures=$failed.ToArray()
    }
}

# ---------- Profiles ----------

function Get-OcfProfileDir {
    if (-not (Test-Path -LiteralPath $script:OcfProfileDir)) { New-Item -ItemType Directory -Path $script:OcfProfileDir -Force | Out-Null }
    $script:OcfProfileDir
}
function Get-OcfProfileNameError {
    param([string]$Name)
    if (-not $Name -or -not $Name.Trim()) { return '請輸入設定檔名稱' }
    if ($Name -match '[\\/:*?"<>|]') { return '名稱不能有 \ / : * ? " < > |' }
    if ($Name -match '[\x00-\x1f]') { return '名稱不能有控制字元' }
    if ($Name -ne $Name.Trim() -or $Name.EndsWith('.')) { return '名稱前後不能有空白，結尾不能是「.」' }
    if ($Name -eq '_last' -or $Name -match '^\.+$') { return "不能用「$Name」當名稱" }
    if ($Name -match '^(?i)(con|prn|aux|nul|com\d|lpt\d)$') { return "「$Name」是 Windows 保留名稱" }
    if ($Name.Length -gt 80) { return '名稱最多 80 個字' }
    $null
}
function Test-OcfProfileName { param([string]$Name) -not (Get-OcfProfileNameError $Name) }
function Get-OcfProfilePath {
    param([string]$Name)
    $err = Get-OcfProfileNameError $Name
    if ($err) { Throw-OcfUser "設定檔名稱不合法：$err" 'BAD_PROFILE_NAME' }
    Join-Path (Get-OcfProfileDir) "$Name.json"
}

function Get-OcfProfiles {
    $dir = Get-OcfProfileDir
    @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne '_last.json' } | ForEach-Object {
            $data = $null
            try { $data = ConvertFrom-Json (Read-OcfText $_.FullName) } catch {}
            [pscustomobject]@{ Name=$_.BaseName; Path=$_.FullName; Updated=$_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'); Data=$data; Broken=($null -eq $data) }
        } | Sort-Object Name)
}
function Get-OcfProfile {
    param([string]$Name)
    $p = Get-OcfProfilePath -Name $Name
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { ConvertFrom-Json (Read-OcfText $p) } catch { Throw-OcfUser "設定檔「$Name」內容壞掉了，無法讀取" 'PROFILE_BROKEN' }
}
function Save-OcfProfile {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)]$Data, [switch]$NoOverwrite)
    $p = Get-OcfProfilePath -Name $Name
    if ($NoOverwrite -and (Test-Path -LiteralPath $p)) { Throw-OcfUser "已經有設定檔「$Name」" 'PROFILE_EXISTS' 409 }
    Write-OcfText -Path $p -Text (ConvertTo-OcfJson $Data)
    [pscustomobject]@{ Name=$Name; Path=$p }
}
function Rename-OcfProfile {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$NewName)
    $p = Get-OcfProfilePath -Name $Name
    $q = Get-OcfProfilePath -Name $NewName
    if (-not (Test-Path -LiteralPath $p)) { Throw-OcfUser "找不到設定檔「$Name」" 'PROFILE_NOT_FOUND' 404 }
    if ($Name -ceq $NewName) { return [pscustomobject]@{ Name=$NewName; Path=$q } }
    if ((Test-Path -LiteralPath $q) -and -not ($Name -ieq $NewName)) { Throw-OcfUser "已經有設定檔「$NewName」" 'PROFILE_EXISTS' 409 }
    # 只改大小寫時 Windows 視為同一個檔，先搬到暫存名再搬回來
    $tmp = Join-Path (Get-OcfProfileDir) ('.rename-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.json.tmp')
    Move-Item -LiteralPath $p -Destination $tmp
    Move-Item -LiteralPath $tmp -Destination $q
    [pscustomobject]@{ Name=$NewName; Path=$q }
}
function Remove-OcfProfile {
    param([Parameter(Mandatory)][string]$Name)
    $p = Get-OcfProfilePath -Name $Name
    if (-not (Test-Path -LiteralPath $p)) { Throw-OcfUser "找不到設定檔「$Name」" 'PROFILE_NOT_FOUND' 404 }
    Remove-Item -LiteralPath $p -Force
}
function Get-OcfLastProfile {
    $p = Join-Path $script:OcfProfileDir '_last.json'
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { ConvertFrom-Json (Read-OcfText $p) } catch { $null }
}
function Save-OcfLastProfile {
    param([Parameter(Mandatory)]$Data)
    Get-OcfProfileDir | Out-Null
    Write-OcfText -Path (Join-Path $script:OcfProfileDir '_last.json') -Text (ConvertTo-OcfJson $Data)
}

# ---------- 工作歷史 ----------

function Get-OcfHistory {
    param([int]$Limit = 100)
    if (-not (Test-Path -LiteralPath $script:OcfHistoryFile)) { return @() }
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($line in (Get-Content -LiteralPath $script:OcfHistoryFile -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        if (-not $line.Trim()) { continue }
        try { $null = $out.Add((ConvertFrom-Json $line)) } catch {}
    }
    # 檔案本身就是新在前（每次 prepend），不需再反轉
    if ($out.Count -gt $Limit) { return @($out.ToArray())[0..($Limit-1)] }
    @($out.ToArray())
}
function Add-OcfHistory {
    param(
        [Parameter(Mandatory)][string]$Action, [string]$Detail = '',
        [int]$Count = 0, [long]$Bytes = 0, [string]$Status = 'ok',
        [string]$Source = '', [string]$Target = '', [string]$Profile = '', [string]$Cli = '',
        [string]$CliHint = '', [string[]]$Failures = @(), [string]$ErrorText = '', $Params = $null
    )
    $entry = [ordered]@{
        id=[guid]::NewGuid().ToString('N').Substring(0,12)
        time=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        action=$Action; detail=$Detail; count=$Count; bytes=$Bytes; status=$Status
        source=$Source; target=$Target; profile=$Profile; cli=$Cli; cliHint=$CliHint
        failures=@($Failures | Select-Object -First 20); failureCount=@($Failures).Count; error=$ErrorText
        params=$Params
    }
    $lines = @()
    if (Test-Path -LiteralPath $script:OcfHistoryFile) {
        $lines = @(Get-Content -LiteralPath $script:OcfHistoryFile -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
    }
    $lines = @((ConvertTo-Json -InputObject $entry -Depth 8 -Compress)) + $lines
    if ($lines.Count -gt 100) { $lines = $lines[0..99] }
    Write-OcfText -Path $script:OcfHistoryFile -Text (($lines -join "`r`n") + "`r`n")
    [pscustomobject]$entry
}

# 成功／部分失敗／失敗
function Get-OcfResultStatus {
    param([int]$Written, [object[]]$Failures)
    $n = @($Failures | Where-Object { $_ }).Count
    if ($n -eq 0) { return 'ok' }
    if ($Written -gt 0) { return 'partial' }
    'fail'
}

# 紀錄裡的「命令列指令」。範圍只有設定檔能完整重現（排除樣式、全域 base），所以：
#   有設定檔 → 帶 -Profile；沒有設定檔但範圍單純（沒有排除、沒有 base）→ 帶 -Item；其他 → 不給指令，回傳提示。
function Get-OcfCliCommand {
    param(
        [Parameter(Mandatory)][ValidateSet('pack','unpack','copy')][string]$Mode,
        [string]$Profile, [string]$SourceRoot, [string]$TargetRoot, [string]$Zip,
        [string]$ZipDir, [string]$NamePattern, [string]$Label,
        [object[]]$Items, [switch]$IncludeAuth, [switch]$NoBackup
    )
    $q = { param($v) ConvertTo-OcfPsQuote $v }
    $parts = New-Object System.Collections.Generic.List[string]
    $parts.Add('.\Agents-Cfg-Manager.ps1'); $parts.Add('-Mode'); $parts.Add($Mode)
    if ($Mode -eq 'unpack') {
        $parts.Add('-Zip'); $parts.Add((& $q $Zip)); $parts.Add('-TargetRoot'); $parts.Add((& $q $TargetRoot))
        if ($NoBackup) { $parts.Add('-NoBackup') }
        $parts.Add('-Yes')
        return [pscustomobject]@{ Cli = ($parts -join ' '); Hint = '' }
    }
    if ($Profile) {
        $parts.Add('-Profile'); $parts.Add((& $q $Profile))
    } else {
        $norm = @($Items | ForEach-Object { Convert-OcfItem -Item $_ })
        $complex = @($norm | Where-Object { $_.enabled -and ($_.base -or @($_.exclude).Count -gt 0) }).Count -gt 0
        $on = @($norm | Where-Object { $_.enabled -and $_.path })
        if ($complex -or $on.Count -eq 0) {
            return [pscustomobject]@{ Cli = ''; Hint = '這次的範圍有排除樣式或全域項目，先存成設定檔才能在命令列重做' }
        }
        $parts.Add('-Item'); $parts.Add((@($on | ForEach-Object { & $q $_.path }) -join ','))
    }
    $parts.Add('-SourceRoot'); $parts.Add((& $q $SourceRoot))
    if ($Mode -eq 'pack') {
        if ($ZipDir) { $parts.Add('-ZipDir'); $parts.Add((& $q $ZipDir)) }
        if ($NamePattern) { $parts.Add('-NamePattern'); $parts.Add((& $q $NamePattern)) }
        if ($Label -and -not $Profile) { $parts.Add('-Label'); $parts.Add((& $q $Label)) }
        if ($IncludeAuth) { $parts.Add('-IncludeAuth') }
    } else {
        $parts.Add('-TargetRoot'); $parts.Add((& $q $TargetRoot))
        if ($NoBackup) { $parts.Add('-NoBackup') }
    }
    $parts.Add('-Yes')
    [pscustomobject]@{ Cli = ($parts -join ' '); Hint = '' }
}

function Remove-OcfHistory {
    param([Parameter(Mandatory)][string]$Id)
    if (-not (Test-Path -LiteralPath $script:OcfHistoryFile)) { return $false }
    $lines = @(Get-Content -LiteralPath $script:OcfHistoryFile -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
    $keep = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) {
        $keepOn = $true
        try { $o = ConvertFrom-Json $line; if ($o.id -eq $Id) { $keepOn = $false } } catch {}
        if ($keepOn) { $keep.Add($line) }
    }
    if ($keep.Count -eq 0) { Remove-Item -LiteralPath $script:OcfHistoryFile -Force; return $true }
    Write-OcfText -Path $script:OcfHistoryFile -Text (($keep -join "`r`n") + "`r`n")
    $true
}
function Clear-OcfHistory {
    if (Test-Path -LiteralPath $script:OcfHistoryFile) { Remove-Item -LiteralPath $script:OcfHistoryFile -Force }
}
