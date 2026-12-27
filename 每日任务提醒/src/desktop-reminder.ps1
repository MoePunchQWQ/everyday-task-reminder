param(
  [switch]$DemoMorning,
  [switch]$DemoEvening,
  [switch]$PopupMorning
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

. (Join-Path $PSScriptRoot 'common.ps1')
$Root        = $script:AppRoot
$TasksFile   = Get-DataFile 'tasks.json'
$SettingsFile= Get-DataFile 'settings.json'
$StateFile   = Get-DataFile 'reminder-state.json'
$StopFlag    = Get-DataFile 'stop.flag'
$PollSeconds = 15
$AutoCloseMs = 30000
$HtmlPort = 8765

$RecurringLib = Join-Path $PSScriptRoot 'recurring-lib.ps1'
if (Test-Path $RecurringLib) { . $RecurringLib }

# 通用隐藏启动器：用 .NET ProcessStartInfo 直接拉起 PowerShell 脚本。
# UseShellExecute=$false + CreateNoWindow 可避免 Win11 下 -WindowStyle Hidden 失效弹出控制台；
# 同时绕开 Start-Process -ArgumentList 单字符串在 PS5.1 下的引号转义坑（跳转失败的根因）。
function Start-HiddenScript {
  param([string]$ScriptName, [string]$ExtraArgs = '')
  $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  if (-not (Test-Path $psExe)) { $psExe = 'powershell.exe' }
  $target = Join-Path $PSScriptRoot $ScriptName
  $argLine = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $target + '"'
  if ($ExtraArgs) { $argLine += ' ' + $ExtraArgs }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $psExe
  $psi.Arguments = $argLine
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
  $psi.WorkingDirectory = $Root
  [void][System.Diagnostics.Process]::Start($psi)
}

function Test-HtmlServer([int]$port) {
  $c = New-Object System.Net.Sockets.TcpClient
  try { $c.Connect('127.0.0.1', $port); return $true } catch { return $false } finally { $c.Dispose() }
}

if (-not ('DesktopReminder.NoActivateForm' -as [type])) {
  Add-Type @'
using System;
using System.Windows.Forms;
namespace DesktopReminder {
  public class NoActivateForm : Form {
    protected override bool ShowWithoutActivation { get { return true; } }
  }
}
'@ -ReferencedAssemblies 'System.Windows.Forms','System.Core','System'
}

function Get-Settings {
  $defaults = [pscustomobject]@{
    displayMode = 'html'; busyFactorA = 0.2; colorByImportance = $true; reminderEnabled = $true; alarms = @()
    importancePalette = [pscustomobject]@{ base = '#DE7A63'; family = 'cinnabar' }
  }
  if (Test-Path $SettingsFile) {
    try {
      $s = Get-Content -Raw -Encoding UTF8 $SettingsFile | ConvertFrom-Json
      if ($s.displayMode -in @('popup','html')) { $defaults.displayMode = [string]$s.displayMode }
      if ($null -ne $s.busyFactorA) { $defaults.busyFactorA = [double]$s.busyFactorA }
      if ($null -ne $s.colorByImportance) { $defaults.colorByImportance = [bool]$s.colorByImportance }
      if ($null -ne $s.reminderEnabled) { $defaults.reminderEnabled = [bool]$s.reminderEnabled }
      if ($s.alarms) { $defaults.alarms = @($s.alarms) }
      # 保留前端设置的色系（importancePalette），避免本脚本回写设置时丢失
      if ($null -ne $s.importancePalette -and [string]$s.importancePalette.base -match '^#[0-9a-fA-F]{6}$') {
        $pb = ([string]$s.importancePalette.base).ToUpper()
        $defaults.importancePalette.base = $pb
        $defaults.importancePalette.family = if ($s.importancePalette.family) { [string]$s.importancePalette.family } else { 'custom' }
      }
    } catch { }
  }
  return $defaults
}

function Set-Settings($settings) {
  $settings | ConvertTo-Json -Depth 8 | Out-File -FilePath $SettingsFile -Encoding UTF8
}

# 重要度文字色（统一在此定义，业务处不硬编码）
# 五档重要度同色系、按深浅递减（浅色弹窗单独适配的红褐色阶）：由深到浅依次对应
# 紧急重要 → 紧急不重要 → 不紧急重要 → 一般 → 不紧急不重要
$script:ImpShades = @(
  [System.Drawing.Color]::FromArgb(143, 51, 30),
  [System.Drawing.Color]::FromArgb(163, 68, 46),
  [System.Drawing.Color]::FromArgb(178, 84, 64),
  [System.Drawing.Color]::FromArgb(170, 98, 82),
  [System.Drawing.Color]::FromArgb(183, 145, 137)
)
function Get-PopupImportanceColor($label, [bool]$enabled) {
  $default = [System.Drawing.Color]::FromArgb(44, 44, 42)
  if (-not $enabled) { return $default }
  $name = [string]$label
  if ($name -eq '紧急重要') { return $script:ImpShades[0] }
  if ($name -eq '紧急不重要') { return $script:ImpShades[1] }
  if ($name -eq '不紧急重要') { return $script:ImpShades[2] }
  if ($name -eq '一般') { return $script:ImpShades[3] }
  if ($name -eq '不紧急不重要') { return $script:ImpShades[4] }
  # 未知标签按权重兜底
  $c = Get-ImportanceCoefficient $name
  if ($c -ge 1) { return $script:ImpShades[0] }
  if ($c -le 0.25) { return $script:ImpShades[4] }
  return $script:ImpShades[3]
}

function Get-State {
  if (Test-Path $StateFile) {
    try {
      $s = Get-Content -Raw -Encoding UTF8 $StateFile | ConvertFrom-Json
      if (-not $s.PSObject.Properties['lastScheduleDate']) { $s | Add-Member -NotePropertyName lastScheduleDate -NotePropertyValue '' }
      return $s
    } catch { }
  }
  return [pscustomobject]@{ lastMorningDate = ''; lastEveningDate = ''; lastScheduleDate = '' }
}

function Save-State($s) {
  $s | ConvertTo-Json -Compress | Out-File -FilePath $StateFile -Encoding UTF8
}

# 排序键：按开始时间先后；空时间排最后；长期任务排期生成的全天任务固定排末尾。
function Get-StartKey($task) {
  if ($task.allDay -or [string]$task.start -eq '全天') { return 'ZZZZ' }
  $s = [string]$task.start
  if ([string]::IsNullOrWhiteSpace($s)) { return '99:99' }
  $s = $s.Replace('：', ':')
  $m = [regex]::Match($s, '^\s*(\d{1,2}):(\d{1,2})')
  if ($m.Success) { return ('{0:00}:{1:00}' -f [int]$m.Groups[1].Value, [int]$m.Groups[2].Value) }
  return $s
}

function Sort-TaskList($tasks) {
  return @($tasks | Sort-Object -Property @{ Expression = { Get-StartKey $_ }; Ascending = $true })
}

function Get-DayTasks($dateStr) {
  if (-not (Test-Path $TasksFile)) { return @() }
  try {
    $data = Get-Content -Raw -Encoding UTF8 $TasksFile | ConvertFrom-Json
    $day  = @($data.days) | Where-Object { $_.date -eq $dateStr } | Select-Object -First 1
    if ($day -and $day.tasks) { return @(Sort-TaskList @($day.tasks)) }
  } catch { }
  return @()
}

function Show-Popup {
  param([string]$Title, [array]$Tasks, [string]$Prompt, [switch]$ShowOpenButton, [switch]$Evening, [string]$TargetDate)

  $cfg = Get-Settings
  $useColor = [bool]$cfg.colorByImportance
  # 弹窗尺寸为内置固定值，不再由设置项修改
  $width   = 430
  $headerH = 44
  $footerH = 52
  $rowH    = 26
  $padding = 16
  $minH    = 180
  $maxH    = 560

  $taskList = @($Tasks)
  $promptH = if ($Prompt) { 24 } else { 0 }
  $headerRowH = 24
  $bodyH = $padding * 2 + $promptH + $headerRowH + $rowH * [Math]::Max(1, $taskList.Count)
  $bodyH = [Math]::Min($maxH - $headerH - $footerH, [Math]::Max($minH - $headerH - $footerH, $bodyH))
  $height = $headerH + $bodyH + $footerH

  $form = New-Object DesktopReminder.NoActivateForm
  $form.Text = $Title
  $form.FormBorderStyle = 'None'
  $form.TopMost = $true
  $form.ShowInTaskbar = $false
  $form.StartPosition = 'Manual'
  $form.BackColor = [System.Drawing.Color]::White
  # 固定不缩放 + 整数字号，避免高 DPI 下 WinForms 字体拉伸变形
  $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
  $form.Size = New-Object System.Drawing.Size($width, $height)

  $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $form.Location = New-Object System.Drawing.Point(($wa.Right - $width - 12), ($wa.Bottom - $height - 12))

  $headerBg    = if ($Evening) { [System.Drawing.Color]::FromArgb(250, 238, 218) } else { [System.Drawing.Color]::FromArgb(230, 241, 251) }
  $headerLine  = if ($Evening) { [System.Drawing.Color]::FromArgb(250, 199, 117) } else { [System.Drawing.Color]::FromArgb(181, 212, 244) }
  $titleColor  = if ($Evening) { [System.Drawing.Color]::FromArgb(99, 56, 6) } else { [System.Drawing.Color]::FromArgb(12, 68, 124) }
  $mutedColor  = [System.Drawing.Color]::FromArgb(95, 94, 90)
  $textColor   = [System.Drawing.Color]::FromArgb(44, 44, 42)
  $borderColor = [System.Drawing.Color]::FromArgb(214, 214, 214)
  $divider     = [System.Drawing.Color]::FromArgb(230, 230, 230)
  $blueBg      = [System.Drawing.Color]::FromArgb(230, 241, 251)
  $blueBorder  = [System.Drawing.Color]::FromArgb(133, 183, 235)

  $radius = 14
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $path.AddArc(0, 0, $radius, $radius, 180, 90)
  $path.AddArc(($width - $radius), 0, $radius, $radius, 270, 90)
  $path.AddArc(($width - $radius), ($height - $radius), $radius, $radius, 0, 90)
  $path.AddArc(0, ($height - $radius), $radius, $radius, 90, 90)
  $path.CloseFigure()
  $form.Region = New-Object System.Drawing.Region($path)
  $script:popupPath = $path
  $script:popupPen = New-Object System.Drawing.Pen($borderColor, 1)
  $form.Add_Paint({ param($s, $e) $e.Graphics.DrawPath($script:popupPen, $script:popupPath) })

  $header = New-Object System.Windows.Forms.Panel
  $header.Dock = 'Top'; $header.Height = $headerH; $header.BackColor = $headerBg
  $form.Controls.Add($header)
  $headerRule = New-Object System.Windows.Forms.Label
  $headerRule.Dock = 'Bottom'; $headerRule.Height = 1; $headerRule.BackColor = $headerLine
  $header.Controls.Add($headerRule)
  $lblTitle = New-Object System.Windows.Forms.Label
  $lblTitle.Text = $Title; $lblTitle.Dock = 'Fill'; $lblTitle.TextAlign = 'MiddleLeft'
  $lblTitle.Padding = New-Object System.Windows.Forms.Padding($padding, 0, 8, 0)
  $lblTitle.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 11, [System.Drawing.FontStyle]::Bold)
  $lblTitle.ForeColor = $titleColor; $lblTitle.AutoEllipsis = $true
  $header.Controls.Add($lblTitle)

  $bodyPanel = New-Object System.Windows.Forms.Panel
  $bodyPanel.Dock = 'Fill'; $bodyPanel.BackColor = [System.Drawing.Color]::White
  $form.Controls.Add($bodyPanel)

  $innerW = $width - $padding * 2
  $colContent = [int]($innerW * 0.52)
  $colStart   = [int]($innerW * 0.24)
  $colEnd     = $innerW - $colContent - $colStart
  $xContent = $padding
  $xStart   = $xContent + $colContent
  $xEnd     = $xStart + $colStart

  $y = $padding
  if ($Prompt) {
    $lblPrompt = New-Object System.Windows.Forms.Label
    $lblPrompt.Text = $Prompt
    $lblPrompt.Location = New-Object System.Drawing.Point($padding, $y)
    $lblPrompt.Size = New-Object System.Drawing.Size($innerW, $promptH)
    $lblPrompt.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
    $lblPrompt.ForeColor = $mutedColor
    $lblPrompt.TextAlign = 'MiddleLeft'
    $lblPrompt.AutoEllipsis = $true
    $bodyPanel.Controls.Add($lblPrompt)
    $y += $promptH
  }

  $headerStrip = New-Object System.Windows.Forms.Panel
  $headerStrip.Location = New-Object System.Drawing.Point($padding, $y)
  $headerStrip.Size = New-Object System.Drawing.Size($innerW, $headerRowH)
  $headerStrip.BackColor = [System.Drawing.Color]::FromArgb(250, 251, 252)
  $bodyPanel.Controls.Add($headerStrip)
  foreach ($h in @(@{ x=$xContent; w=$colContent; t='内容' }, @{ x=$xStart; w=$colStart; t='开始时间' }, @{ x=$xEnd; w=$colEnd; t='结束时间' })) {
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = $h.t
    $lbl.Location = New-Object System.Drawing.Point($h.x, $y)
    $lbl.Size = New-Object System.Drawing.Size($h.w, $headerRowH)
    $lbl.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9, [System.Drawing.FontStyle]::Bold)
    $lbl.ForeColor = $titleColor
    $lbl.TextAlign = 'MiddleLeft'
    $bodyPanel.Controls.Add($lbl)
    $hdrRule = New-Object System.Windows.Forms.Label
    $hdrRule.Location = New-Object System.Drawing.Point($h.x, ($y + $headerRowH - 1))
    $hdrRule.Size = New-Object System.Drawing.Size($h.w, 1)
    $hdrRule.BackColor = $divider
    $bodyPanel.Controls.Add($hdrRule)
  }
  $y += $headerRowH

  $maxRows = [Math]::Max(1, [Math]::Floor(($bodyH - $padding * 2 - $promptH - $headerRowH) / $rowH))
  $shown = @($taskList | Select-Object -First $maxRows)
  $hiddenCount = [Math]::Max(0, $taskList.Count - $maxRows)
  $rowsToShow = @($shown)
  if ($hiddenCount -gt 0) { $rowsToShow += [pscustomobject]@{ content = "另有 $hiddenCount 条任务未显示"; start = ''; end = ''; done = $false } }

  foreach ($t in $rowsToShow) {
    $isAllDay = [bool]$t.allDay
    $contentText = [string]$t.content
    if ($t.importance -and $t.importance -ne '一般') { $contentText += ' [' + [string]$t.importance + ']' }
    $vals = @(
      @{ x=$xContent; w=$colContent; v=$contentText },
      @{ x=$xStart;   w=$colStart;   v=$(if ($isAllDay) { '全天' } else { [string]$t.start }) },
      @{ x=$xEnd;     w=$colEnd;     v=$(if ($isAllDay) { '—' } else { [string]$t.end }) }
    )
    foreach ($c in $vals) {
      $lbl = New-Object System.Windows.Forms.Label
      $lbl.Text = $c.v
      $lbl.Location = New-Object System.Drawing.Point($c.x, $y)
      $lbl.Size = New-Object System.Drawing.Size($c.w, $rowH)
      $lbl.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
      if ($t.done) { $lbl.ForeColor = $mutedColor }
      elseif ($c.x -eq $xContent) { $lbl.ForeColor = Get-PopupImportanceColor ([string]$t.importance) $useColor }
      else { $lbl.ForeColor = $textColor }
      $lbl.TextAlign = 'MiddleLeft'
      $lbl.AutoEllipsis = $true
      $bodyPanel.Controls.Add($lbl)
    }
    $y += $rowH
  }

  $footer = New-Object System.Windows.Forms.Panel
  $footer.Dock = 'Bottom'; $footer.Height = $footerH; $footer.BackColor = [System.Drawing.Color]::White
  $form.Controls.Add($footer)
  $footerRule = New-Object System.Windows.Forms.Label
  $footerRule.Dock = 'Top'; $footerRule.Height = 1; $footerRule.BackColor = $divider
  $footer.Controls.Add($footerRule)

  # 底部按 HTML 版顺序排列：填写任务(primary) / 设置 / 任务日志 / 关闭，右对齐
  $btnClose = New-Object System.Windows.Forms.Button
  $btnClose.Text = '关闭'
  $btnClose.Size = New-Object System.Drawing.Size(66, 30)
  $btnClose.FlatStyle = 'Flat'; $btnClose.FlatAppearance.BorderSize = 1
  $btnClose.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 205, 205)
  $btnClose.BackColor = [System.Drawing.Color]::White
  $btnClose.ForeColor = [System.Drawing.Color]::FromArgb(68, 68, 68)
  $btnClose.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $btnClose.Add_Click({ $script:popupForm.Close() })
  $footer.Controls.Add($btnClose)

  $btnLog = New-Object System.Windows.Forms.Button
  $btnLog.Text = '任务日志'
  $btnLog.Size = New-Object System.Drawing.Size(78, 30)
  $btnLog.FlatStyle = 'Flat'; $btnLog.FlatAppearance.BorderSize = 1
  $btnLog.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 205, 205)
  $btnLog.BackColor = [System.Drawing.Color]::White
  $btnLog.ForeColor = [System.Drawing.Color]::FromArgb(68, 68, 68)
  $btnLog.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $btnLog.Add_Click({
    Start-HiddenScript -ScriptName 'task-manager.ps1' -ExtraArgs '-OpenLog'
    $script:popupForm.Close()
  })
  $footer.Controls.Add($btnLog)

  $btnSetup = New-Object System.Windows.Forms.Button
  $btnSetup.Text = '设置'
  $btnSetup.Size = New-Object System.Drawing.Size(60, 30)
  $btnSetup.FlatStyle = 'Flat'; $btnSetup.FlatAppearance.BorderSize = 1
  $btnSetup.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 205, 205)
  $btnSetup.BackColor = [System.Drawing.Color]::White
  $btnSetup.ForeColor = [System.Drawing.Color]::FromArgb(68, 68, 68)
  $btnSetup.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $btnSetup.Add_Click({
    Start-HiddenScript -ScriptName 'task-manager.ps1' -ExtraArgs '-OpenSettings'
    $script:popupForm.Close()
  })
  $footer.Controls.Add($btnSetup)

  if ($ShowOpenButton) {
    $btnOpen = New-Object System.Windows.Forms.Button
    $btnOpen.Text = '填写任务'
    $btnOpen.Size = New-Object System.Drawing.Size(90, 30)
    $btnOpen.FlatStyle = 'Flat'; $btnOpen.FlatAppearance.BorderSize = 1
    $btnOpen.FlatAppearance.BorderColor = $blueBorder
    $btnOpen.BackColor = $blueBg; $btnOpen.ForeColor = $titleColor
    $btnOpen.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9, [System.Drawing.FontStyle]::Bold)
    $btnOpen.Add_Click({
      $dateArg = if ($script:PopupTargetDate) { '-Date ' + $script:PopupTargetDate } else { '' }
      # 用 ProcessStartInfo 隐藏启动，参数用独立字符串拼接，避免 wscript/ArgumentList 引号转义导致跳转失败
      Start-HiddenScript -ScriptName 'task-manager.ps1' -ExtraArgs $dateArg
      $script:popupForm.Close()
    })
    $footer.Controls.Add($btnOpen)
  }

  # 依次右对齐：关闭 → 任务日志 → 设置 → 填写任务
  $cursorX = $width - 12
  foreach ($b in @($btnClose, $btnLog, $btnSetup)) {
    $cursorX -= $b.Width
    $b.Location = New-Object System.Drawing.Point($cursorX, 11)
    $cursorX -= 8
  }
  if ($ShowOpenButton) {
    $cursorX -= $btnOpen.Width
    $btnOpen.Location = New-Object System.Drawing.Point($cursorX, 11)
  }

  $timer = New-Object System.Windows.Forms.Timer
  $timer.Interval = $script:AutoCloseMs
  $timer.Add_Tick({ $script:popupForm.Close() })
  $form.Add_Shown({ $timer.Start() })
  $script:popupTimer = $timer
  $script:popupForm = $form
  $script:PopupTargetDate = $TargetDate

  # 统一使用 GDI 兼容文本渲染，避免圆角区域+高 DPI 下文字边缘变形
  function Set-CompatibleTextRendering($parent) {
    foreach ($ctl in $parent.Controls) {
      if ($ctl -is [System.Windows.Forms.Label] -or $ctl -is [System.Windows.Forms.Button]) {
        try { $ctl.UseCompatibleTextRendering = $true } catch { }
      }
      if ($ctl.Controls.Count -gt 0) { Set-CompatibleTextRendering $ctl }
    }
  }
  Set-CompatibleTextRendering $form

  [System.Windows.Forms.Application]::Run($form)
  $timer.Stop()
  $script:popupTimer = $null; $script:popupForm = $null
  $script:popupPath = $null; $script:popupPen = $null
  $script:PopupTargetDate = $null
}

