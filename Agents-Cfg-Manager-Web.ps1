# ============================================================
#  Agents-Cfg-Manager-Web.ps1 - OpenCode 設定檔複製工具（本機 Web 控制台）
#  純 PowerShell HttpListener，僅綁 127.0.0.1
# 用法:
#   .\Agents-Cfg-Manager-Web.ps1 [-Port 8712] [-OpenBrowser] [-ParentPid <pid>] [-DataDir <路徑>] [-HubOrigin <url>]
#   -Port       指定 port；沒指定時從 8712 往上找（最多 +20），都不行就請系統配一個空的 port
#   -HubOrigin  Hub 的實際網址（例如 http://127.0.0.1:8700），允許它嵌入本頁
#   -ParentPid  父行程（例如 Dev-Toolbox Hub）結束時自動關閉
#   -DataDir    覆寫資料夾（預設 %LOCALAPPDATA%\DevToolbox\agents-cfg-manager）
# 啟動成功時 stdout 印出一行：READY http://127.0.0.1:<port>（TOOL-SPEC 第 5 節）
#   Ctrl+C 停止，或呼叫 POST /api/shutdown
# ============================================================
param(
    [int]$Port = 8712,
    [switch]$OpenBrowser,
    [int]$ParentPid = 0,
    [string]$DataDir,
    [string]$HubOrigin
)
$script:PortExplicit = $PSBoundParameters.ContainsKey('Port')

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CfgCore.ps1')
if ($DataDir) { Initialize-OcfData -Override $DataDir | Out-Null }
$script:HubOrigins = @('http://127.0.0.1:8700', 'http://localhost:8700')
if ($HubOrigin -match '^http://(127\.0\.0\.1|localhost):(\d{1,5})$') {
    $script:HubOrigins = @("http://127.0.0.1:$($matches[2])", "http://localhost:$($matches[2])")
}
$script:StartedAt = Get-Date
$script:UiDir = Join-Path $PSScriptRoot 'ui'   # ui-kit.css 複本由 Dev-Toolbox/ui-kit/Sync-UiKit.ps1 同步到 ui\

# ---------- 回應工具 ----------

function Send-OcfBytes {
    param($Ctx, [int]$Code, [byte[]]$Bytes, [string]$ContentType)
    $Ctx.Response.StatusCode = $Code
    $Ctx.Response.ContentType = $ContentType
    # 安全標頭（TOOL-SPEC 第 5 節）：禁止 MIME 猜測、只允許自己與 Hub 嵌入、不送 Referer
    $Ctx.Response.Headers.Add('Cache-Control', 'no-store')
    $Ctx.Response.Headers.Add('X-Content-Type-Options', 'nosniff')
    $Ctx.Response.Headers.Add('Content-Security-Policy', "frame-ancestors 'self' $($script:HubOrigins -join ' ')")
    $Ctx.Response.Headers.Add('Referrer-Policy', 'no-referrer')
    # 請瀏覽器給這個 origin 獨立的執行緒：工具之間、工具和 Hub 不會互相拖慢
    $Ctx.Response.Headers.Add('Origin-Agent-Cluster', '?1')
    $Ctx.Response.ContentLength64 = $Bytes.Length
    $Ctx.Response.OutputStream.Write($Bytes, 0, $Bytes.Length)
    $Ctx.Response.OutputStream.Close()
}
function Send-OcfJson {
    param($Ctx, [int]$Code, $Object)
    $json = ConvertTo-Json -InputObject $Object -Depth 14
    Send-OcfBytes -Ctx $Ctx -Code $Code -Bytes ([System.Text.Encoding]::UTF8.GetBytes($json)) -ContentType 'application/json; charset=utf-8'
}
# 錯誤格式（TOOL-SPEC）：{ ok:false, error:{ code, message, detail } }
function Send-OcfError {
    param($Ctx, [int]$Code, [string]$Message, [string]$ErrCode = 'INTERNAL')
    Send-OcfJson $Ctx $Code ([pscustomobject]@{ ok = $false; error = [pscustomobject]@{ code = $ErrCode; message = $Message; detail = $null } })
}

