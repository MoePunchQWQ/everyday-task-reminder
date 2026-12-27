param([switch]$Check)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
$Root  = $script:AppRoot
$Main  = Join-Path $PSScriptRoot 'desktop-reminder.ps1'
$Launcher = Join-Path $PSScriptRoot 'run-hidden.vbs'
$Ws    = New-Object -ComObject WScript.Shell
$LnkPath = Join-Path $Ws.SpecialFolders('Desktop') '早间提醒.lnk'

if ($Check) {
  if (-not (Test-Path $LnkPath)) { "shortcut_exists=False"; exit }
  $lnk = $Ws.CreateShortcut($LnkPath)
  "shortcut_exists=True"
  "path=$LnkPath"
  "target=$($lnk.TargetPath)"
  "arguments=$($lnk.Arguments)"
  "working_directory=$($lnk.WorkingDirectory)"
  exit
}

if (-not (Test-Path $Main)) { throw "找不到主脚本：$Main" }
if (-not (Test-Path $Launcher)) { throw "找不到启动器：$Launcher" }
$lnk = $Ws.CreateShortcut($LnkPath)
$lnk.TargetPath       = "$env:SystemRoot\System32\wscript.exe"
$lnk.Arguments        = '"' + $Launcher + '" desktop-reminder.ps1 -PopupMorning'
$lnk.WorkingDirectory = $Root
$lnk.Description      = '呼出早间任务弹窗（今日任务）'
$lnk.IconLocation     = "$env:SystemRoot\System32\shell32.dll,16769"
$lnk.Save()
Write-Host "已创建桌面快捷方式：$LnkPath"