function Show-HtmlReminder {
  param([string]$Title, [array]$Tasks, [string]$Prompt, [switch]$ShowOpenButton, [switch]$Evening, [string]$TargetDate)

  # HTML 模式统一走本地服务 + 单页应用，确保页面间按钮可正常跳转
  # 任一步失败（服务起不来、浏览器打不开）都回退弹窗，保证开机提醒看得见
  $dateArg = if ($TargetDate) { $TargetDate } else { (Get-Date).ToString('yyyy-MM-dd') }
  $ok = $true
  try {
    if (-not (Test-HtmlServer $HtmlPort)) {
      # 经 ProcessStartInfo 隐藏启动服务（同跳转修复）；服务空闲后自动退出，不残留控制台
      Start-HiddenScript -ScriptName 'html-server.ps1' -ExtraArgs ('-Port ' + $HtmlPort)
      $ok = $false
      for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 300
        if (Test-HtmlServer $HtmlPort) { $ok = $true; break }
      }
    }
    if ($ok) {
      $hash = '#/reminder?date=' + [uri]::EscapeDataString($dateArg) + '&title=' + [uri]::EscapeDataString($Title)
      if ($Prompt) { $hash += '&prompt=' + [uri]::EscapeDataString($Prompt) }
      if ($Evening) { $hash += '&evening=1' }
      if ($ShowOpenButton) { $hash += '&fill=1' }
      Start-Process -FilePath ("http://127.0.0.1:$HtmlPort/$hash")
      return
    }
  } catch {
    $ok = $false
  }
  Show-Popup @PSBoundParameters
}

