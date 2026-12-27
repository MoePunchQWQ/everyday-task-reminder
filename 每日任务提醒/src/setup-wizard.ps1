param([switch]$Check, [switch]$Reset)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

. (Join-Path $PSScriptRoot 'common.ps1')
$Root = $script:AppRoot
$Flag = Join-Path (Get-DataDirPath) '.setup-done'
$Ws = New-Object -ComObject WScript.Shell
$Desktop = [Environment]::GetFolderPath('Desktop')
$Startup = [Environment]::GetFolderPath('Startup')
$Wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'

function Test-Done { return (Test-Path -LiteralPath $Flag) }
function Mark-Done { [IO.File]::WriteAllText($Flag, (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), (New-Object System.Text.UTF8Encoding($false))) }
function New-Lnk([string]$Path,[string]$Vbs,[string]$Extra,[string]$Desc) {
  $lnk = $Ws.CreateShortcut($Path)
  $lnk.TargetPath = $Wscript
  $lnk.Arguments = '"' + (Join-Path $Root $Vbs) + '"' + $Extra
  $lnk.WorkingDirectory = $Root
  $lnk.Description = $Desc
  $lnk.IconLocation = (Join-Path $env:SystemRoot 'System32\shell32.dll') + ',16769'
  $lnk.Save()
}

if ($Check) { "setup_done=$(Test-Done)"; exit }
if ($Reset) { if (Test-Path $Flag) { Remove-Item $Flag -Force }; "reset=True"; exit }
if (Test-Done) { exit }

$ans = @{ shortcut=$false; autostart=$false; guide=$false }
$form = New-Object System.Windows.Forms.Form
$form.Text = '每日任务提醒 · 首次运行设置'
$form.StartPosition = 'CenterScreen'
$form.Size = New-Object System.Drawing.Size(560, 440)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.BackColor = [System.Drawing.Color]::FromArgb(250,250,250)
$font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$title = New-Object System.Windows.Forms.Label
$title.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 14, [System.Drawing.FontStyle]::Bold)
$title.ForeColor = [System.Drawing.Color]::FromArgb(12,68,124)
$title.Location = New-Object System.Drawing.Point(24, 18)
$title.Size = New-Object System.Drawing.Size(500, 28)
$form.Controls.Add($title)

$body = New-Object System.Windows.Forms.Label
$body.Font = $font
$body.Location = New-Object System.Drawing.Point(24, 56)
$body.Size = New-Object System.Drawing.Size(500, 160)
$form.Controls.Add($body)

$panel = New-Object System.Windows.Forms.Panel
$panel.Location = New-Object System.Drawing.Point(24, 230)
$panel.Size = New-Object System.Drawing.Size(500, 110)
$form.Controls.Add($panel)

$btnNext = New-Object System.Windows.Forms.Button
$btnNext.Text = '下一步'
$btnNext.Font = $font
$btnNext.Location = New-Object System.Drawing.Point(380, 360)
$btnNext.Size = New-Object System.Drawing.Size(144, 36)
$form.Controls.Add($btnNext)