# 安全檢查（TOOL-SPEC 第 5 節）。回傳 $null 放行，否則已自行回覆。
function Test-OcfRequestAllowed {
    param($Ctx)
    $port = $script:BoundPort
    $hostHdr = ([string]$Ctx.Request.Headers['Host']).ToLowerInvariant()
    if ($hostHdr -notin @("127.0.0.1:$port", "localhost:$port")) {
        Send-OcfError $Ctx 403 "不允許的 Host：$hostHdr" 'FORBIDDEN_HOST'; return $false
    }
    if ($Ctx.Request.HttpMethod -eq 'GET' -or $Ctx.Request.HttpMethod -eq 'HEAD') { return $true }
    if ($Ctx.Request.HttpMethod -ne 'POST') {
        Send-OcfError $Ctx 405 "不支援的方法：$($Ctx.Request.HttpMethod)" 'METHOD_NOT_ALLOWED'; return $false
    }
    if (([string]$Ctx.Request.Headers['X-Toolbox-Request']) -ne '1') {
        Send-OcfError $Ctx 403 '缺少 X-Toolbox-Request 標頭' 'MISSING_TOOLBOX_HEADER'; return $false
    }
    $origin = ([string]$Ctx.Request.Headers['Origin']).ToLowerInvariant()
    if ($origin) {
        $allowed = @("http://127.0.0.1:$port", "http://localhost:$port") + $script:HubOrigins
        if ($origin -notin $allowed) {
            Send-OcfError $Ctx 403 "不允許的來源：$origin" 'FORBIDDEN_ORIGIN'; return $false
        }
    }
    if (-not ([string]$Ctx.Request.ContentType).ToLowerInvariant().StartsWith('application/json')) {
        Send-OcfError $Ctx 415 'Content-Type 必須是 application/json' 'UNSUPPORTED_MEDIA_TYPE'; return $false
    }
    if ($Ctx.Request.ContentLength64 -gt 1MB) {
        Send-OcfError $Ctx 413 '請求內容超過 1 MB' 'PAYLOAD_TOO_LARGE'; return $false
    }
    return $true
}

function Read-OcfBody {
    param($Ctx)
    $sr = New-Object System.IO.StreamReader($Ctx.Request.InputStream, [System.Text.Encoding]::UTF8)
    $text = $sr.ReadToEnd(); $sr.Dispose()
    if (-not $text.Trim()) { return [pscustomobject]@{} }
    try { ConvertFrom-Json $text } catch { Throw-OcfUser '請求內容不是正確的 JSON' 'BAD_JSON' }
}

function Get-OcfUiFile {
    param([string]$Name)
    if ($Name -notmatch '^[\w\.\-]+$') { return $null }
    $p = Join-Path $script:UiDir $Name
    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    $null
}
function Get-OcfMime {
    param([string]$Path)
    switch ([System.IO.Path]::GetExtension($Path).ToLowerInvariant()) {
        '.html' { 'text/html; charset=utf-8' }
        '.js'   { 'application/javascript; charset=utf-8' }
        '.css'  { 'text/css; charset=utf-8' }
        '.json' { 'application/json; charset=utf-8' }
        '.svg'  { 'image/svg+xml' }
        '.png'  { 'image/png' }
        default { 'application/octet-stream' }
    }
}

# ---------- API ----------

# Resolve-OcfItems 的統計物件屬性是大寫開頭，統一轉小寫給前端
# 注意：函式回傳單一元素的陣列會被攤平，呼叫端一律再用 @() 包起來
function ConvertTo-OcfStatsLower {
    param($Stats)
    @(@($Stats) | ForEach-Object {
        [pscustomobject]@{ path=$_.Path; found=$_.Found; count=$_.Count; bytes=$_.Bytes; error=$_.Error; excluded=[int]$_.Excluded }
    })
}
function Get-OcfExcludedSum { param($Stats) [int](@($Stats) | ForEach-Object { [int]$_.Excluded } | Measure-Object -Sum).Sum }
function ConvertTo-OcfSample { param($Files) @(@($Files) | Select-Object -First 300 | ForEach-Object { [pscustomobject]@{ rel=$_.Rel; length=$_.Length } }) }

# 正式執行：例外也寫進紀錄（同名 ZIP 的確認流程除外），再往外丟給錯誤處理
function Invoke-OcfLogged {
    param([string]$Action, [string]$Detail, [string]$Source, [string]$Target, [string]$Profile, $Params, [scriptblock]$Body)
    try { & $Body }
    catch {
        $ex = $_.Exception
        if (-not ($ex.Data -and $ex.Data['ocfCode'] -eq 'ZIP_EXISTS')) {
            Add-OcfHistory -Action $Action -Detail $Detail -Status 'fail' -Source $Source -Target $Target -Profile $Profile -ErrorText (Format-OcfError $_) -Params $Params | Out-Null
        }
        throw
    }
}

