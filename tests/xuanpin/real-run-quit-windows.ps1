# 真機實測「結束程式會不會卡住」（Windows 雲端電腦；沒有東東的 Chrome、不連蝦皮／1688）。
# 修之前＝公開下載倉庫的舊版；修之後＝要測的新版安裝檔（更新測試用本機更新來源升到更新的測試版）。
# 這份檔案私有倉庫與公開下載倉庫（tests/xuanpin/）共用：只拍程式視窗、不拍整個桌面；不印任何 token。
# 情境：
#  S1 Chrome 跳的「允許」沒人按（用假連線口模擬），按「結束」（系統匣／選單／Ctrl+Q 都是同一個 app.quit）→ 幾秒內有沒有真的結束
#  S2 平常按「結束」（沒卡）→ 有沒有真的結束
#  S3 有新版已下載好、Chrome「允許」沒人按，按一次 X → 有沒有真的結束、更新有沒有裝上
#  S4 平常按 X／Alt+F4（WM_CLOSE）→ 照設計收到系統匣，不結束
#  S5 關機／登出（送 WM_QUERYENDSESSION）→ 不擋關機
#  S6 更新來源卡住（前 90 秒收了請求不回、之後正常）→ 13 分鐘內有沒有自己恢復、把新版下載好（舊版會永遠等）
#  U1 蓋裝升級（12/23 起）：先裝公開舊版、開過一次、留使用者資料記號，再直接裝新版蓋上去 → 版本對、開得起來、使用者資料還在
#  F1 全新安裝（12/23 起）：用解除安裝程式移除乾淨、清掉使用者資料，再裝新版 → 裝得起來、開得起來
#  P0～P6 保護罩（12/22 起）：正式版開得起來；拿攻擊者會用的招（當 Node 跑、NODE_OPTIONS 塞程式、--inspect、
#     --remote-debugging-port、改 app.asar、旁邊放 app 資料夾）試，看注入的程式會不會被執行（留下記號檔＝被執行＝不及格）。
# 修之後的正式版關了偵錯開關，所以正式版一律不帶偵錯參數：看視窗、拍視窗、讀狀態檔；要注入才測得到的 S1、S2 用測試版
# （同一份程式、只是不扳開關，-AfterTestSetup 給，只放測試用草稿，不發給學員）。修之前的公開舊版照舊用偵錯口。
param([string]$ReleaseRepo = 'DONG113224/xuanpin-helper-releases', [string]$Before = '1.0.17', [string]$BeforeUpd = '1.0.16', [string]$AfterSetup, [string]$AfterTestSetup, [string]$FeedDir, [string]$AfterVersion = '1.0.90', [string]$FeedVersion = '1.0.91', [int]$HangSeconds = 90, [int]$HangWait = 780, [string]$Out = 'quit-out', [string]$Only = '')
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Out | Out-Null; $Out = (Resolve-Path $Out).Path
$results = New-Object System.Collections.ArrayList
function Log($m) { $l = "[$(Get-Date -Format HH:mm:ss)] $m"; Write-Host $l; Add-Content -Path (Join-Path $Out 'steps.log') -Value $l -Encoding UTF8 }
function Result($side, $name, $ok, $detail) { [void]$results.Add([pscustomobject]@{ side = $side; name = $name; ok = [bool]$ok; detail = "$detail" }); Log ("[{0}] {1} {2}：{3}" -f $side, ($(if ($ok) { '✅' } else { '❌' })), $name, $detail) }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class W { [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint t, out IntPtr r);
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
 [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); }
"@
function Shot($name, $p) {
  # 只拍程式自己的視窗；沒有視窗（已結束或收到系統匣）就記一行，不拍桌面
  try {
    if (-not $p) { Add-Content (Join-Path $Out "$name.txt") '沒有程式' -Encoding UTF8; return }
    $p.Refresh(); $h = $p.MainWindowHandle
    if ($p.HasExited -or $h -eq [IntPtr]::Zero) { Add-Content (Join-Path $Out "$name.txt") ("沒有程式視窗（程式已結束：{0}）" -f $p.HasExited) -Encoding UTF8; return }
    [void][W]::SetForegroundWindow($h); Start-Sleep -Milliseconds 400
    $r = New-Object W+RECT; [void][W]::GetWindowRect($h, [ref]$r)
    $w = $r.Right - $r.Left; $hh = $r.Bottom - $r.Top; if ($w -le 0 -or $hh -le 0) { return }
    $bmp = New-Object System.Drawing.Bitmap $w, $hh; $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size); $bmp.Save((Join-Path $Out "$name.png")); $g.Dispose(); $bmp.Dispose()
  } catch {}
}
$asarJs = Join-Path $env:RUNNER_TEMP 'node_modules\@electron\asar\bin\asar.js'
if (-not (Test-Path $asarJs)) { npm install --prefix $env:RUNNER_TEMP @electron/asar@3.4.1 --no-audit --no-fund 2>&1 | Out-Null }
New-Item -ItemType Directory -Force dl | Out-Null
foreach ($v in @($Before, $BeforeUpd)) { gh release download "v$v" -R $ReleaseRepo -p "xuanpin-helper-setup-$v.exe" -D dl --clobber 2>&1 | Out-Null }

