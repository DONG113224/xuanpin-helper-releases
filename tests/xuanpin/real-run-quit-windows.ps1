# 真機實測「結束程式會不會卡住」（Windows 雲端電腦；沒有東東的 Chrome、不連蝦皮／1688）。
# 修之前＝本倉庫公開的舊版；修之後＝草稿 release（不公開）裡的測試版 1.0.90（更新測試用本機更新來源升到 1.0.91）。
# 公開倉庫版：只拍程式視窗、不拍整個桌面；不印任何 token。
# 情境：
#  S1 Chrome 跳的「允許」沒人按（用假連線口模擬），按「結束」（系統匣／選單／Ctrl+Q 都是同一個 app.quit）→ 幾秒內有沒有真的結束
#  S2 平常按「結束」（沒卡）→ 有沒有真的結束
#  S3 有新版已下載好、Chrome「允許」沒人按，按一次 X → 有沒有真的結束、更新有沒有裝上
#  S4 平常按 X／Alt+F4（WM_CLOSE）→ 照設計收到系統匣，不結束
#  S5 關機／登出（送 WM_QUERYENDSESSION）→ 不擋關機
param([string]$Before = '1.0.17', [string]$BeforeUpd = '1.0.16', [string]$AfterSetup, [string]$FeedDir, [string]$AfterVersion = '1.0.90', [string]$FeedVersion = '1.0.91', [string]$Out = 'quit-out')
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
foreach ($v in @($Before, $BeforeUpd)) { gh release download "v$v" -R $env:GITHUB_REPOSITORY -p "xuanpin-helper-setup-$v.exe" -D dl --clobber 2>&1 | Out-Null }

function AppDir { $hit = Get-ChildItem -Path "$env:LOCALAPPDATA\Programs", $env:ProgramFiles, ${env:ProgramFiles(x86)} -Recurse -Filter app.asar -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match '選品小幫手|xuanpin' } | Select-Object -First 1; if ($hit) { $hit.Directory.Parent.FullName } }
function Ver($dir) { $t = Join-Path $env:RUNNER_TEMP ('v' + [guid]::NewGuid().ToString('N')); node $asarJs extract (Join-Path $dir 'resources\app.asar') $t 2>$null | Out-Null; try { (Get-Content (Join-Path $t 'package.json') -Raw | ConvertFrom-Json).version } catch { $null } }
function KillAll { Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -match 'xuanpin|選品小幫手' -and $_.Path -notmatch 'setup' } | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2 }
function Install($setup, $v) {
  KillAll
  if (-not $setup -or -not (Test-Path $setup)) { Log "找不到安裝檔：$setup"; return $null }
  $ip = Start-Process -FilePath $setup -ArgumentList '/S' -Wait -PassThru
  Log "安裝 $v 結束代碼：$($ip.ExitCode)；安裝檔大小：$((Get-Item $setup).Length)"
  for ($i = 0; $i -lt 60; $i++) { $d = AppDir; if ($d -and (Ver $d) -eq $v) { return $d }; Start-Sleep 2 }
  return (AppDir)
}
function ClearUpdateState { Get-ChildItem -Path $env:APPDATA -Recurse -Filter '更新狀態.json' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue; Get-ChildItem $env:LOCALAPPDATA -Directory -Filter '*updater*' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
function Launch($dir, $tag) {
  if (-not $dir) { Log "[$tag] 沒有安裝好的程式可以開"; return $null }
  $exe = Get-ChildItem $dir -Filter *.exe | Where-Object { $_.Name -notmatch 'Uninstall|elevate' } | Select-Object -First 1
  $p = Start-Process -FilePath $exe.FullName -ArgumentList '--inspect=9229', '--remote-debugging-port=9333' -PassThru -RedirectStandardOutput (Join-Path $Out "$tag-stdout.log") -RedirectStandardError (Join-Path $Out "$tag-stderr.log")
  node tests\xuanpin\real-run-probe.cjs --port 9333 --out $Out --pid $p.Id --stamp $tag --wait 90 2>&1 | Out-File (Join-Path $Out "$tag-probe.txt") -Encoding utf8
  return $p
}
function WaitExit($p, $sec) { if (-not $p) { return $null }; $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.Elapsed.TotalSeconds -lt $sec) { if ($p.HasExited) { return [math]::Round($sw.Elapsed.TotalSeconds, 1) }; Start-Sleep -Milliseconds 250; $p.Refresh() }; return $null }
function WaitDownloaded($sec) { for ($i = 0; $i -lt $sec / 2; $i++) { $j = Get-ChildItem -Path $env:APPDATA -Recurse -Filter '更新狀態.json' -ErrorAction SilentlyContinue | Select-Object -First 1; if ($j -and (Get-Content $j.FullName -Raw) -match 'downloaded') { return $true }; Start-Sleep 2 }; return $false }
$hang = $null
function HangOn { $script:hang = Start-Process node -ArgumentList 'tests\xuanpin\real-run-quit.cjs', 'hang-server', '9222' -PassThru -WindowStyle Hidden; Start-Sleep 1 }
function HangOff { if ($script:hang) { Stop-Process -Id $script:hang.Id -Force -ErrorAction SilentlyContinue; $script:hang = $null } }

