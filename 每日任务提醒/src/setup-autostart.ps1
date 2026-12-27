param([switch]$Uninstall, [switch]$Check)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
$Root    = $script:AppRoot
$Script  = Join-Path $PSScriptRoot 'desktop-reminder.ps1'
$Launcher= Join-Path $PSScriptRoot 'run-hidden.vbs'
$Startup = [Environment]::GetFolderPath('Startup')
$LnkPath = Join-Path $Startup 'DesktopReminder.lnk'

if ($Check) {
  Write-Host "启动目录：$Startup"
  Write-Host "启动快捷方式存在：$(Test-Path -LiteralPath $LnkPath)"
  if (Test-Path -LiteralPath $LnkPath) {
    # .lnk 内 UTF-16 字符串可能从奇数字节偏移开始，需按 0/1 两种对齐各解码一次
    $bytes = [IO.File]::ReadAllBytes($LnkPath)
    $t0 = [Text.Encoding]::Unicode.GetString($bytes)
    $t1 = [Text.Encoding]::Unicode.GetString($bytes, 1, $bytes.Length - 1)
    Write-Host "  指向 wscript.exe：$($t0.Contains('wscript.exe') -or $t1.Contains('wscript.exe'))"
    # 启动项统一指向 src\run-hidden.vbs，再转调 desktop-reminder.ps1
    $hasLauncher = ($t0.Contains('run-hidden.vbs') -or $t1.Contains('run-hidden.vbs')) -and ($t0.Contains('desktop-reminder.ps1') -or $t1.Contains('desktop-reminder.ps1'))
    Write-Host "  参数含启动器与提醒脚本：$hasLauncher"
    Write-Host "  直连原版（无转发器）：$(-not ($t0.Contains('remade') -or $t1.Contains('remade')))"
  }
  Write-Host "启动器 VBS 存在：$(Test-Path -LiteralPath $Launcher)"
  Write-Host "主脚本存在：$(Test-Path -LiteralPath $Script)"
  Write-Host "wscript.exe 存在：$(Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\wscript.exe'))"
  # 只认以 -File 方式执行的实例，避免把「查询命令自身」误计为常驻进程
  $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match '(?i)-File\s+"?[^"]*desktop-reminder\.ps1"?' })
  Write-Host "常驻进程数：$($procs.Count)"
  foreach ($p in $procs) { Write-Host "  PID $($p.ProcessId)" }
  Write-Host "去重状态：$(Read-TextFileSafe (Get-DataFile 'reminder-state.json') '（暂无）')"
  exit
}

$Ws = New-Object -ComObject WScript.Shell

if ($Uninstall) {
  if (Test-Path $LnkPath) {
    Remove-Item $LnkPath -Force
    Write-Host "已删除启动项：$LnkPath"
  } else {
    Write-Host "启动项不存在：$LnkPath"
  }
  exit
}

if (-not (Test-Path $Script)) { throw "找不到主脚本：$Script" }
if (-not (Test-Path $Launcher)) { throw "找不到启动器：$Launcher" }

$Lnk = $Ws.CreateShortcut($LnkPath)
$Lnk.TargetPath       = "$env:SystemRoot\System32\wscript.exe"
$Lnk.Arguments        = '"' + $Launcher + '" desktop-reminder.ps1'
$Lnk.WorkingDirectory = $Root
$Lnk.Description      = '桌面任务提醒（开机自启动）'
$Lnk.IconLocation     = "$env:SystemRoot\System32\shell32.dll,16769"
$Lnk.Save()

Write-Host "已创建启动项：$LnkPath"