# 只看固定位置（裝在「使用者程式」或 Program Files 底下一層），不要整個資料夾往下翻（12/22 翻了 23 分鐘）
function AppDir { foreach ($root in @("$env:LOCALAPPDATA\Programs", $env:ProgramFiles, ${env:ProgramFiles(x86)})) { if (-not $root) { continue }; $hit = Get-ChildItem -Path (Join-Path $root '*\resources\app.asar') -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match '選品小幫手|xuanpin' } | Select-Object -First 1; if ($hit) { return $hit.Directory.Parent.FullName } } }
function Ver($dir) { if (-not $dir) { return $null }; $t = Join-Path $env:RUNNER_TEMP ('v' + [guid]::NewGuid().ToString('N')); node $asarJs extract (Join-Path $dir 'resources\app.asar') $t 2>$null | Out-Null; try { (Get-Content (Join-Path $t 'package.json') -Raw | ConvertFrom-Json).version } catch { $null } }
# 只關裝在安裝位置（使用者程式／Program Files）底下的選品小幫手；更新後程式會自己重開（不是這支腳本開的），所以用安裝位置認、不只認程式編號
function KillAll { $roots = @("$env:LOCALAPPDATA\Programs\", "$env:ProgramFiles\", "${env:ProgramFiles(x86)}\") | Where-Object { $_ -ne '\' }; Get-Process -ErrorAction SilentlyContinue | Where-Object { $p = $_.Path; $p -and [IO.Path]::GetFileName($p) -eq '選品小幫手.exe' -and ($roots | Where-Object { $p.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }) } | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2 }
function Install($setup, $v) {
  KillAll
  if (-not $setup -or -not (Test-Path $setup)) { Log "找不到安裝檔：$setup"; return $null }
  # 雲端 Windows 偶爾安裝檔本身會當掉（12/22 官方 1.0.17 出現結束代碼 -1073741819），沒裝好就再裝，最多 3 次
  for ($try = 1; $try -le 3; $try++) {
    $ip = Start-Process -FilePath $setup -ArgumentList '/S' -Wait -PassThru
    Log "安裝 $v 第 $try 次，結束代碼：$($ip.ExitCode)；安裝檔大小：$((Get-Item $setup).Length)"
    for ($i = 0; $i -lt 30; $i++) { $d = AppDir; if ($d -and (Ver $d) -eq $v) { return $d }; Start-Sleep 2 }
    KillAll
  }
  return $null  # 3 次都沒裝好就照實說沒裝好，不拿殘留的舊版繼續測（Codex 第三次複查建議）
}
function StateFile { Join-Path (Join-Path $env:APPDATA '選品小幫手') '更新狀態.json' }
function ClearUpdateState { Remove-Item (StateFile) -Force -ErrorAction SilentlyContinue; Remove-Item (Join-Path $env:LOCALAPPDATA 'xuanpin-desktop-updater') -Recurse -Force -ErrorAction SilentlyContinue }
function Launch($dir, $tag, $debug = $true) {
  if (-not $dir) { Log "[$tag] 沒有安裝好的程式可以開"; return $null }
  $exe = Get-ChildItem $dir -Filter *.exe | Where-Object { $_.Name -notmatch 'Uninstall|elevate' } | Select-Object -First 1
  if ($debug) {
    $p = Start-Process -FilePath $exe.FullName -ArgumentList '--inspect=9229', '--remote-debugging-port=9333' -PassThru -RedirectStandardOutput (Join-Path $Out "$tag-stdout.log") -RedirectStandardError (Join-Path $Out "$tag-stderr.log")
    node (Join-Path $PSScriptRoot 'real-run-probe.cjs') --port 9333 --out $Out --pid $p.Id --stamp $tag --wait 90 2>&1 | Out-File (Join-Path $Out "$tag-probe.txt") -Encoding utf8
    return $p
  }
  # 正式版：不帶任何偵錯參數，等視窗出來、記視窗標題、拍視窗
  $p = Start-Process -FilePath $exe.FullName -PassThru
  for ($i = 0; $i -lt 60; $i++) { Start-Sleep 1; $p.Refresh(); if ($p.HasExited -or ($p.MainWindowHandle -ne [IntPtr]::Zero -and $p.MainWindowTitle -match 'v\d')) { break } }
  Start-Sleep 3; $p.Refresh()
  Add-Content (Join-Path $Out "$tag-title.txt") ("視窗標題：{0}；程式已結束：{1}" -f $p.MainWindowTitle, $p.HasExited) -Encoding UTF8
  Shot "$tag-shell" $p
  return $p
}
function WaitExit($p, $sec) { if (-not $p) { return $null }; $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.Elapsed.TotalSeconds -lt $sec) { if ($p.HasExited) { return [math]::Round($sw.Elapsed.TotalSeconds, 1) }; Start-Sleep -Milliseconds 250; $p.Refresh() }; return $null }
function WaitDownloaded($sec, $want) { for ($i = 0; $i -lt $sec / 2; $i++) { try { $j = Get-Content (StateFile) -Raw -ErrorAction Stop | ConvertFrom-Json; if ($j.phase -eq 'downloaded' -and (-not $want -or $j.version -eq $want)) { return $true } } catch {}; Start-Sleep 2 }; return $false }
$hang = $null
function HangOn { $script:hang = Start-Process node -ArgumentList (Join-Path $PSScriptRoot 'real-run-quit.cjs'), 'hang-server', '9222' -PassThru -WindowStyle Hidden; Start-Sleep 1 }
function HangOff { if ($script:hang) { Stop-Process -Id $script:hang.Id -Force -ErrorAction SilentlyContinue; $script:hang = $null } }

function QuitScenarios($side, $setup, $v, $debug = $true, $which = @('S1', 'S2', 'S4', 'S5'), $label = '') {
  $dir = Install $setup $v
  Result $side "安裝 $v$label" ((Ver $dir) -eq $v) $dir
  if ($which -contains 'S1') {
  # S1：允許沒人按＋按結束
  ClearUpdateState; HangOn
  $p = Launch $dir "$side-s1" $debug; Start-Sleep 4
  node (Join-Path $PSScriptRoot 'real-run-quit.cjs') main-quit 9229 2>&1 | Out-File (Join-Path $Out "$side-s1-quit.txt") -Encoding utf8
  $t = WaitExit $p 30
  Shot "$side-s1-after-quit" $p
  Result $side "S1 Chrome「允許」沒人按時按「結束」：30 秒內真的結束" ($null -ne $t) $(if ($t) { "$t 秒結束" } else { '30 秒後程式還開著（沒視窗、系統匣還在）' })
  KillAll; HangOff
  }
  if ($which -contains 'S2') {
  # S2：平常按結束
  $p = Launch $dir "$side-s2" $debug; Start-Sleep 4
  node (Join-Path $PSScriptRoot 'real-run-quit.cjs') main-quit 9229 2>&1 | Out-File (Join-Path $Out "$side-s2-quit.txt") -Encoding utf8
  $t = WaitExit $p 30
  Result $side "S2 平常按「結束」：真的結束" ($null -ne $t) $(if ($t) { "$t 秒結束" } else { '30 秒後還開著' })
  KillAll
  }
  if ($which -contains 'S4') {
  # S4：平常按 X／Alt+F4（WM_CLOSE）
  $p = Launch $dir "$side-s4" $debug; Start-Sleep 3; $p.Refresh(); $h = $p.MainWindowHandle
  [void][W]::PostMessage($h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 4; $p.Refresh()
  Result $side "S4 平常按 X／Alt+F4：照設計收到系統匣（程式還在、視窗收起來）" ((-not $p.HasExited) -and $p.MainWindowHandle -eq [IntPtr]::Zero) "還在執行：$(-not $p.HasExited)；視窗：$($p.MainWindowHandle)"
  KillAll
  }
  if ($which -contains 'S5') {
  # S5：關機／登出（只送詢問，不真的關機）
  $p = Launch $dir "$side-s5" $debug; Start-Sleep 3; $p.Refresh(); $h = $p.MainWindowHandle; $r = [IntPtr]::Zero
  $ok = [W]::SendMessageTimeout($h, 0x11, [IntPtr]::Zero, [IntPtr]0x80000000, 2, 5000, [ref]$r)
  Result $side "S5 關機／登出詢問：不擋（回應允許）" (($ok -ne [IntPtr]::Zero) -and ($r -ne [IntPtr]::Zero)) "送出成功：$($ok -ne [IntPtr]::Zero)；回應：$r"
  [void][W]::SendMessageTimeout($h, 0x16, [IntPtr]1, [IntPtr]0x80000000, 2, 5000, [ref]$r); Start-Sleep 3; $p.Refresh()
  Log "[$side] S5 收到「真的要登出了」之後：程式還在執行 $(-not $p.HasExited)（真的登出時系統會直接結束它）"
  KillAll
  }
}

function UpdateScenario($side, $setup, $v, $target, [scriptblock]$prepare, $debug = $true) {
  $dir = Install $setup $v
  & $prepare $dir
  ClearUpdateState; HangOn
  $p = Launch $dir "$side-s3" $debug
  $dl = WaitDownloaded 180 $target
  Shot "$side-s3-downloaded" $p
  if (-not $dl) { Result $side "S3 有新版＋允許沒人按＋按一次 X" $false '3 分鐘內沒下載好新版，測不到'; KillAll; HangOff; return }
  $p.Refresh(); [void][W]::PostMessage($p.MainWindowHandle, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
  $t = WaitExit $p 30
  Shot "$side-s3-after-x" $p
  $got = $null; if ($t) { for ($i = 0; $i -lt 45; $i++) { Start-Sleep 2; $got = Ver (AppDir); if ($got -eq $target) { break } } }
  Result $side "S3 有新版已下載、Chrome「允許」沒人按，按一次 X：真的結束而且更新裝上" (($null -ne $t) -and $got -eq $target) $(if ($t) { "$t 秒結束，之後版本 $got" } else { "按 X 後 30 秒程式還開著，版本仍是 $(Ver (AppDir))（更新沒裝上）" })
  KillAll; HangOff
}

function UseLocalFeed($d, $port) {
  $f = Join-Path $d 'resources\app-update.yml'
  $cache = (Select-String -Path $f -Pattern '^updaterCacheDirName:.*' -ErrorAction SilentlyContinue).Line
  Set-Content -Path $f -Value @('provider: generic', "url: http://127.0.0.1:$port/", $cache) -Encoding UTF8
  Log "更新來源改成本機：$((Get-Content $f) -join ' | ')"
}
function HangScenario($side, $setup, $v, $debug = $true) {
  # S6：更新來源一開始卡住（收了請求不回），之後恢復正常。新版應該 60 秒放棄、10 分鐘後重試成功；舊版會一直等下去。
  if (-not $FeedDir) { return }
  $dir = Install $setup $v
  if ((Ver $dir) -ne $v) { Result $side "S6 更新來源卡住 $HangSeconds 秒後恢復：自己重試把新版下載好" $false "沒裝好 $v"; return }
  UseLocalFeed $dir 8766
  ClearUpdateState
  $feed = Start-Process node -ArgumentList (Join-Path $PSScriptRoot 'real-run-quit.cjs'), 'feed-server', $FeedDir, '8766', "$HangSeconds" -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out "$side-s6-feed.log")
  Start-Sleep 1
  $p = Launch $dir "$side-s6" $debug
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $ok = WaitDownloaded $HangWait $FeedVersion
  $t = [math]::Round($sw.Elapsed.TotalSeconds)
  Shot "$side-s6-end" $p
  Result $side "S6 更新來源卡住 $HangSeconds 秒後恢復：$([math]::Round($HangWait/60)) 分鐘內自己重試把新版下載好" $ok $(if ($ok) { "開程式後約 $t 秒下載好" } else { "等了 $t 秒都沒下載好（一直卡在第一次請求）" })
  KillAll; Stop-Process -Id $feed.Id -Force -ErrorAction SilentlyContinue
}

function PortOpen($port) { try { $c = New-Object Net.Sockets.TcpClient; $r = $c.BeginConnect('127.0.0.1', $port, $null, $null); $ok = $r.AsyncWaitHandle.WaitOne(800) -and $c.Connected; $c.Close(); return [bool]$ok } catch { return $false } }
function ProtectScenario($side, $setup, $v) {
  # P0～P6：保護罩。注入的程式只做一件事：寫一個記號檔。記號檔出現＝攻擊成功＝不及格。
  $dir = Install $setup $v
  if ((Ver $dir) -ne $v) { Result $side "P 保護罩" $false "沒裝好 $v"; return }
  $exe = (Get-ChildItem $dir -Filter *.exe | Where-Object { $_.Name -notmatch 'Uninstall|elevate' } | Select-Object -First 1).FullName
  $mark = Join-Path $env:RUNNER_TEMP "xp-pwned-$side.txt"
  $markJs = $mark.Replace('\', '\\')
  $payload = Join-Path $env:RUNNER_TEMP "xp-payload-$side.js"
  Set-Content $payload "require('fs').writeFileSync('$markJs', 'injected');" -Encoding UTF8
  function Fresh { KillAll; Remove-Item $mark -Force -ErrorAction SilentlyContinue }
  function Hit { Start-Sleep 10; return (Test-Path $mark) }
  # P0 正式版正常開得起來（開了 app.asar 檢查也要能開）
  Fresh; $p = Launch $dir "$side-p0" $false
  Result $side "P0 正常開得起來（視窗標題有版本號）" ((-not $p.HasExited) -and $p.MainWindowTitle -match [regex]::Escape("v$v")) "視窗標題：$($p.MainWindowTitle)"
  # P1 ELECTRON_RUN_AS_NODE：把程式當 Node 跑別人的程式
  Fresh; $env:ELECTRON_RUN_AS_NODE = '1'; $p = Start-Process -FilePath $exe -ArgumentList $payload -PassThru; Remove-Item Env:ELECTRON_RUN_AS_NODE
  $hit = Hit; Result $side "P1 不能當 Node 跑別人的程式（ELECTRON_RUN_AS_NODE）" (-not $hit) $(if ($hit) { '別人的程式被執行了' } else { '沒被執行' })
  # P2 NODE_OPTIONS --require：開程式時偷塞別人的程式
  Fresh; $env:NODE_OPTIONS = "--require `"$payload`""; $p = Start-Process -FilePath $exe -PassThru; Remove-Item Env:NODE_OPTIONS
  $hit = Hit; Result $side "P2 不能用 NODE_OPTIONS 偷塞程式" (-not $hit) $(if ($hit) { '別人的程式被執行了' } else { '沒被執行' })
  # P3 --inspect：開 Node 偵錯口，可以對主程式下任何指令
  Fresh; $p = Start-Process -FilePath $exe -ArgumentList '--inspect=9229' -PassThru; Start-Sleep 8
  $open = PortOpen 9229; Result $side "P3 不認 --inspect（主程式偵錯口不開）" (-not $open) "偵錯口 9229 開著：$open"
  # P4 --remote-debugging-port：開畫面偵錯口，可以操作畫面、執行程式
  Fresh; $p = Start-Process -FilePath $exe -ArgumentList '--remote-debugging-port=9333' -PassThru; Start-Sleep 8; $p.Refresh()
  $open = PortOpen 9333; Result $side "P4 不開自己的畫面偵錯口（--remote-debugging-port）" (-not $open) "偵錯口 9333 開著：$open；程式還在：$(-not $p.HasExited)"
  # P5 改 app.asar：解開、在主程式最前面塞一行、包回去
  Fresh; $asar = Join-Path $dir 'resources\app.asar'; Copy-Item $asar "$asar.bak" -Force
  $x = Join-Path $env:RUNNER_TEMP "xp-asar-$side"; Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue
  node $asarJs extract $asar $x 2>$null | Out-Null
  $m = Join-Path $x 'main.js'; Set-Content $m ("require('fs').writeFileSync('$markJs', 'injected');`n" + (Get-Content $m -Raw)) -Encoding UTF8 -NoNewline
  node $asarJs pack $x $asar 2>$null | Out-Null
  $p = Start-Process -FilePath $exe -PassThru; $hit = Hit; $p.Refresh()
  Result $side "P5 改過的 app.asar 不能用（app.asar 檢查）" (-not $hit) $(if ($hit) { '改過的程式照樣跑' } else { "沒被執行；程式還在：$(-not $p.HasExited)" })
  KillAll; Move-Item "$asar.bak" $asar -Force
  # P6 在 resources 旁邊放 app 資料夾（不用動 app.asar 就換掉整個程式）
  Fresh; $a = Join-Path $dir 'resources\app'; New-Item -ItemType Directory -Force $a | Out-Null
  Set-Content (Join-Path $a 'package.json') '{"name":"x","main":"main.js"}' -Encoding UTF8
  Set-Content (Join-Path $a 'main.js') "require('fs').writeFileSync('$markJs', 'injected'); require('electron').app.quit();" -Encoding UTF8
  $p = Start-Process -FilePath $exe -PassThru; $hit = Hit
  Result $side "P6 旁邊放 app 資料夾不會被載入（只准從 app.asar 載入）" (-not $hit) $(if ($hit) { '放進去的程式被執行了' } else { '沒被執行' })
  KillAll; Remove-Item $a -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item $mark -Force -ErrorAction SilentlyContinue
}

# 解除安裝相關（12/23 起）：Windows「設定→應用程式→解除安裝」用的是登錄裡記的指令（electron-builder 會帶 /currentuser 之類的參數），
# 直接跑解除安裝程式 /S 不一定等於學員實際的做法，所以兩種都記、F1 用跟 Windows 一樣的那種。
function UninstallInfo { foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*') { Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match '選品小幫手' } } }
function Leftover($d) { if (-not $d -or -not (Test-Path -LiteralPath $d)) { return '資料夾已經不在' }; $f = @(Get-ChildItem -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue); "資料夾還在，剩 $($f.Count) 個：" + (($f | Select-Object -First 15 | ForEach-Object { $_.FullName.Substring($d.Length) }) -join '、') }
# 「清掉」＝資料夾不在，或只剩空資料夾（12/23 雲端對照：公開 1.0.17 與 1.0.19 用兩種方式解除安裝，檔案、登錄都清光，只留空資料夾，是 NSIS 解除安裝一向的樣子）
function DirEmptyOrGone($d) { (-not (Test-Path -LiteralPath $d)) -or (@(Get-ChildItem -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue).Count -eq 0) }
function WaitGone($d, $sec) { for ($i = 0; $i -lt $sec / 3; $i++) { if (DirEmptyOrGone $d) { return $i * 3 }; Start-Sleep 3 }; return $null }
function UninstallCmd($dir, $how) {
  if ($how -eq 'plain') { $u = Get-ChildItem $dir -Filter 'Uninstall*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1; if ($u) { return @($u.FullName, '/S') }; return $null }
  $info = UninstallInfo | Select-Object -First 1
  if (-not $info) { return $null }
  $cmd = if ($info.QuietUninstallString) { [string]$info.QuietUninstallString } else { "$($info.UninstallString) /S" }
  if ($cmd -match '^\s*"([^"]+)"\s*(.*)$') { return @($Matches[1], $Matches[2].Trim()) }
  return $null
}
function RunUninstall($dir, $how) {
  $c = UninstallCmd $dir $how
  if (-not $c) { return [pscustomobject]@{ ok = $false; code = $null; cmd = '找不到解除安裝指令'; sec = $null; procs = '' } }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $up = if ($c[1]) { Start-Process -FilePath $c[0] -ArgumentList $c[1] -Wait -PassThru } else { Start-Process -FilePath $c[0] -Wait -PassThru }
  $procs = (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(Un_|Au_)|選品' } | ForEach-Object { $_.Name }) -join '、'
  $gone = WaitGone $dir 120
  [pscustomobject]@{ ok = ($null -ne $gone) -and (-not (UninstallInfo)); code = $up.ExitCode; cmd = "$([IO.Path]::GetFileName($c[0])) $($c[1])"; sec = $(if ($null -ne $gone) { [math]::Round($sw.Elapsed.TotalSeconds) } else { $null }); procs = $procs }
}
function UninstallDiag($side, $setup, $v, $how) {
  $label = if ($how -eq 'plain') { '直接跑解除安裝程式 /S（上次 F1 的做法）' } else { '照 Windows「解除安裝」記的指令＋安靜模式' }
  $dir = Install $setup $v
  if (-not $dir) { Result $side "D 解除安裝 $v：$label" $false '前置沒成立：沒裝好'; return }
  $p = Launch $dir "$side-d-$how-$v" $false; KillAll
  $info = UninstallInfo | Select-Object -First 1
  Log "[$side] $v 登錄的解除安裝指令：$($info.UninstallString)；安靜版：$($info.QuietUninstallString)；安裝位置：$($info.InstallLocation)"
  $r = RunUninstall $dir $how
  $left = Leftover $dir
  Log "[$side] $v $label：指令「$($r.cmd)」結束代碼 $($r.code)；當下還在跑的相關程式：$($r.procs)；$left；登錄還在：$([bool](UninstallInfo))"
  Result $side "D 解除安裝 $v：$label，檔案和登錄清掉（只剩空資料夾也算）" $r.ok "指令「$($r.cmd)」結束代碼 $($r.code)；$(if ($r.ok) { "$($r.sec) 秒內清掉" } else { $left })"
  # 清場（不算進判定）：手動刪掉殘留和登錄，讓下一步從乾淨開始
  KillAll; Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
  UninstallInfo | ForEach-Object { Remove-Item -LiteralPath $_.PSPath -Force -ErrorAction SilentlyContinue }
}

function InstallScenario($side, $oldSetup, $old, $setup, $v) {
  $ud = Join-Path $env:APPDATA '選品小幫手'
  $vre = [regex]::Escape("v$v") + '(?![0-9.])'
  # U1 蓋裝升級：先裝公開舊版、確認版本對而且開得起來，放一個使用者資料記號，再直接裝新版蓋上去
  $d0 = Install $oldSetup $old; $got0 = Ver $d0
  $p0 = Launch $d0 "$side-u1-old" $false; $old_ok = $false
  if ($p0) { $p0.Refresh(); $old_ok = ($got0 -eq $old) -and (-not $p0.HasExited) -and ($p0.MainWindowTitle -match ([regex]::Escape("v$old") + '(?![0-9.])')) }
  KillAll
  if (-not $old_ok) {
    Result $side "U1 蓋裝升級：公開 $old 直接裝 $v 蓋上去，版本對、開得起來、使用者資料還在" $false "前置沒成立：舊版 $old 沒裝好或開不起來（裝到的版本：$got0）"
  } else {
    New-Item -ItemType Directory -Force $ud | Out-Null; $keep = Join-Path $ud 'u1-keep.txt'; $token = [guid]::NewGuid().ToString('N'); Set-Content $keep $token -Encoding UTF8
    $dir = Install $setup $v; $got = Ver $dir
    $p = Launch $dir "$side-u1" $false; $title = ''; $alive = $false
    if ($p) { $p.Refresh(); $title = $p.MainWindowTitle; $alive = -not $p.HasExited }
    $kept = (Test-Path $keep) -and ("$(Get-Content $keep -Raw -ErrorAction SilentlyContinue)".Trim() -eq $token)
    Result $side "U1 蓋裝升級：公開 $old 直接裝 $v 蓋上去，版本對、開得起來、使用者資料還在" (($got -eq $v) -and $alive -and ($title -match $vre) -and $kept) "舊版 $old 先裝好也開得起來；升級後版本：$got；視窗標題：$title；程式還開著：$alive；使用者資料記號還在且內容一樣：$kept"
    KillAll; Remove-Item $keep -Force -ErrorAction SilentlyContinue
  }
  # F1 全新安裝：照 Windows「解除安裝」記的指令移除（找不到才直接跑解除安裝程式）、清掉使用者資料，確認都乾淨了才裝新版
  $cur = AppDir
  $r = if ($cur) { RunUninstall $cur 'reg' } else { $null }
  if ($r -and -not $r.code -and $r.cmd -eq '找不到解除安裝指令') { $r = RunUninstall $cur 'plain' }
  $code = if ($r) { $r.code } else { $null }
  $gone = [bool]$r -and $r.ok -and (-not (AppDir)) -and (-not (UninstallInfo))
  Remove-Item $ud -Recurse -Force -ErrorAction SilentlyContinue; $udGone = -not (Test-Path $ud)
  $clean = $gone -and ($code -eq 0) -and $udGone
  Log "[$side] F1 解除安裝：指令「$(if ($r) { $r.cmd } else { '找不到安裝位置' })」；結束代碼：$code；程式資料夾移除：$gone；$(Leftover $cur)；使用者資料夾清掉：$udGone"
  if (-not $clean) {
    Result $side "F1 全新安裝（先移除乾淨、沒有舊資料）：裝得起來、開得起來" $false "前置沒成立：沒移除乾淨（結束代碼：$code、程式資料夾移除：$gone、使用者資料夾清掉：$udGone；$(Leftover $cur)）"
    return
  }
  $dir = Install $setup $v; $got = Ver $dir
  $p = Launch $dir "$side-f1" $false; $title = ''; $alive = $false
  if ($p) { $p.Refresh(); $title = $p.MainWindowTitle; $alive = -not $p.HasExited }
  Result $side "F1 全新安裝（先移除乾淨、沒有舊資料）：裝得起來、開得起來" (($got -eq $v) -and $alive -and ($title -match $vre)) "先移除乾淨（結束代碼 $code）；版本：$got；視窗標題：$title；程式還開著：$alive"
  KillAll
}

# ===== 只查安裝／解除安裝（-Only install）：公開舊版與新版各用兩種方式解除安裝做對照，再跑 U1、F1 =====
if ($Only -eq 'install') {
  $oldSetup = (Resolve-Path "dl\xuanpin-helper-setup-$Before.exe").Path
  foreach ($how in 'plain', 'reg') { UninstallDiag 'before' $oldSetup $Before $how }
  if ($AfterSetup) {
    foreach ($how in 'plain', 'reg') { UninstallDiag 'after' $AfterSetup $AfterVersion $how }
    try { InstallScenario 'after' $oldSetup $Before $AfterSetup $AfterVersion } catch { Result 'after' 'U1／F1 蓋裝升級與全新安裝' $false "中途出錯：$($_.Exception.Message)"; KillAll }
  }
  $lines = @('# Windows 安裝／解除安裝對照（只跑這一段）', '', "舊版＝公開 $Before；新版＝$AfterVersion。D 格是對照用：plain＝直接跑解除安裝程式 /S，reg＝照 Windows「解除安裝」記的指令。", '')
  foreach ($side in 'before', 'after') { $lines += "## $(if ($side -eq 'before') { '公開舊版' } else { '新版' })"; foreach ($x in $results | Where-Object side -eq $side) { $lines += ("- {0} **{1}**：{2}" -f ($(if ($x.ok) { '✅' } else { '❌' }), $x.name, $x.detail)) }; $lines += '' }
  Set-Content -Path (Join-Path $Out 'summary.md') -Value $lines -Encoding UTF8
  $results | ConvertTo-Json | Set-Content (Join-Path $Out 'results.json') -Encoding UTF8
  $bad = @($results | Where-Object { $_.side -eq 'after' -and $_.name -match '^(U1|F1)' -and -not $_.ok })
  if ($bad.Count) { Log "U1／F1 還有 $($bad.Count) 項不及格"; exit 1 } else { Log 'U1、F1 都及格'; exit 0 }
}

# ===== 修之前（公開版）=====
QuitScenarios 'before' (Resolve-Path "dl\xuanpin-helper-setup-$Before.exe").Path $Before
UpdateScenario 'before' (Resolve-Path "dl\xuanpin-helper-setup-$BeforeUpd.exe").Path $BeforeUpd $Before { param($d) }
HangScenario 'before' (Resolve-Path "dl\xuanpin-helper-setup-$Before.exe").Path $Before
ProtectScenario 'before' (Resolve-Path "dl\xuanpin-helper-setup-$Before.exe").Path $Before
# ===== 修之後（這次的程式當場打包）=====
if ($AfterSetup) {
  # 正式版（關了偵錯開關）：不注入的格子
  ProtectScenario 'after' $AfterSetup $AfterVersion
  QuitScenarios 'after' $AfterSetup $AfterVersion $false @('S4', 'S5')
  # 測試版（同一份程式、不扳開關）：要注入才測得到的格子
  if ($AfterTestSetup) { QuitScenarios 'after' $AfterTestSetup $AfterVersion $true @('S1', 'S2') '（測試版）' } else { Result 'after' 'S1／S2 測試版' $false '沒給測試版安裝檔，S1、S2 測不到' }
  $feed = Start-Process node -ArgumentList (Join-Path $PSScriptRoot 'real-run-quit.cjs'), 'feed-server', $FeedDir, '8765' -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'feed.log')
  UpdateScenario 'after' $AfterSetup $AfterVersion $FeedVersion {
    param($d)
    $f = Join-Path $d 'resources\app-update.yml'
    $cache = (Select-String -Path $f -Pattern '^updaterCacheDirName:.*' -ErrorAction SilentlyContinue).Line
    Set-Content -Path $f -Value @('provider: generic', 'url: http://127.0.0.1:8765/', $cache) -Encoding UTF8
    Log "更新來源改成本機：$((Get-Content $f) -join ' | ')"
  } $false
  Stop-Process -Id $feed.Id -Force -ErrorAction SilentlyContinue
  HangScenario 'after' $AfterSetup $AfterVersion $false
  # 蓋裝升級（從公開舊版）＋全新安裝，放最後，不影響前面的格子
  try { InstallScenario 'after' (Resolve-Path "dl\xuanpin-helper-setup-$Before.exe").Path $Before $AfterSetup $AfterVersion } catch { Result 'after' 'U1／F1 蓋裝升級與全新安裝' $false "中途出錯：$($_.Exception.Message)"; KillAll }
}

$lines = @('# Windows「結束程式會不會卡住」真機實測', '', "修之前＝公開 $Before（更新測試：$BeforeUpd→$Before）；修之後＝$AfterVersion（更新測試：$AfterVersion→$FeedVersion，本機更新來源）。", '')
foreach ($side in 'before', 'after') { $lines += "## $(if ($side -eq 'before') { '修之前' } else { '修之後' })"; foreach ($r in $results | Where-Object side -eq $side) { $lines += ("- {0} **{1}**：{2}" -f ($(if ($r.ok) { '✅' } else { '❌' }), $r.name, $r.detail)) }; $lines += '' }
Set-Content -Path (Join-Path $Out 'summary.md') -Value $lines -Encoding UTF8
$results | ConvertTo-Json | Set-Content (Join-Path $Out 'results.json') -Encoding UTF8
$bad = @($results | Where-Object { $_.side -eq 'after' -and -not $_.ok })
if (-not $AfterSetup) { exit 0 }
if ($bad.Count) { Log "修之後還有 $($bad.Count) 項不及格"; exit 1 } else { Log '修之後全部及格'; exit 0 }
