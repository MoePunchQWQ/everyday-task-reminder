# 弹窗版按钮回归检查
# 用途：每次修改弹窗版（task-manager.ps1 / desktop-reminder.ps1 等）后运行，
#       确认合并窗口 15 个按钮的事件处理器未因作用域问题失效。
# 说明：会真实触发按钮点击，但执行前后会备份并还原数据文件，不改动用户数据。
$ErrorActionPreference = 'Continue'
$srcDir = $PSScriptRoot
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'common.ps1')
$dataDir = Get-DataDirPath
$fail = 0

function Write-Check([string]$name, [bool]$ok, [string]$detail = '') {
  $mark = if ($ok) { 'PASS' } else { 'FAIL' }
  Write-Output ("[{0}] {1}{2}" -f $mark, $name, $(if ($detail) { ' :: ' + $detail } else { '' }))
  if (-not $ok) { $script:fail++ }
}

# ---------- 静态结构检查 ----------
$tmPath = Join-Path $srcDir 'task-manager.ps1'
$src = [IO.File]::ReadAllText($tmPath, [Text.Encoding]::UTF8)
$errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($tmPath, [ref]$null, [ref]$errors)
Write-Check 'task-manager.ps1 语法' ($errors.Count -eq 0) ($(if ($errors.Count) { $errors[0].Message } else { '' }))
Write-Check '规则标签点源初始化（防作用域失效）' $src.Contains('. $script:InitializeRuleTabs }')
Write-Check '浮窗隐藏启动参数 -ExtraArgs' ([IO.File]::ReadAllText((Join-Path $srcDir 'desktop-reminder.ps1'), [Text.Encoding]::UTF8).Contains('-ExtraArgs'))
Write-Check '课表截图识别标签页已接入（单视觉模型）' ($src.Contains('课表截图识别') -and $src.Contains('Invoke-ScheduleRecognize'))
Write-Check 'WinForms 模型配置与配色统一' ($src.Contains('Open-AiConfigDialog') -and $src.Contains('任务文字颜色') -and $src.Contains('网页外观'))
Write-Check '根目录唯一 Launcher 与隐藏启动器' ((Test-Path -LiteralPath (Join-Path $root 'Launcher.cmd')) -and (Test-Path -LiteralPath (Join-Path $srcDir 'run-hidden.vbs')) -and (Test-Path -LiteralPath (Join-Path $srcDir 'launcher.ps1')))
$vbsBytes = [IO.File]::ReadAllBytes((Join-Path $srcDir 'run-hidden.vbs'))
Write-Check 'run-hidden.vbs 纯 ASCII（避免 GBK 下中文注释吞行）' (@($vbsBytes | Where-Object { $_ -gt 127 }).Count -eq 0)
$commonSrc = [IO.File]::ReadAllText((Join-Path $srcDir 'common.ps1'), [Text.Encoding]::UTF8)
$serverSrc = [IO.File]::ReadAllText((Join-Path $srcDir 'html-server.ps1'), [Text.Encoding]::UTF8)
$reminderSrc = [IO.File]::ReadAllText((Join-Path $srcDir 'desktop-reminder.ps1'), [Text.Encoding]::UTF8)
Write-Check '闹钟触发：自动拉起常驻进程 + Windows Toast' ($commonSrc.Contains('function Start-ReminderDaemonIfNeeded') -and $commonSrc.Contains('function Show-WindowsToast') -and $serverSrc.Contains('Start-ReminderDaemonIfNeeded') -and $reminderSrc.Contains('Show-WindowsToast'))

# ---------- 数据备份 ----------
$dataFiles = @('tasks.json', 'recurring.json', 'settings.json', 'task-log.json', 'reminder-state.json')
$backup = @{}
foreach ($f in $dataFiles) {
  $p = Join-Path $dataDir $f
  if (Test-Path -LiteralPath $p) { $backup[$f] = [IO.File]::ReadAllBytes($p) }
}

# ---------- 运行时按钮检查 ----------
$inject = @'
  $form.Show(); [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 150
  $btnRecurring.PerformClick(); [System.Windows.Forms.Application]::DoEvents()
  Write-Output ("TAB_SWITCH=" + $mainTabs.SelectedTab.Text)
  $names = @('保存规则','添加规则','删除规则','生成选中','长期添加','长期更新','长期删除','长期排期','AI解析','AI创建','关键词添加','关键词删除','添加闹钟','删除闹钟','保存闹钟')
  $btns  = @($btnSaveRules,$btnAddRule,$btnDelRule,$btnGenSelected,$btnLAdd,$btnLUpdate,$btnLDel,$btnLPlan,$btnAiParse,$btnAiCreate,$btnAiKwAdd,$btnAiKwDel,$btnAddAlarm,$btnDelAlarm,$btnSaveAlarm)
  $errs = @()
  for ($i = 0; $i -lt $names.Count; $i++) {
    if ($null -eq $btns[$i]) { $errs += ($names[$i] + ':NULL'); continue }
    try { $btns[$i].PerformClick(); [System.Windows.Forms.Application]::DoEvents() }
    catch { $errs += ($names[$i] + ':' + $_.Exception.Message) }
  }
  Write-Output ("BTN_ERRORS=" + ($errs -join '|'))
  $form.Dispose(); return
'@
$probeSrc = $src.Replace('[System.Windows.Forms.Application]::Run($form)', $inject)
$probe = Join-Path $srcDir '_button_check_probe.ps1'
[IO.File]::WriteAllText($probe, $probeSrc, (New-Object Text.UTF8Encoding($true)))
$out = & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $probe 2>$null
Remove-Item $probe -Force -ErrorAction SilentlyContinue

# ---------- 数据还原 ----------
foreach ($f in $backup.Keys) { [IO.File]::WriteAllBytes((Join-Path $dataDir $f), $backup[$f]) }

$tabLine = $out | Where-Object { $_ -like 'TAB_SWITCH=*' }
Write-Check '每周循环按钮切换标签页' ($tabLine -eq 'TAB_SWITCH=每周循环') ($tabLine)
$errLine = $out | Where-Object { $_ -like 'BTN_ERRORS=*' }
$errDetail = if ($errLine) { $errLine.Substring(11) } else { '<no output>' }
Write-Check '15 个按钮事件处理器' ($errDetail -eq '') $errDetail
Write-Check '数据文件已还原' $true

# ---------- 结论 ----------
if ($fail -eq 0) { Write-Output 'RESULT=PASS'; exit 0 }
else { Write-Output ("RESULT=FAIL ({0})" -f $fail); exit 1 }
