# Agents Cfg Manager 自動測試（Pester 5）
#   Invoke-Pester .\tests
# 全部用暫存資料夾的假資料，不會碰到真正的 opencode 設定。
# 「Web API」那組會在背景開一個本機服務（隨機 port），測完就關掉。

BeforeAll {
    $script:Root = Split-Path -Parent $PSScriptRoot
    $script:Tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('acm-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $script:Tmp | Out-Null
    $script:OldEnv = @{ USERPROFILE = $env:USERPROFILE; DEVTOOLBOX_DATA = $env:DEVTOOLBOX_DATA }
    $env:USERPROFILE = Join-Path $script:Tmp 'home'
    $env:DEVTOOLBOX_DATA = Join-Path $script:Tmp 'la'
    New-Item -ItemType Directory -Path (Join-Path $env:USERPROFILE '.local\share\opencode') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $env:USERPROFILE '.local\share\opencode\auth.json') -Value '{"secret":1}'
    . (Join-Path $script:Root 'CfgCore.ps1')
    Initialize-OcfData -Override (Join-Path $script:Tmp 'data') | Out-Null

    function New-Src([string]$Name) {
        $d = Join-Path $script:Tmp $Name
        New-Item -ItemType Directory -Path (Join-Path $d 'Ai-Data\kb') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d 'AGENTS.md') -Value '# rules'
        Set-Content -LiteralPath (Join-Path $d 'opencode.json') -Value '{}'
        Set-Content -LiteralPath (Join-Path $d 'Ai-Data\kb\a.md') -Value 'a'
        Set-Content -LiteralPath (Join-Path $d 'Ai-Data\run.log') -Value 'log'
        $d
    }
    function Item([string]$Path, [string[]]$Exclude = @()) { [pscustomobject]@{ path = $Path; enabled = $true; exclude = $Exclude } }
}