function Invoke-Reminder {
  param([string]$Title, [array]$Tasks, [string]$Prompt, [switch]$ShowOpenButton, [switch]$Evening, [string]$TargetDate)
  $cfg = Get-Settings
  if ($cfg.displayMode -eq 'html') { Show-HtmlReminder @PSBoundParameters }
  else { Show-Popup @PSBoundParameters }
}

function Invoke-Morning {
  $today = (Get-Date).ToString('yyyy-MM-dd')
  # 先落盘去重标记：即使提醒抛异常也不会每 15 秒重复触发
  $s = Get-State; $s.lastMorningDate = $today; Save-State $s
  $tasks = Get-DayTasks $today
  Invoke-Reminder -Title "今日任务 · $today" -Tasks $tasks -ShowOpenButton -TargetDate $today
}

function Invoke-Evening {
  $today    = (Get-Date).ToString('yyyy-MM-dd')
  $tomorrow = (Get-Date).AddDays(1).ToString('yyyy-MM-dd')
  $s = Get-State; $s.lastEveningDate = $today; Save-State $s
  $tasks    = Get-DayTasks $tomorrow
  Invoke-Reminder -Title '明日任务待填写 · 23:00' -Tasks $tasks -Prompt "请在任务页面填写 $tomorrow 的任务。" -ShowOpenButton -Evening -TargetDate $tomorrow
}

