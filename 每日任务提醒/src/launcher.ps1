param([switch]$SelfTest)

# 每日任务提醒 · 唯一启动器（WinForms 菜单）
# 功能：一键唤醒网页版（必要时隐藏启动本地服务并等待就绪）、打开桌面任务管理、
#       演示提醒、重新运行首次设置。根目录只需保留 Launcher.cmd 一个入口。
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $PSScriptRoot 'common.ps1')

if ($SelfTest) {
  Write-Output 'self_test=ok'
  exit 0
}

$script:Port = 8765
$fontBase = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$fontBold = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)

$form = New-Object System.Windows.Forms.Form
$form.Text = '每日任务提醒 · 启动器'
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $true
$form.ClientSize = New-Object System.Drawing.Size(500, 460)
$form.BackColor = [System.Drawing.Color]::FromArgb(248, 247, 243)
$form.Font = $fontBase

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = '每日任务提醒'
$lblTitle.Location = New-Object System.Drawing.Point(26, 20)
$lblTitle.AutoSize = $true
$lblTitle.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 17, [System.Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = [System.Drawing.Color]::FromArgb(12, 68, 124)
$form.Controls.Add($lblTitle)

$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text = '一个入口：网页版 / 桌面任务管理 / 提醒演示 / 首次设置'
$lblSub.Location = New-Object System.Drawing.Point(28, 62)
$lblSub.AutoSize = $true
$lblSub.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$lblSub.ForeColor = [System.Drawing.Color]::FromArgb(95, 94, 90)
$form.Controls.Add($lblSub)

$btnWeb = New-Object System.Windows.Forms.Button
$btnWeb.Text = '打开网页版（推荐）'
$btnWeb.Location = New-Object System.Drawing.Point(28, 96)
$btnWeb.Size = New-Object System.Drawing.Size(444, 56)
$btnWeb.FlatStyle = 'Flat'; $btnWeb.FlatAppearance.BorderSize = 0
$btnWeb.BackColor = [System.Drawing.Color]::FromArgb(12, 68, 124)
$btnWeb.ForeColor = [System.Drawing.Color]::White
$btnWeb.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 12, [System.Drawing.FontStyle]::Bold)
$btnWeb.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnWeb)

$lblWebHint = New-Object System.Windows.Forms.Label
$lblWebHint.Text = '自动检查并在后台启动本地服务（127.0.0.1:8765），就绪后立即打开浏览器；已启动时秒开。'
$lblWebHint.Location = New-Object System.Drawing.Point(30, 158)
$lblWebHint.Size = New-Object System.Drawing.Size(444, 22)
$lblWebHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$lblWebHint.ForeColor = [System.Drawing.Color]::FromArgb(95, 94, 90)
$form.Controls.Add($lblWebHint)

function New-LauncherBtn([string]$text, [int]$x, [int]$y, [int]$w, [int]$h, [string]$tip = '') {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text
  $b.Location = New-Object System.Drawing.Point($x, $y)
  $b.Size = New-Object System.Drawing.Size($w, $h)
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 1
  $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(209, 207, 201)
  $b.BackColor = [System.Drawing.Color]::White
  $b.ForeColor = [System.Drawing.Color]::FromArgb(58, 55, 49)
  $b.Font = $fontBase
  $b.Cursor = [System.Windows.Forms.Cursors]::Hand
  if ($tip) {
    $tt = New-Object System.Windows.Forms.ToolTip
    $tt.SetToolTip($b, $tip)
  }
  return $b
}