AfterAll {
    $env:USERPROFILE = $script:OldEnv.USERPROFILE
    $env:DEVTOOLBOX_DATA = $script:OldEnv.DEVTOOLBOX_DATA
    Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Describe '項目路徑（第 2 項）' {
    It '拒絕 ..、絕對路徑和 \ 開頭' {
        Test-OcfItemPath '..\x' | Should -BeFalse
        Test-OcfItemPath 'a\..\..\x' | Should -BeFalse
        Test-OcfItemPath 'C:\x' | Should -BeFalse
        Test-OcfItemPath '\x' | Should -BeFalse
        Test-OcfItemPath 'Ai-Data\kb\*.md' | Should -BeTrue
        Test-OcfItemPath '.opencode' | Should -BeTrue
    }
    It '用 .. 不會把來源外面的 auth.json 收進來' {
        $src = New-Src 'p2'
        $r = Resolve-OcfItems -SourceRoot $src -Items @(Item '..\home\.local\share\opencode')
        $r.Count | Should -Be 0
        $r.Items[0].Error | Should -Match '不合法'
    }
    It '排除樣式會算進 Excluded' {
        $src = New-Src 'p2b'
        $r = Resolve-OcfItems -SourceRoot $src -Items @(Item 'Ai-Data' @('*.log'))
        $r.Count | Should -Be 1
        $r.Items[0].Excluded | Should -Be 1
    }
}

Describe '設定檔名稱（第 3、12 項）' {
    It '刪除、載入時也檢查名稱，不能跳出資料夾' {
        $victim = Join-Path $script:Tmp 'victim.json'
        Set-Content -LiteralPath $victim -Value '{}'
        { Remove-OcfProfile -Name '..\..\victim' } | Should -Throw
        { Get-OcfProfile -Name '../victim' } | Should -Throw
        Test-Path -LiteralPath $victim | Should -BeTrue
    }
    It '另存時同名會擋下，覆寫要明講' {
        Save-OcfProfile -Name 'daily' -Data @{ sourceRoot = 'a' } | Out-Null
        { Save-OcfProfile -Name 'daily' -Data @{ sourceRoot = 'b' } -NoOverwrite } | Should -Throw '*已經有*'
        Save-OcfProfile -Name 'daily' -Data @{ sourceRoot = 'b' } | Out-Null
        (Get-OcfProfile -Name 'daily').sourceRoot | Should -Be 'b'
    }
    It '可以只改大小寫' {
        Save-OcfProfile -Name 'case' -Data @{ x = 1 } | Out-Null
        Rename-OcfProfile -Name 'case' -NewName 'Case' | Out-Null
        @(Get-OcfProfiles | Where-Object Name -ceq 'Case').Count | Should -Be 1
    }
}

Describe '試跑不建資料夾（第 4 項）' {
    It '複製試跑：目標不存在只回報 WillCreate' {
        $src = New-Src 'p4'
        $tgt = Join-Path $script:Tmp 'p4-target'
        $pv = Copy-Ocf -SourceRoot $src -TargetRoot $tgt -Items @(Item 'AGENTS.md') -DryRun
        $pv.WillCreate | Should -BeTrue
        $pv.New | Should -Be 1
        Test-Path -LiteralPath $tgt | Should -BeFalse
    }
    It '複製：來源不存在就報錯，不會建一個空的來源' {
        $src = Join-Path $script:Tmp 'p4-nosrc'
        { Copy-Ocf -SourceRoot $src -TargetRoot (Join-Path $script:Tmp 'p4-t2') -Items @() -DryRun } | Should -Throw '*來源資料夾不存在*'
        Test-Path -LiteralPath $src | Should -BeFalse
    }
    It '還原試跑：目標不存在不建立' {
        $src = New-Src 'p4z'
        $zip = Join-Path $script:Tmp 'p4.zip'
        Pack-Ocf -SourceRoot $src -OutZip $zip -Items @(Item 'AGENTS.md') | Out-Null
        $tgt = Join-Path $script:Tmp 'p4-restore'
        $pv = Expand-Ocf -Zip $zip -TargetRoot $tgt -DryRun
        $pv.WillCreate | Should -BeTrue
        Test-Path -LiteralPath $tgt | Should -BeFalse
    }
}

Describe '覆蓋與失敗（第 5、6、11 項）' {
    It '同名 ZIP 不會被默默蓋掉' {
        $src = New-Src 'p11'
        $zip = Join-Path $script:Tmp 'p11.zip'
        Pack-Ocf -SourceRoot $src -OutZip $zip -Items @(Item 'AGENTS.md') | Out-Null
        { Pack-Ocf -SourceRoot $src -OutZip $zip -Items @(Item 'AGENTS.md') } | Should -Throw '*同名*'
        (Pack-Ocf -SourceRoot $src -OutZip $zip -Items @(Item 'AGENTS.md') -Overwrite).Count | Should -Be 1
    }
    It '寫不進去時原檔還在，狀態是部分失敗' {
        $src = New-Src 'p5'
        $tgt = Join-Path $script:Tmp 'p5-target'
        New-Item -ItemType Directory -Path $tgt | Out-Null
        Set-Content -LiteralPath (Join-Path $tgt 'opencode.json') -Value 'OLD'
        # 目標的 AGENTS.md 是資料夾：這一檔一定失敗
        New-Item -ItemType Directory -Path (Join-Path $tgt 'AGENTS.md') | Out-Null
        $res = Copy-Ocf -SourceRoot $src -TargetRoot $tgt -Items @((Item 'AGENTS.md'), (Item 'opencode.json'))
        $res.Count | Should -Be 1
        @($res.Failures).Count | Should -Be 1
        Get-OcfResultStatus -Written $res.Count -Failures $res.Failures | Should -Be 'partial'
        Test-Path -LiteralPath (Join-Path $tgt 'AGENTS.md') -PathType Container | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $tgt 'opencode.json') -Raw).Trim() | Should -Be '{}'
        @(Get-ChildItem -LiteralPath $tgt -Recurse -Force -Filter '*.acm-tmp').Count | Should -Be 0
    }
    It '有備份時舊檔留在 _backup，大小有記' {
        $src = New-Src 'p5b'
        $tgt = Join-Path $script:Tmp 'p5b-target'
        New-Item -ItemType Directory -Path $tgt | Out-Null
        Set-Content -LiteralPath (Join-Path $tgt 'AGENTS.md') -Value 'OLD'
        $res = Copy-Ocf -SourceRoot $src -TargetRoot $tgt -Items @(Item 'AGENTS.md')
        $res.BackedUp | Should -Be 1
        $res.Bytes | Should -BeGreaterThan 0
        (Get-Content -LiteralPath (Join-Path $res.BackupRoot 'AGENTS.md') -Raw).Trim() | Should -Be 'OLD'
    }
}