if ($PopupMorning) {
  $today = (Get-Date).ToString('yyyy-MM-dd')
  try { [void](Invoke-WeeklyMaterializeWeek -DateStr $today) } catch { }
  try { [void](Invoke-LongTermSchedule -A ([double](Get-Settings).busyFactorA)) } catch { }
  Invoke-Reminder -Title "今日任务 · $today" -Tasks (Get-DayTasks $today) -ShowOpenButton -TargetDate $today
  exit
}

if ($DemoMorning) {
  $today = (Get-Date).ToString('yyyy-MM-dd')
  try { [void](Invoke-WeeklyMaterializeWeek -DateStr $today) } catch { }
  try { [void](Invoke-LongTermSchedule -A ([double](Get-Settings).busyFactorA)) } catch { }
  Invoke-Reminder -Title "今日任务 · $today（演示）" -Tasks (Get-DayTasks $today) -ShowOpenButton -TargetDate $today
  exit
}

if ($DemoEvening) {
  $tomorrow = (Get-Date).AddDays(1).ToString('yyyy-MM-dd')
  Invoke-Reminder -Title '明日任务待填写 · 23:00（演示）' -Tasks (Get-DayTasks $tomorrow) -Prompt "请在任务页面填写 $tomorrow 的任务。" -ShowOpenButton -Evening -TargetDate $tomorrow
  exit
}

