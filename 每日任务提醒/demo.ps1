param([ValidateSet('morning','evening')]$Mode)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Main = Join-Path $Root 'desktop-reminder.ps1'

function Invoke-Demo($m) {
  if ($m -eq 'morning') { & $Main -DemoMorning }
  else { & $Main -DemoEvening }
}

if ($Mode) {
  Invoke-Demo $Mode
  exit
}

$form = New-Object System.Windows.Forms.Form
$form.Text = '任务提醒 · 演示'
$form.StartPosition = 'CenterScreen'
$form.Size = New-Object System.Drawing.Size(360, 240)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $true
$form.BackColor = [System.Drawing.Color]::FromArgb(250, 250, 250)

$lbl = New-Object System.Windows.Forms.Label
$lbl.Text = '选择要演示的弹窗：'
$lbl.Location = New-Object System.Drawing.Point(24, 22)
$lbl.AutoSize = $true
$lbl.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$form.Controls.Add($lbl)

$btnMorning = New-Object System.Windows.Forms.Button
$btnMorning.Text = '早间弹窗（今日任务）'
$btnMorning.Location = New-Object System.Drawing.Point(24, 62)
$btnMorning.Size = New-Object System.Drawing.Size(300, 40)
$btnMorning.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$btnMorning.Add_Click({ $script:demoChoice = 'morning'; $form.Close() })
$form.Controls.Add($btnMorning)

$btnEvening = New-Object System.Windows.Forms.Button
$btnEvening.Text = '晚间弹窗（明日任务 · 23:00）'
$btnEvening.Location = New-Object System.Drawing.Point(24, 112)
$btnEvening.Size = New-Object System.Drawing.Size(300, 40)
$btnEvening.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$btnEvening.Add_Click({ $script:demoChoice = 'evening'; $form.Close() })
$form.Controls.Add($btnEvening)

$btnExit = New-Object System.Windows.Forms.Button
$btnExit.Text = '退出'
$btnExit.Location = New-Object System.Drawing.Point(264, 166)
$btnExit.Size = New-Object System.Drawing.Size(60, 30)
$btnExit.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$btnExit.Add_Click({ $script:demoChoice = ''; $form.Close() })
$form.Controls.Add($btnExit)

[void]$form.ShowDialog()
if ($script:demoChoice) { Invoke-Demo $script:demoChoice }