Describe 'ZIP 檔名與內容路徑' {
    It '標籤或檔名樣式不能帶路徑或特殊字元：<Label> / <Pattern>' -TestCases @(
        @{ Label = '..\..\x'; Pattern = '' }
        @{ Label = 'a/b'; Pattern = '' }
        @{ Label = 'a:b'; Pattern = '' }
        @{ Label = "a`tb"; Pattern = '' }
        @{ Label = 'ok'; Pattern = '..\<label>.zip' }
        @{ Label = 'ok'; Pattern = 'C:\x\<label>.zip' }
        @{ Label = 'ok'; Pattern = 'a.zip:<label>' }
        @{ Label = 'ok'; Pattern = '<label>?.zip' }
        @{ Label = 'ok'; Pattern = '<date>.zip' }
        @{ Label = 'ok'; Pattern = 'NUL.zip' }
        @{ Label = 'ok'; Pattern = 'a.zip.' }
    ) {
        param($Label, $Pattern)
        { Get-OcfComposeZipPath -ZipDir $script:Tmp -NamePattern $Pattern -Label $Label } | Should -Throw '*檔名*'
    }
    It '一般的標籤和樣式照舊，指定完整輸出路徑也照舊' {
        Get-OcfComposeZipPath -ZipDir $script:Tmp -NamePattern 'cfg_<label>.zip' -Label '專案+全域 1.0' | Should -Be (Join-Path $script:Tmp 'cfg_專案+全域 1.0.zip')
        Split-Path -Leaf (Get-OcfComposeZipPath -ZipDir $script:Tmp) | Should -Match '^agents-cfg_\d{8}-\d{6}_project\.zip$'
        Get-OcfComposeZipPath -OutZip (Join-Path $script:Tmp 'sub\x.zip') -Label 'a/b' | Should -Be (Join-Path $script:Tmp 'sub\x.zip')
    }
    It '還原時略過不安全的路徑，並列在失敗清單' {
        $zip = Join-Path $script:Tmp 'evil.zip'
        $z = [System.IO.Compression.ZipFile]::Open($zip, [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($n in @('manifest.json') + @('good.md', '.opencode/a b.md', 'a.txt:x', 'sub/b.txt::$DATA', '../up.md', 'c/.. /up2.md', 'NUL', 'sub/aux.txt', 'q?.md', 'dot./x.md' | ForEach-Object { $script:OcfPrefix + $_ })) {
                $s = $z.CreateEntry($n).Open(); $b = [System.Text.Encoding]::UTF8.GetBytes('{}'); $s.Write($b, 0, $b.Length); $s.Dispose()
            }
        } finally { $z.Dispose() }
        $tgt = Join-Path $script:Tmp 'evil-target'
        $pv = Expand-Ocf -Zip $zip -TargetRoot $tgt -DryRun
        $pv.Count | Should -Be 2
        $pv.UnsafeSkipped | Should -Be 8
        $res = Expand-Ocf -Zip $zip -TargetRoot $tgt
        $res.Count | Should -Be 2
        @($res.Failures).Count | Should -Be 8
        @($res.Failures | Where-Object { $_ -match '不安全' }).Count | Should -Be 8
        (@(Get-ChildItem -LiteralPath $tgt -Recurse -File -Force | ForEach-Object Name) | Sort-Object) -join '|' | Should -Be 'a b.md|good.md'
    }
}

Describe '命令列指令（第 7 項）' {
    It '有設定檔就用 -Profile，單引號會跳脫' {
        $c = Get-OcfCliCommand -Mode pack -Profile "it's" -SourceRoot "C:\a'b" -ZipDir 'D:\z'
        $c.Cli | Should -Match "-Profile 'it''s'"
        $c.Cli | Should -Match "-SourceRoot 'C:\\a''b'"
    }
    It '沒有設定檔、範圍有排除樣式時不給指令，給提示' {
        $c = Get-OcfCliCommand -Mode copy -SourceRoot 'a' -TargetRoot 'b' -Items @(Item 'Ai-Data' @('*.log'))
        $c.Cli | Should -BeNullOrEmpty
        $c.Hint | Should -Match '設定檔'
    }
    It '範圍單純時帶 -Item' {
        $c = Get-OcfCliCommand -Mode copy -SourceRoot 'a' -TargetRoot 'b' -Items @((Item 'AGENTS.md'), (Item 'skills')) -NoBackup
        $c.Cli | Should -Match "-Item 'AGENTS.md','skills'"
        $c.Cli | Should -Match '-NoBackup'
    }
}

Describe 'Web API' {
    BeforeAll {
        $probe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        $probe.Start(); $script:Port = ([System.Net.IPEndPoint]$probe.LocalEndpoint).Port; $probe.Stop()
        $exe = (Get-Process -Id $PID).Path
        $script:Out = Join-Path $script:Tmp 'web.out'
        $sp = @{ FilePath = $exe; PassThru = $true; RedirectStandardOutput = $script:Out; ArgumentList = @(
            '-NoProfile', '-File', (Join-Path $script:Root 'Agents-Cfg-Manager-Web.ps1'), '-Port', $script:Port, '-DataDir', (Join-Path $script:Tmp 'webdata')) }
        if ($env:OS -eq 'Windows_NT') { $sp.WindowStyle = 'Hidden' }
        $script:Proc = Start-Process @sp
        for ($i = 0; $i -lt 80; $i++) { if ((Test-Path $script:Out) -and (Get-Content $script:Out -Raw) -match 'READY') { break }; Start-Sleep -Milliseconds 250 }
        $script:Base = "http://127.0.0.1:$($script:Port)"
        function Call([string]$Path, $Body) {
            $json = ConvertTo-Json -InputObject $Body -Depth 8 -Compress
            try {
                $r = Invoke-WebRequest -Uri ($script:Base + $Path) -Method Post -Body ([System.Text.Encoding]::UTF8.GetBytes($json)) -ContentType 'application/json' -Headers @{ 'X-Toolbox-Request' = '1' } -UseBasicParsing
                [pscustomobject]@{ Status = [int]$r.StatusCode; Text = $r.Content }
            } catch {
                $resp = $_.Exception.Response
                $text = ''
                if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $text = $_.ErrorDetails.Message }
                elseif ($resp -and $resp.PSObject.Methods['GetResponseStream']) {
                    # Windows PowerShell 5.1：錯誤內容要自己讀
                    $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
                    $text = $sr.ReadToEnd(); $sr.Dispose()
                }
                [pscustomobject]@{ Status = [int]$resp.StatusCode; Text = $text }
            }
        }
    }
    AfterAll { if ($script:Proc -and -not $script:Proc.HasExited) { Stop-Process -Id $script:Proc.Id -Force } }

    It '範圍只有一項時 items 仍是陣列（第 1 項）' {
        $src = New-Src 'w1'
        $r = Call '/api/items/scan' @{ sourceRoot = $src; items = @(@{ path = 'AGENTS.md'; enabled = $true }) }
        $r.Status | Should -Be 200
        $r.Text | Should -Match '"items":\s*\['
        $p = Call '/api/pack' @{ sourceRoot = $src; items = @(@{ path = 'AGENTS.md'; enabled = $true }); dryRun = $true }
        $p.Text | Should -Match '"items":\s*\['
    }
    It '輸入錯誤回 4xx 中文訊息（第 17 項）' {
        $r = Call '/api/copy' @{ sourceRoot = (Join-Path $script:Tmp 'nope'); targetRoot = 'x'; items = @(); dryRun = $true }
        $r.Status | Should -Be 400
        $r.Text | Should -Match 'SOURCE_NOT_FOUND'
        (Call '/api/profiles/delete' @{ name = '../../victim' }).Status | Should -Be 400
    }
    It '同名 ZIP 回 409' {
        $src = New-Src 'w2'
        $b = @{ sourceRoot = $src; items = @(@{ path = 'AGENTS.md'; enabled = $true }); namePattern = 'same.zip' }
        (Call '/api/pack' $b).Status | Should -Be 200
        (Call '/api/pack' $b).Status | Should -Be 409
        $b.overwrite = $true
        (Call '/api/pack' $b).Status | Should -Be 200
    }
}