function Invoke-Alarms($settings) {
  $now   = Get-Date
  $today = $now.ToString('yyyy-MM-dd')
  $changed = $false
  foreach ($a in @($settings.alarms)) {
    if (-not $a.enabled) { continue }
    foreach ($p in @('lastFiredDate','deadline','value','type')) {
      if (-not $a.PSObject.Properties[$p]) { $a | Add-Member -NotePropertyName $p -NotePropertyValue '' }
    }
    $fire = $false
    if ($a.type -eq 'countdown') {
      if ($a.deadline -and ([datetime]::Parse([string]$a.deadline) -le $now) -and (-not $a.lastFiredDate)) {
        $fire = $true
        $a.lastFiredDate = $now.ToString('yyyy-MM-dd HH:mm:ss')
        $a.enabled = $false
        $changed = $true
      }
    } elseif ($a.type -eq 'scheduled') {
      if ($a.value -and ($now.ToString('HH:mm') -ge [string]$a.value) -and ($a.lastFiredDate -ne $today)) {
        $fire = $true
        $a.lastFiredDate = $today
        $changed = $true
      }
    }
    if ($fire) {
      $title = if ($a.type -eq 'countdown') { "定时提醒 · 倒计时 $($a.value) 分钟" } else { "定时提醒 · $($a.value)" }
      Invoke-Reminder -Title $title -Tasks (Get-DayTasks $today) -ShowOpenButton -TargetDate $today
    }
  }
  if ($changed) { Set-Settings $settings }
}