$btnTasks = New-LauncherBtn '任务管理（桌面窗口）' 28 198 216 44 '打开 WinForms 桌面任务管理窗口'
$btnDemo = New-LauncherBtn '演示提醒' 260 198 212 44 '选择早间 / 晚间提醒演示'
$btnMorning = New-LauncherBtn '今日提醒预览' 28 252 216 44 '按当前设置预览一次今日任务提醒（不写入正式提醒状态）'
$btnSetup = New-LauncherBtn '首次设置 / 修复快捷方式' 260 252 212 44 '重新运行向导：创建桌面快捷方式、开机自启、打开使用指引'
$form.Controls.AddRange(@($btnTasks, $btnDemo, $btnMorning, $btnSetup))

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Location = New-Object System.Drawing.Point(28, 314)
$lblStatus.Size = New-Object System.Drawing.Size(444, 66)
$lblStatus.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$lblStatus.ForeColor = [System.Drawing.Color]::FromArgb(95, 94, 90)
$lblStatus.BorderStyle = 'FixedSingle'
$lblStatus.BackColor = [System.Drawing.Color]::White
$lblStatus.TextAlign = 'MiddleLeft'
$lblStatus.Padding = New-Object System.Windows.Forms.Padding(10, 6, 10, 6)
$form.Controls.Add($lblStatus)

$btnClose = New-LauncherBtn '关闭' 372 396 100 34
$form.Controls.Add($btnClose)

function Update-LauncherStatus {
  try {
    $web = if (Test-LocalPort $script:Port) { "运行中  http://127.0.0.1:$($script:Port)/" } else { '未启动（点击「打开网页版」会自动启动）' }
    $daemon = if (Test-TaskReminderProcess 'desktop-reminder\.ps1') { '运行中' } else { '未运行（开机自启或首次设置后可常驻）' }
    $lblStatus.Text = "网页服务：$web`r`n后台提醒：$daemon`r`n数据目录：$(Get-DataDirPath)"
  } catch {
    $lblStatus.Text = '状态读取失败：' + $_.Exception.Message
  }
}

function Set-LauncherBusy([bool]$busy, [string]$message = '') {
  $btnWeb.Enabled = -not $busy
  $btnTasks.Enabled = -not $busy
  $btnDemo.Enabled = -not $busy
  $btnMorning.Enabled = -not $busy
  $btnSetup.Enabled = -not $busy
  if ($message) { $lblStatus.Text = $message }
  $form.Cursor = if ($busy) { [System.Windows.Forms.Cursors]::WaitCursor } else { [System.Windows.Forms.Cursors]::Default }
  [System.Windows.Forms.Application]::DoEvents()
}

$btnWeb.Add_Click({
  try {
    Set-LauncherBusy $true '正在检查本地网页服务，必要时在后台启动，请稍候…'
    Open-TaskReminderWeb -Port $script:Port -Hash '#/reminder'
    $lblStatus.Text = "已打开网页版：http://127.0.0.1:$($script:Port)/`r`n（若浏览器未自动弹出，请手动访问该地址）"
  } catch {
    [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '打开网页版失败', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
    Update-LauncherStatus
  } finally {
    Set-LauncherBusy $false
    Update-LauncherStatus
  }
})

$btnTasks.Add_Click({
  try {
    Start-HiddenPowerShellScript -ScriptPath (Join-Path $PSScriptRoot 'task-manager.ps1') -WorkingDirectory $script:AppRoot
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '打开任务管理失败') }
})

$btnDemo.Add_Click({
  try {
    Start-HiddenPowerShellScript -ScriptPath (Join-Path $PSScriptRoot 'demo.ps1') -WorkingDirectory $script:AppRoot
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '打开演示失败') }
})

$btnMorning.Add_Click({
  try {
    Start-HiddenPowerShellScript -ScriptPath (Join-Path $PSScriptRoot 'desktop-reminder.ps1') -ExtraArgs '-DemoMorning' -WorkingDirectory $script:AppRoot
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '打开今日提醒预览失败') }
})

$btnSetup.Add_Click({
  try {
    Start-HiddenPowerShellScript -ScriptPath (Join-Path $PSScriptRoot 'setup-wizard.ps1') -ExtraArgs '-Reset' -WorkingDirectory $script:AppRoot
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '打开设置向导失败') }
})

$btnClose.Add_Click({ $form.Close() })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 3000
$timer.Add_Tick({ Update-LauncherStatus })
$form.Add_Shown({ Update-LauncherStatus; $timer.Start() })
$form.Add_FormClosed({ $timer.Stop(); $timer.Dispose() })
[void]$form.ShowDialog()