# 最近打包且檔案還在的 ZIP（還原頁「最近打包」）
function Get-OcfRecentZips {
    $seen = @{}
    @(Get-OcfHistory -Limit 100 | Where-Object { $_.action -eq 'pack' -and $_.status -ne 'fail' -and $_.target } | ForEach-Object {
        $t = [string]$_.target
        if (-not $seen.ContainsKey($t.ToLowerInvariant()) -and (Test-Path -LiteralPath $t -PathType Leaf)) { $seen[$t.ToLowerInvariant()] = $true; $t }
    } | Select-Object -First 5)
}

# 拖放 ZIP 時瀏覽器只給檔名：到打包資料夾、上次的輸出資料夾和紀錄裡找同名檔
function Find-OcfZipByName {
    param([string]$Name)
    if (-not $Name -or $Name -match '[\\/:*?"<>|]' -or -not $Name.ToLowerInvariant().EndsWith('.zip')) { return $null }
    $dirs = New-Object System.Collections.Generic.List[string]
    $dirs.Add((Get-OcfPacksDir))
    $last = Get-OcfLastProfile
    if ($last -and $last.zipDir) { $dirs.Add([string]$last.zipDir) }
    foreach ($z in @(Get-OcfHistory -Limit 100 | Where-Object { $_.action -eq 'pack' -and $_.target })) { $dirs.Add((Split-Path -Parent ([string]$z.target))) }
    foreach ($d in ($dirs | Select-Object -Unique)) {
        if (-not $d) { continue }
        $c = Join-Path $d $Name
        if (Test-Path -LiteralPath $c -PathType Leaf) { return (Get-Item -LiteralPath $c).FullName }
    }
    $null
}

function Get-OcfBrowse {
    # 統一瀏覽 API（ui-kit tb-dirpicker 契約，與 Git Ref Manager /api/browse 同格式）：
    #   { current, parent, items:[{name,path,hasGit,isFile?}], truncated } / 掃描回 { repos }
    param([string]$Path, [switch]$Scan, [int]$Depth = 2, [int]$Limit = 50,
          [switch]$Files, [string[]]$Extensions)
    $skipped = @('$RECYCLE.BIN','System Volume Information','Windows','Program Files','Program Files (x86)','ProgramData','node_modules','.git','Build','Conf','AppData')
    if ($Scan) {
        $found = New-Object 'System.Collections.Generic.List[object]'
        $stack = New-Object 'System.Collections.Generic.Stack[tuple[string,int]]'
        $rootP = try { (Get-Item -LiteralPath $Path).FullName } catch { Throw-OcfUser "路徑不存在：$Path" 'PATH_NOT_FOUND' 404 }
        $stack.Push([tuple[string,int]]::new($rootP, 0))
        while ($stack.Count -gt 0 -and $found.Count -lt $Limit) {
            $cur = $stack.Pop()
            foreach ($d in @(Get-ChildItem -LiteralPath $cur.Item1 -Directory -Force -ErrorAction SilentlyContinue)) {
                if ($found.Count -ge $Limit) { break }
                if ($skipped -contains $d.Name) { continue }
                if (Test-Path -LiteralPath (Join-Path $d.FullName '.git')) {
                    $found.Add([pscustomobject]@{ path = $d.FullName; name = $d.Name }) | Out-Null
                }
                if ($cur.Item2 -lt $Depth) { $stack.Push([tuple[string,int]]::new($d.FullName, $cur.Item2 + 1)) }
            }
        }
        return [pscustomobject]@{ repos = @($found.ToArray()) }
    }
    if ([string]::IsNullOrWhiteSpace($Path)) {
        $drives = @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{ name = $_.Root; path = $_.Root; hasGit = $false }
        })
        return [pscustomobject]@{ current = ''; parent = $null; items = $drives; truncated = $false }
    }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { Throw-OcfUser "路徑不存在：$Path" 'PATH_NOT_FOUND' 404 }
    $dir = if ($item.PSIsContainer) { $item } else { $item.Parent }
    if (-not $dir) { Throw-OcfUser "已經在最上層：$Path" 'AT_ROOT' }
    $items = @()
    $trunc = $false
    $kids = @(Get-ChildItem -LiteralPath $dir.FullName -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notin $skipped } | Sort-Object Name)
    foreach ($d in @($kids | Select-Object -First 500)) {
        $items += [pscustomobject]@{
            name   = $d.Name
            path   = $d.FullName
            hasGit = (Test-Path -LiteralPath (Join-Path $d.FullName '.git'))
        }
    }
    if (@($kids).Count -gt 500) { $trunc = $true }
    if ($Files) {
        $fileQ = @(Get-ChildItem -LiteralPath $dir.FullName -File -Force -ErrorAction SilentlyContinue)
        if ($Extensions -and @($Extensions).Count) {
            $fileQ = @($fileQ | Where-Object { $Extensions -contains $_.Extension.ToLower() })
        }
        foreach ($fl in @($fileQ | Sort-Object Name | Select-Object -First 300)) {
            $items += [pscustomobject]@{ name = $fl.Name; path = $fl.FullName; hasGit = $false; isFile = $true }
        }
    }
    $parent = $null
    if ($dir.Parent -and $dir.Parent.FullName -ne $dir.FullName) { $parent = $dir.Parent.FullName }
    [pscustomobject]@{ current = $dir.FullName; parent = $parent; items = @($items); truncated = $trunc }
}