$mutex = New-Object System.Threading.Mutex($false, 'Local\DesktopReminder')
if (-not $mutex.WaitOne(0)) { exit }

$ErrorLog = Join-Path $script:DataDir 'reminder-error.log'
while ($true) {
  if (Test-Path $StopFlag) { break }
  $now   = Get-Date
  $today = $now.ToString('yyyy-MM-dd')
  try {
    # 每周循环任务：在当天首次提醒前按星期生成（幂等，重复轮询不会重复添加）
    try { [void](Invoke-WeeklyMaterializeWeek -DateStr $today) } catch { }
    $state = Get-State
    $settings = Get-Settings
    # 长期任务排期：每天首次轮询时执行一次（规则内按 scheduleKey 幂等去重）
    if ([string]$state.lastScheduleDate -ne $today) {
      try { [void](Invoke-LongTermSchedule -A ([double]$settings.busyFactorA)) } catch { }
      $state.lastScheduleDate = $today
      Save-State $state
    }
    # 「开启提醒」总开关：关闭后不弹任何自动提醒（早/晚/闹钟），
    # 但循环任务生成与长期排期照常执行，保证数据不断档；重新开启后当天未提醒的会自动补发。
    if ($settings.reminderEnabled) {
      # 闹钟异常不得影响早/晚提醒
      if (@($settings.alarms).Count -gt 0) { try { Invoke-Alarms $settings } catch { } }
      if ($now.Hour -eq 23 -and $state.lastEveningDate -ne $today) { Invoke-Evening; continue }
      if ($state.lastMorningDate -ne $today) { Invoke-Morning; continue }
    }
  } catch {
    # 单次提醒失败不得终止常驻进程：写诊断日志后继续轮询
    try {
      $line = '{0} {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $_.Exception.Message
      Add-Content -LiteralPath $ErrorLog -Value $line -Encoding UTF8
    } catch { }
  }
  Start-Sleep -Seconds $PollSeconds
}