$step = 0
function Clear-Panel { $panel.Controls.Clear() }
function Add-Choice([string]$text,[string]$desc,[bool]$yes,[scriptblock]$act) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text + [Environment]::NewLine + $desc
  $b.Font = $font
  $b.Location = New-Object System.Drawing.Point(0, $(if($yes){0}else{56}))
  $b.Size = New-Object System.Drawing.Size(240, 50)
  $b.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
  if ($yes) { $b.BackColor = [System.Drawing.Color]::FromArgb(230,241,251) }
  $b.Tag = $act
  # 事件处理器内无法直接访问 Add-Choice 的局部参数，改为从按钮 Tag 取回动作再执行
  $b.Add_Click({ param($s, $e); if ($s -and $s.Tag -is [scriptblock]) { & $s.Tag } })
  $panel.Controls.Add($b)
}
function Render {
  Clear-Panel
  $btnNext.Enabled = $true
  $btnNext.Text = '下一步'
  if ($step -eq 0) {
    $title.Text = '欢迎使用每日任务提醒'
    $body.Text = '接下来将申请 2 项系统权限，用于实现「桌面入口」与「开机自动提醒」。' + [Environment]::NewLine + [Environment]::NewLine +
      '两项均可拒绝，不影响程序核心功能；选择会记住，之后不再询问。'
    $btnNext.Text = '开始设置'
  } elseif ($step -eq 1) {
    $title.Text = '① 是否创建桌面快捷方式？'
    $body.Text = '在桌面创建「任务管理」与「早间提醒」两个入口，方便随时打开。' + [Environment]::NewLine + [Environment]::NewLine +
      '当前状态：' + $(if (Test-Path (Join-Path $Desktop '任务管理.lnk')) { '已存在' } else { '未创建' })
    Add-Choice '是，创建' '推荐 · 桌面双击即可打开' $true { $script:ans.shortcut = $true; $script:step = 2; Render }
    Add-Choice '否，不创建' '之后可用文件夹内 .cmd 入口' $false { $script:ans.shortcut = $false; $script:step = 2; Render }
    $btnNext.Enabled = $false
  } elseif ($step -eq 2) {
    $title.Text = '② 是否设置开机自启动？'
    $body.Text = '在启动目录创建快捷方式，实现「每日首次开机自动弹窗提醒」。' + [Environment]::NewLine + [Environment]::NewLine +
      '不创建 Windows 计划任务，仅使用用户启动目录快捷方式。'
    Add-Choice '是，设置自启' '推荐 · 开机自动提醒' $true { $script:ans.autostart = $true; $script:step = 3; Render }
    Add-Choice '否，不设置' '之后可手动运行或设置中开启' $false { $script:ans.autostart = $false; $script:step = 3; Render }
    $btnNext.Enabled = $false
  } elseif ($step -eq 3) {
    $title.Text = '③ 是否打开使用指引？'
    $body.Text = '权限申请已完成。打开页面后会自动显示当前页的简要使用指引。' + [Environment]::NewLine + [Environment]::NewLine +
      '选择「否」也没关系，各页面右上角的「使用指引」按钮随时可点。'
    Add-Choice '是，打开指引' '推荐 · 快速了解本页' $true { $script:ans.guide = $true; $script:step = 4; Render }
    Add-Choice '否，稍后再看' '可随时点右上角「使用指引」' $false { $script:ans.guide = $false; $script:step = 4; Render }
    $btnNext.Enabled = $false
  } else {
    $title.Text = '设置完成'
    $body.Text = '桌面快捷方式：' + $(if($ans.shortcut){'已创建'}else{'未创建'}) + [Environment]::NewLine +
      '开机自启动：' + $(if($ans.autostart){'已设置'}else{'未设置'}) + [Environment]::NewLine +
      '使用指引：' + $(if($ans.guide){'立即打开'}else{'可随时点右上角「使用指引」'}) + [Environment]::NewLine + [Environment]::NewLine +
      '点击「完成」结束；除设置页外，各页面右上角都能查看该页使用指引。'
    $btnNext.Text = '完成'
  }
}
# 单一「下一步/完成」处理器：按当前步骤推进或收尾，避免每次 Render 重复挂接 Click 处理器
$btnNext.Add_Click({
  if ($script:step -eq 0) { $script:step = 1; Render; return }
  if ($script:step -eq 4) { $form.Tag = 'done'; $form.Close() }
})

$form.Add_Shown({ Render })
[void]$form.ShowDialog()

if ($form.Tag -ne 'done') { exit }

if ($ans.shortcut) {
  New-Lnk (Join-Path $Desktop '任务管理.lnk') 'start-tasks.vbs' '' '任务管理'
  New-Lnk (Join-Path $Desktop '早间提醒.lnk') 'start-morning.vbs' ' -PopupMorning' '早间提醒'
}
if ($ans.autostart) {
  New-Lnk (Join-Path $Startup 'DesktopReminder.lnk') 'start-reminder.vbs' '' '桌面任务提醒（开机自启动）'
}
Mark-Done

if ($ans.guide) {
  $server = Join-Path $PSScriptRoot 'html-server.ps1'
  $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',('"'+$server+'"'),'-Port','8765') -WindowStyle Hidden
  Start-Sleep -Milliseconds 1200
  Start-Process 'http://127.0.0.1:8765/#/reminder?guide=1'
}