function Invoke-OcfRoute {
    param($Ctx)
    if (-not (Test-OcfRequestAllowed $Ctx)) { return }
    $path = $Ctx.Request.Url.AbsolutePath
    $method = $Ctx.Request.HttpMethod

    # ---- 靜態 ----
    if ($method -eq 'GET') {
        if ($path -in @('/','/index.html')) {
            $f = Get-OcfUiFile 'index.html'
            if ($f) { Send-OcfBytes $Ctx 200 ([System.IO.File]::ReadAllBytes($f)) (Get-OcfMime $f); return }
            Send-OcfError $Ctx 500 'ui\index.html 不存在'; return
        }
        $f = Get-OcfUiFile $path.TrimStart('/')
        if ($f) { Send-OcfBytes $Ctx 200 ([System.IO.File]::ReadAllBytes($f)) (Get-OcfMime $f); return }
        if ($path -eq '/favicon.ico') { Send-OcfBytes $Ctx 204 ([byte[]]@()) 'image/x-icon'; return }
    }

    if (-not $path.StartsWith('/api/')) { Send-OcfError $Ctx 404 "未知路徑: $path" 'NOT_FOUND'; return }

    # ---- API ----
    switch ("$method $path") {
        'POST /api/standalone-update' {
            $body = Read-OcfBody $Ctx
            if ($ParentPid -gt 0) {
                # 由 Hub 啟動：檢查時回報「由 Hub 管理、沒有獨立更新」，不回 403 以免瀏覽器記錄錯誤；開啟更新仍拒絕
                if ($body.action -eq 'check') { Send-OcfJson $Ctx 200 @{ ok = $true; update = $null; managed = $true }; return }
                Send-OcfError $Ctx 403 '請從 Hub 更新工具。' 'MANAGED_BY_HUB'; return
            }
            $updater = Join-Path $PSScriptRoot 'Standalone-Update.ps1'
            if ($body.action -eq 'check') {
                $result = & $updater -Action Check | ConvertFrom-Json
                Send-OcfJson $Ctx 200 $result
                return
            }
            if ($body.action -ne 'open' -or [string]$body.version -notmatch '^[0-9]+\.[0-9]+\.[0-9]+$') {
                Send-OcfError $Ctx 400 '更新請求格式不正確。' 'BAD_ARGS'
                return
            }
            & $updater -Action Open -Version $body.version
            Send-OcfJson $Ctx 200 @{ ok = $true }
            return
        }
        'GET /api/health' {
            Send-OcfJson $Ctx 200 ([ordered]@{
                ok = $true; id = 'agents-cfg-manager'; version = $script:OcfToolVersion
                pid = $PID; port = $script:BoundPort; uptimeSec = [int]((Get-Date) - $script:StartedAt).TotalSeconds
            })
            return
        }
        'GET /api/info' {
            Send-OcfJson $Ctx 200 ([ordered]@{
                ok = $true
                tool = [ordered]@{
                    id = 'agents-cfg-manager'; name = 'Agents Cfg Manager'
                    version = $script:OcfToolVersion; description = 'AI agent 設定檔打包／部署工具'
                }
                dataDir = $script:OcfDataDir
            })
            return
        }
        'GET /api/state' {
            $last = Get-OcfLastProfile
            Send-OcfJson $Ctx 200 ([ordered]@{
                ok = $true
                port = $script:BoundPort
                time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
                defaults = [ordered]@{
                    configRoot       = (Get-OcfGlobalConfigRoot)
                    shareRoot        = (Get-OcfShareRoot)
                    suggestedSource  = (Get-OcfSuggestedSourceRoot)
                    zipDir           = (Get-OcfPacksDir)
                    namePattern      = 'agents-cfg_<ts>_<label>.zip'
                }
                last = $last
                profileNames = @(Get-OcfProfiles | ForEach-Object { $_.Name })
                recentZips = @(Get-OcfRecentZips)
            })
            return
        }
        'GET /api/defaults/items' {
            Send-OcfJson $Ctx 200 ([pscustomobject]@{
                project = @(Get-OcfDefaultItems)
                global  = @(Get-OcfGlobalItems)
                all     = @(Get-OcfAllItems)
            })
            return
        }
        'GET /api/browse' {
            $q = [string]$Ctx.Request.QueryString['path']
            Send-OcfJson $Ctx 200 (Get-OcfBrowse -Path $q)
            return
        }
        'POST /api/browse' {
            $b = Read-OcfBody $Ctx
            $r = if ($b.scan) {
                # 缺欄位補預設：[int]$null 會轉 0，掃描會回空清單
                $dep = if ($b.depth) { [int]$b.depth } else { 2 }
                $lim = if ($b.limit) { [int]$b.limit } else { 50 }
                Get-OcfBrowse -Path ([string]$b.path) -Scan -Depth $dep -Limit $lim
            } else {
                $ext = @($b.extensions | ForEach-Object { [string]$_ })
                Get-OcfBrowse -Path ([string]$b.path) -Files:([bool]$b.files) -Extensions $ext
            }
            Send-OcfJson $Ctx 200 $r
            return
        }
        'GET /api/profiles' {
            Send-OcfJson $Ctx 200 ([pscustomobject]@{
                profiles = @(Get-OcfProfiles | ForEach-Object { [pscustomobject]@{ name=$_.Name; updated=$_.Updated; data=$_.Data; broken=$_.Broken } })
            })
            return
        }
        'GET /api/history' {
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ entries = @(Get-OcfHistory -Limit 100) })
            return
        }
        'GET /api/zip' {
            $zp = [string]$Ctx.Request.QueryString['path']
            $info = Read-OcfZip -Zip $zp
            $srcRoot = if ($info.Manifest) { [string]$info.Manifest.sourceRoot } else { '' }
            Send-OcfJson $Ctx 200 ([ordered]@{
                zip=(Get-Item -LiteralPath $zp).FullName; manifest=$info.Manifest; isOcf=[bool]$info.Manifest; count=$info.Count; bytes=$info.Bytes
                sourceRoot=$srcRoot; sourceExists=([bool]$srcRoot -and (Test-Path -LiteralPath $srcRoot -PathType Container))
                files=@($info.Files | Select-Object -First 300 | ForEach-Object { [pscustomobject]@{ rel=$_.Rel; length=$_.Length } })
                truncated=($info.Count -gt 300)
            })
            return
        }
        'POST /api/items/scan' {
            $b = Read-OcfBody $Ctx
            $r = Resolve-OcfItems -SourceRoot ([string]$b.sourceRoot) -Items @($b.items)
            Send-OcfJson $Ctx 200 ([ordered]@{
                items = @(ConvertTo-OcfStatsLower $r.Items)
                count = $r.Count
                bytes = $r.TotalBytes
                excluded = (Get-OcfExcludedSum $r.Items)
                sample = @(ConvertTo-OcfSample $r.Files)
                truncated = ($r.Count -gt 300)
            })
            return
        }
        'POST /api/pack' {
            $b = Read-OcfBody $Ctx
            $label = if ($b.label) { [string]$b.label } else { 'project' }
            $zipPath = Get-OcfComposeZipPath -ZipDir ([string]$b.zipDir) -NamePattern ([string]$b.namePattern) -Label $label -OutZip ([string]$b.zipOut)
            if ($b.dryRun) {
                $pv = Pack-Ocf -SourceRoot ([string]$b.sourceRoot) -OutZip $zipPath -Items @($b.items) -Label $label -IncludeAuth:([bool]$b.includeAuth) -DryRun
                Send-OcfJson $Ctx 200 ([ordered]@{
                    dryRun=$true; zipOut=$pv.ZipOut; zipExists=$pv.ZipExists; authMissing=$pv.AuthMissing
                    items=@(ConvertTo-OcfStatsLower $pv.Items); count=$pv.Count; bytes=$pv.TotalBytes
                    excluded=(Get-OcfExcludedSum $pv.Items); sample=@(ConvertTo-OcfSample $pv.Files); truncated=($pv.Count -gt 300)
                })
                return
            }
            $profile = [string]$b.profile
            $params = [ordered]@{ sourceRoot=[string]$b.sourceRoot; items=@($b.items); includeAuth=[bool]$b.includeAuth; zipDir=[string]$b.zipDir; namePattern=[string]$b.namePattern; label=$label }
            Invoke-OcfLogged -Action 'pack' -Detail $label -Source ([string]$b.sourceRoot) -Target $zipPath -Profile $profile -Params $params -Body {
                $res = Pack-Ocf -SourceRoot ([string]$b.sourceRoot) -OutZip $zipPath -Items @($b.items) -Label $label -IncludeAuth:([bool]$b.includeAuth) -Overwrite:([bool]$b.overwrite)
                $cli = Get-OcfCliCommand -Mode pack -Profile $profile -SourceRoot ([string]$b.sourceRoot) -ZipDir (Split-Path -Parent $res.Zip) -NamePattern ([string]$b.namePattern) -Label $label -Items @($b.items) -IncludeAuth:([bool]$b.includeAuth)
                $status = Get-OcfResultStatus -Written $res.Count -Failures $res.Failures
                $h = Add-OcfHistory -Action 'pack' -Detail $label -Status $status -Profile $profile -Count $res.Count -Bytes $res.ZipBytes -Source ([string]$b.sourceRoot) -Target $res.Zip -Cli $cli.Cli -CliHint $cli.Hint -Failures @($res.Failures) -Params $params
                Send-OcfJson $Ctx 200 ([ordered]@{ dryRun=$false; status=$status; zip=$res.Zip; count=$res.Count; zipBytes=$res.ZipBytes; sourceBytes=$res.SourceBytes; skipped=$res.Skipped; failures=@($res.Failures); authMissing=$res.AuthMissing; historyId=$h.id })
            }
            return
        }
        'POST /api/unpack' {
            $b = Read-OcfBody $Ctx
            if ($b.dryRun) {
                $pv = Expand-Ocf -Zip ([string]$b.zip) -TargetRoot ([string]$b.targetRoot) -DryRun
                Send-OcfJson $Ctx 200 ([ordered]@{ dryRun=$true; targetRoot=$pv.TargetRoot; willCreate=$pv.WillCreate; count=$pv.Count; new=$pv.New; overwrite=$pv.Overwrite; bytes=$pv.Bytes; unsafeSkipped=$pv.UnsafeSkipped; overwriteList=@($pv.OverwriteList) })
                return
            }
            $zipLeaf = Split-Path -Leaf ([string]$b.zip)
            $params = [ordered]@{ zip=[string]$b.zip; targetRoot=[string]$b.targetRoot; noBackup=[bool]$b.noBackup }
            Invoke-OcfLogged -Action 'unpack' -Detail $zipLeaf -Source ([string]$b.zip) -Target ([string]$b.targetRoot) -Params $params -Body {
                $res = Expand-Ocf -Zip ([string]$b.zip) -TargetRoot ([string]$b.targetRoot) -NoBackup:([bool]$b.noBackup)
                $cli = Get-OcfCliCommand -Mode unpack -Zip ([string]$b.zip) -TargetRoot $res.TargetRoot -NoBackup:([bool]$b.noBackup)
                $status = Get-OcfResultStatus -Written $res.Count -Failures $res.Failures
                $h = Add-OcfHistory -Action 'unpack' -Detail $zipLeaf -Status $status -Count $res.Count -Bytes $res.Bytes -Source ([string]$b.zip) -Target $res.TargetRoot -Cli $cli.Cli -Failures @($res.Failures) -Params $params
                Send-OcfJson $Ctx 200 ([ordered]@{ dryRun=$false; status=$status; targetRoot=$res.TargetRoot; count=$res.Count; bytes=$res.Bytes; new=$res.New; overwrite=$res.Overwrite; backedUp=$res.BackedUp; backupRoot=$res.BackupRoot; failures=@($res.Failures); historyId=$h.id })
            }
            return
        }
        'POST /api/copy' {
            $b = Read-OcfBody $Ctx
            if ($b.dryRun) {
                $pv = Copy-Ocf -SourceRoot ([string]$b.sourceRoot) -TargetRoot ([string]$b.targetRoot) -Items @($b.items) -DryRun
                Send-OcfJson $Ctx 200 ([ordered]@{ dryRun=$true; targetRoot=$pv.TargetRoot; willCreate=$pv.WillCreate; items=@(ConvertTo-OcfStatsLower $pv.Items); count=$pv.Count; new=$pv.New; overwrite=$pv.Overwrite; bytes=$pv.Bytes; overwriteList=@($pv.OverwriteList) })
                return
            }
            $profile = [string]$b.profile
            $params = [ordered]@{ sourceRoot=[string]$b.sourceRoot; targetRoot=[string]$b.targetRoot; items=@($b.items); noBackup=[bool]$b.noBackup }
            Invoke-OcfLogged -Action 'copy' -Detail '' -Source ([string]$b.sourceRoot) -Target ([string]$b.targetRoot) -Profile $profile -Params $params -Body {
                $res = Copy-Ocf -SourceRoot ([string]$b.sourceRoot) -TargetRoot ([string]$b.targetRoot) -Items @($b.items) -NoBackup:([bool]$b.noBackup)
                $cli = Get-OcfCliCommand -Mode copy -Profile $profile -SourceRoot $res.SourceRoot -TargetRoot $res.TargetRoot -Items @($b.items) -NoBackup:([bool]$b.noBackup)
                $status = Get-OcfResultStatus -Written $res.Count -Failures $res.Failures
                $h = Add-OcfHistory -Action 'copy' -Status $status -Profile $profile -Count $res.Count -Bytes $res.Bytes -Source $res.SourceRoot -Target $res.TargetRoot -Cli $cli.Cli -CliHint $cli.Hint -Failures @($res.Failures) -Params $params
                Send-OcfJson $Ctx 200 ([ordered]@{ dryRun=$false; status=$status; targetRoot=$res.TargetRoot; count=$res.Count; bytes=$res.Bytes; new=$res.New; overwrite=$res.Overwrite; backedUp=$res.BackedUp; backupRoot=$res.BackupRoot; failures=@($res.Failures); historyId=$h.id })
            }
            return
        }
        'POST /api/zip/find' {
            $b = Read-OcfBody $Ctx
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true; path=(Find-OcfZipByName ([string]$b.name)) })
            return
        }
        'POST /api/profiles/save' {
            $b = Read-OcfBody $Ctx
            $r = Save-OcfProfile -Name ([string]$b.name) -Data $b.data -NoOverwrite:(-not [bool]$b.overwrite)
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true; name=$r.Name; path=$r.Path })
            return
        }
        'POST /api/profiles/load' {
            $b = Read-OcfBody $Ctx
            $d = Get-OcfProfile -Name ([string]$b.name)
            if (-not $d) { Send-OcfError $Ctx 404 "找不到設定檔「$($b.name)」" 'PROFILE_NOT_FOUND'; return }
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true; data=$d })
            return
        }
        'POST /api/profiles/rename' {
            $b = Read-OcfBody $Ctx
            $r = Rename-OcfProfile -Name ([string]$b.name) -NewName ([string]$b.newName)
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true; name=$r.Name })
            return
        }
        'POST /api/profiles/delete' {
            $b = Read-OcfBody $Ctx
            Remove-OcfProfile -Name ([string]$b.name)
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true })
            return
        }
        'POST /api/profiles/last' {
            $b = Read-OcfBody $Ctx
            if ($null -eq $b.data) { Throw-OcfUser '缺少 data' 'BAD_ARGS' }
            Save-OcfLastProfile -Data $b.data
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true })
            return
        }
        'POST /api/history/delete' {
            $b = Read-OcfBody $Ctx
            [void](Remove-OcfHistory -Id $b.id)
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true })
            return
        }
        'POST /api/history/clear' {
            Clear-OcfHistory
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true })
            return
        }
        'POST /api/shutdown' {
            Send-OcfJson $Ctx 200 ([pscustomobject]@{ ok=$true })
            $script:Shutdown = $true
            return
        }
    }
    Send-OcfError $Ctx 404 "未知 API: $method $path" 'NOT_FOUND'
}