function QuitScenarios($side, $setup, $v) {
  $dir = Install $setup $v
  Result $side "安裝 $v" ((Ver $dir) -eq $v) $dir
  # S1：允許沒人按＋按結束
  ClearUpdateState; HangOn
  $p = Launch $dir "$side-s1"; Start-Sleep 4
  node tests\xuanpin\real-run-quit.cjs main-quit 9229 2>&1 | Out-File (Join-Path $Out "$side-s1-quit.txt") -Encoding utf8
  $t = WaitExit $p 30
  Shot "$side-s1-after-quit" $p
  Result $side "S1 Chrome「允許」沒人按時按「結束」：30 秒內真的結束" ($null -ne $t) $(if ($t) { "$t 秒結束" } else { '30 秒後程式還開著（沒視窗、系統匣還在）' })
  KillAll; HangOff
  # S2：平常按結束
  $p = Launch $dir "$side-s2"; Start-Sleep 4
  node tests\xuanpin\real-run-quit.cjs main-quit 9229 2>&1 | Out-File (Join-Path $Out "$side-s2-quit.txt") -Encoding utf8
  $t = WaitExit $p 30
  Result $side "S2 平常按「結束」：真的結束" ($null -ne $t) $(if ($t) { "$t 秒結束" } else { '30 秒後還開著' })
  KillAll
  # S4：平常按 X／Alt+F4（WM_CLOSE）
  $p = Launch $dir "$side-s4"; Start-Sleep 3; $p.Refresh(); $h = $p.MainWindowHandle
  [void][W]::PostMessage($h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 4; $p.Refresh()
  Result $side "S4 平常按 X／Alt+F4：照設計收到系統匣（程式還在、視窗收起來）" ((-not $p.HasExited) -and $p.MainWindowHandle -eq [IntPtr]::Zero) "還在執行：$(-not $p.HasExited)；視窗：$($p.MainWindowHandle)"
  KillAll
  # S5：關機／登出（只送詢問，不真的關機）
  $p = Launch $dir "$side-s5"; Start-Sleep 3; $p.Refresh(); $h = $p.MainWindowHandle; $r = [IntPtr]::Zero
  $ok = [W]::SendMessageTimeout($h, 0x11, [IntPtr]::Zero, [IntPtr]0x80000000, 2, 5000, [ref]$r)
  Result $side "S5 關機／登出詢問：不擋（回應允許）" (($ok -ne [IntPtr]::Zero) -and ($r -ne [IntPtr]::Zero)) "送出成功：$($ok -ne [IntPtr]::Zero)；回應：$r"
  [void][W]::SendMessageTimeout($h, 0x16, [IntPtr]1, [IntPtr]0x80000000, 2, 5000, [ref]$r); Start-Sleep 3; $p.Refresh()
  Log "[$side] S5 收到「真的要登出了」之後：程式還在執行 $(-not $p.HasExited)（真的登出時系統會直接結束它）"
  KillAll
}

function UpdateScenario($side, $setup, $v, $target, [scriptblock]$prepare) {
  $dir = Install $setup $v
  & $prepare $dir
  ClearUpdateState; HangOn
  $p = Launch $dir "$side-s3"
  $dl = WaitDownloaded 180
  Shot "$side-s3-downloaded" $p
  if (-not $dl) { Result $side "S3 有新版＋允許沒人按＋按一次 X" $false '3 分鐘內沒下載好新版，測不到'; KillAll; HangOff; return }
  $p.Refresh(); [void][W]::PostMessage($p.MainWindowHandle, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
  $t = WaitExit $p 30
  Shot "$side-s3-after-x" $p
  $got = $null; if ($t) { for ($i = 0; $i -lt 45; $i++) { Start-Sleep 2; $got = Ver (AppDir); if ($got -eq $target) { break } } }
  Result $side "S3 有新版已下載、Chrome「允許」沒人按，按一次 X：真的結束而且更新裝上" (($null -ne $t) -and $got -eq $target) $(if ($t) { "$t 秒結束，之後版本 $got" } else { "按 X 後 30 秒程式還開著，版本仍是 $(Ver (AppDir))（更新沒裝上）" })
  KillAll; HangOff
}

# ===== 修之前（公開版）=====
QuitScenarios 'before' (Resolve-Path "dl\xuanpin-helper-setup-$Before.exe").Path $Before
UpdateScenario 'before' (Resolve-Path "dl\xuanpin-helper-setup-$BeforeUpd.exe").Path $BeforeUpd $Before { param($d) }
# ===== 修之後（這次的程式當場打包）=====
if ($AfterSetup) {
  QuitScenarios 'after' $AfterSetup $AfterVersion
  $feed = Start-Process node -ArgumentList 'tests\xuanpin\real-run-quit.cjs', 'feed-server', $FeedDir, '8765' -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'feed.log')
  UpdateScenario 'after' $AfterSetup $AfterVersion $FeedVersion {
    param($d)
    $f = Join-Path $d 'resources\app-update.yml'
    $cache = (Select-String -Path $f -Pattern '^updaterCacheDirName:.*' -ErrorAction SilentlyContinue).Line
    Set-Content -Path $f -Value @('provider: generic', 'url: http://127.0.0.1:8765/', $cache) -Encoding UTF8
    Log "更新來源改成本機：$((Get-Content $f) -join ' | ')"
  }
  Stop-Process -Id $feed.Id -Force -ErrorAction SilentlyContinue
}

$lines = @('# Windows「結束程式會不會卡住」真機實測', '', "修之前＝公開 $Before（更新測試：$BeforeUpd→$Before）；修之後＝草稿 release 裡的測試版 $AfterVersion（更新測試：$AfterVersion→$FeedVersion，本機更新來源）。", '')
foreach ($side in 'before', 'after') { $lines += "## $(if ($side -eq 'before') { '修之前' } else { '修之後' })"; foreach ($r in $results | Where-Object side -eq $side) { $lines += ("- {0} **{1}**：{2}" -f ($(if ($r.ok) { '✅' } else { '❌' }), $r.name, $r.detail)) }; $lines += '' }
Set-Content -Path (Join-Path $Out 'summary.md') -Value $lines -Encoding UTF8
$results | ConvertTo-Json | Set-Content (Join-Path $Out 'results.json') -Encoding UTF8
$bad = @($results | Where-Object { $_.side -eq 'after' -and -not $_.ok })
if (-not $AfterSetup) { exit 0 }
if ($bad.Count) { Log "修之後還有 $($bad.Count) 項不及格"; exit 1 } else { Log '修之後全部及格'; exit 0 }