# ---------- 啟動 ----------

$script:Shutdown = $false
$script:BoundPort = 0
$listener = $null
# 明確指定 -Port 時只試那一個；否則從預設 port 往上找（最多 +20），
# 都不行就請系統配一個空的 port（0 代表「向系統要一個」；HttpListener 不能直接綁 0，先用 TcpListener 問）
$tryPorts = if ($script:PortExplicit) { @($Port) } else { @($Port..($Port + 20)) + @(0, 0, 0) }
$portDenied = 0; $portInUse = 0; $lastErr = $null
foreach ($tryPort in $tryPorts) {
    if ($tryPort -eq 0) {
        try {
            $probe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
            $probe.Start(); $tryPort = ([System.Net.IPEndPoint]$probe.LocalEndpoint).Port; $probe.Stop()
        } catch { $lastErr = $_.Exception.Message; continue }
    }
    $try = New-Object System.Net.HttpListener
    $try.Prefixes.Add("http://127.0.0.1:$tryPort/")
    $try.Prefixes.Add("http://localhost:$tryPort/")
    try {
        $try.Start()
        $listener = $try; $script:BoundPort = $tryPort
        break
    } catch {
        $ex = $_.Exception
        while ($ex -and -not ($ex -is [System.Net.HttpListenerException])) { $ex = $ex.InnerException }
        if ($ex) { switch ([int]$ex.ErrorCode) { 5 { $portDenied++ } 32 { $portInUse++ } 183 { $portInUse++ } } }
        $lastErr = $_.Exception.Message
        $try.Close()
    }
}
if (-not $listener) {
    $why = if ($portDenied -gt 0 -and $portInUse -eq 0) { '存取被拒（port 被 Windows 保留，或缺少 loopback 權限）。可用 netsh interface ipv4 show excludedportrange protocol=tcp 查看' } elseif ($portInUse -gt 0 -and $portDenied -eq 0) { 'port 已被其他程式佔用' } else { $lastErr }
    Write-Host "無法在 127.0.0.1:$($tryPorts[0]) 啟動 HTTP 監聽：$why" -ForegroundColor Red
    if ($script:PortExplicit) { Write-Host '不指定 -Port 時會自動找可用的 port。' -ForegroundColor Gray }
    exit 5
}
# Hub 讀到以 READY 開頭的這一行才算啟動成功（TOOL-SPEC 第 5 節）
[Console]::Out.WriteLine("READY http://127.0.0.1:$script:BoundPort")
[Console]::Out.Flush()

# 父行程監看：-ParentPid 指定的行程結束時自動關閉
$script:ParentProc = $null
if ($ParentPid -gt 0) {
    try { $script:ParentProc = Get-Process -Id $ParentPid -ErrorAction Stop }
    catch { Write-Host "父行程 $ParentPid 不存在，結束。" -ForegroundColor Red; $listener.Close(); exit 1 }
}

$url = "http://127.0.0.1:$script:BoundPort/"
Write-Host '===============================================' -ForegroundColor Cyan
Write-Host " OpenCode 設定檔複製工具 Web 控制台: $url" -ForegroundColor Green
Write-Host ' 只綁定本機 127.0.0.1；停止請按 Ctrl+C 或關閉此視窗' -ForegroundColor DarkGray
Write-Host '===============================================' -ForegroundColor Cyan
if ($OpenBrowser) { Start-Process $url }

try {
    # BeginGetContext + 1 秒輪詢：期間檢查父行程與 Ctrl+C，才能非阻塞收工
    while ($listener.IsListening -and -not $script:Shutdown) {
        $ar = $listener.BeginGetContext($null, $null)
        while (-not $ar.AsyncWaitHandle.WaitOne(1000)) {
            if ($script:ParentProc) {
                $gone = $true
                try { $script:ParentProc.Refresh(); $gone = $script:ParentProc.HasExited } catch { $gone = $true }
                if ($gone) { Write-Host '父行程已結束，自動關閉。' -ForegroundColor Gray; $script:Shutdown = $true; break }
            }
        }
        if ($script:Shutdown) { $ar.AsyncWaitHandle.Close(); break }
        try { $ctx = $listener.EndGetContext($ar) } catch { continue }
        try {
            Invoke-OcfRoute -Ctx $ctx
        } catch {
            # 使用者造成的錯誤（Throw-OcfUser）回 4xx＋中文訊息；其他是程式問題，回 500
            $ex = $_.Exception
            while ($ex -is [System.Management.Automation.MethodInvocationException] -and $ex.InnerException) { $ex = $ex.InnerException }
            try {
                if ($ex.Data -and $ex.Data['ocfStatus']) { Send-OcfError $ctx ([int]$ex.Data['ocfStatus']) $ex.Message ([string]$ex.Data['ocfCode']) }
                else { Send-OcfError $ctx 500 ('處理時發生錯誤：' + (Format-OcfError $_)) 'INTERNAL' }
            } catch {}
        }
    }
} finally {
    $listener.Close()
    Write-Host '已停止。' -ForegroundColor DarkGray
}
