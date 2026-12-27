# 公共基础模块：统一目录约定、用户数据迁移、JSON 读写、设置读写、配色与启动辅助。
# 目录约定（程序目录可分发给他人，个人数据与 API Key 放在用户目录）：
#   <项目根>/src/*.ps1          脚本与共享库（隐藏启动器 run-hidden.vbs 也在此）
#   <项目根>/static/            HTML / CSS / JS 前端资源
#   <项目根>/Launcher.cmd       唯一双击入口（启动器）
#   用户数据目录：%USERPROFILE%\taskreminder\（如 C:\Users\<用户>\taskreminder\）
#     任务/设置/循环/日志/提醒状态、ai-config.json（API Key）与 schedules\ 识别结果
#     可用环境变量 TASKREMINDER_HOME 覆盖（测试或便携场景）
#   <项目根>/data/              仅作为旧版本遗留位置：首次运行自动迁移到用户数据目录后清理
# 所有 PowerShell 脚本应首先点源本文件，不要各自再用 $MyInvocation 推算路径。

function Get-TaskReminderHome {
  $override = [Environment]::GetEnvironmentVariable('TASKREMINDER_HOME')
  if ($override -and $override.Trim()) { return $override.Trim() }
  $up = [Environment]::GetEnvironmentVariable('USERPROFILE')
  if (-not $up) { try { $up = [Environment]::GetFolderPath('UserProfile') } catch { } }
  if (-not $up) { $up = [Environment]::GetEnvironmentVariable('LOCALAPPDATA') }
  if (-not $up) { $up = [Environment]::GetEnvironmentVariable('HOME') }
  if (-not $up) { $up = $env:TEMP }
  return (Join-Path $up 'taskreminder')
}

$script:SrcDir      = $PSScriptRoot
$script:AppRoot     = Split-Path -Parent $PSScriptRoot
$script:StaticDir   = Join-Path $script:AppRoot 'static'
$script:DataDir     = Get-TaskReminderHome
$script:SchedulesDir = Join-Path $script:DataDir 'schedules'
$script:LegacyDataDir = Join-Path $script:AppRoot 'data'
$script:LegacyMigrated = $false

function Initialize-AppDirs {
  foreach ($d in @($script:DataDir, $script:SchedulesDir)) {
    if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
  }
  Import-LegacyProjectData
}

# 把旧版本项目目录 data\ 下的文件/子目录复制到用户数据目录（目标已存在的文件不覆盖）
function Copy-LegacyItemToDataDir([string]$sourcePath) {
  $name = Split-Path -Leaf $sourcePath
  $dest = Join-Path $script:DataDir $name
  if (Test-Path -LiteralPath $sourcePath -PathType Container) {
    if (-not (Test-Path -LiteralPath $dest)) {
      Copy-Item -LiteralPath $sourcePath -Destination $dest -Recurse -Force -ErrorAction Stop
      return
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $sourcePath -Recurse -File -Force)) {
      $rel = $file.FullName.Substring($sourcePath.Length).TrimStart('\', '/')
      $target = Join-Path $dest $rel
      if (-not (Test-Path -LiteralPath $target)) {
        Ensure-ParentDir $target
        Copy-Item -LiteralPath $file.FullName -Destination $target -Force -ErrorAction Stop
      }
    }
  } elseif (-not (Test-Path -LiteralPath $dest)) {
    Copy-Item -LiteralPath $sourcePath -Destination $dest -Force -ErrorAction Stop
  }
}

# 旧布局迁移：项目目录 data\ → 用户数据目录；成功后清理项目目录旧数据（含 API Key），避免随程序分发
function Import-LegacyProjectData {
  if ($script:LegacyMigrated) { return }
  $script:LegacyMigrated = $true
  $legacy = $script:LegacyDataDir
  if (-not $legacy -or -not (Test-Path -LiteralPath $legacy -PathType Container)) { return }
  try { $normalizedLegacy = (Resolve-Path -LiteralPath $legacy).Path.TrimEnd('\', '/') } catch { return }
  $normalizedTarget = $script:DataDir.TrimEnd('\', '/')
  if ($normalizedLegacy -ieq $normalizedTarget) { return }
  $allOk = $true
  foreach ($item in @(Get-ChildItem -LiteralPath $legacy -Force)) {
    try { Copy-LegacyItemToDataDir $item.FullName }
    catch { $allOk = $false }
  }
  $oldCfg = Join-Path $legacy 'ai-config.json'
  $newCfg = Join-Path $script:DataDir 'ai-config.json'
  if ($allOk) {
    try { Remove-Item -LiteralPath $legacy -Recurse -Force -ErrorAction Stop }
    catch {
      if ((Test-Path -LiteralPath $oldCfg) -and (Test-Path -LiteralPath $newCfg)) {
        try { Remove-Item -LiteralPath $oldCfg -Force -ErrorAction Stop } catch { }
      }
    }
  } elseif ((Test-Path -LiteralPath $oldCfg) -and (Test-Path -LiteralPath $newCfg)) {
    # 个别文件迁移失败时，至少把已复制成功的 ai-config.json 从项目目录删除
    try { Remove-Item -LiteralPath $oldCfg -Force -ErrorAction Stop } catch { }
  }
}

# 取得数据文件路径；若用户数据目录中不存在但项目根目录存在旧版同名文件，则自动复制迁移。
function Get-DataFile([string]$name) {
  Initialize-AppDirs
  $target = Join-Path $script:DataDir $name
  if (-not (Test-Path -LiteralPath $target)) {
    $legacy = Join-Path $script:AppRoot $name
    if (Test-Path -LiteralPath $legacy -PathType Leaf) {
      try { Copy-Item -LiteralPath $legacy -Destination $target -Force } catch { }
    }
  }
  return $target
}

function Get-DataDirPath {
  Initialize-AppDirs
  return $script:DataDir
}

# 数据文件目录：写文件前确保目录存在
function Ensure-ParentDir([string]$path) {
  $dir = Split-Path -Parent $path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
}

# 读取文本文件并去掉 UTF-8 BOM；文件不存在或读取失败返回 $Fallback
function Read-TextFileSafe([string]$path, [string]$Fallback = '') {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $Fallback }
  try {
    $text = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    return $text
  } catch { return $Fallback }
}

# 读取 JSON 对象；失败返回 $Fallback（原样返回，不做深拷贝）
function Read-JsonObject([string]$path, $Fallback = $null) {
  $text = Read-TextFileSafe $path ''
  if ([string]::IsNullOrWhiteSpace($text)) { return $Fallback }
  try { return ($text | ConvertFrom-Json) } catch { return $Fallback }
}

# 原子写入文本（UTF-8 无 BOM）：先写临时文件再替换，降低并发写坏概率
function Write-TextFileUtf8([string]$path, [string]$text) {
  Ensure-ParentDir $path
  $enc = New-Object System.Text.UTF8Encoding($false)
  $tmp = $path + '.tmp'
  [System.IO.File]::WriteAllText($tmp, $text, $enc)
  try {
    if (Test-Path -LiteralPath $path) { [System.IO.File]::Delete($path) }
    [System.IO.File]::Move($tmp, $path)
  } catch {
    # 文件被短暂占用时退回直接覆盖
    try { [System.IO.File]::WriteAllText($path, $text, $enc) } finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }
  }
}

function ConvertTo-JsonText($value, [int]$Depth = 12, [switch]$Compress) {
  if ($Compress) { return (ConvertTo-Json -InputObject $value -Depth $Depth -Compress) }
  return (ConvertTo-Json -InputObject $value -Depth $Depth)
}

# 写 JSON 时校验可序列化；用于数据文件与配置
function Write-JsonFileUtf8([string]$path, $value, [int]$Depth = 12) {
  $json = ConvertTo-JsonText $value -Depth $Depth
  Write-TextFileUtf8 $path $json
}

function ConvertTo-JsonError([string]$message) {
  if ($null -eq $message) { $message = '' }
  $obj = [pscustomobject]@{ ok = $false; error = [string]$message }
  return (ConvertTo-Json -InputObject $obj -Compress)
}

# ---------- 设置（settings.json）统一读写 ----------
# 任务文字配色：5 档重要度共用同一色系（基色），深浅由前端按色系自动派生。
# 预设色系基色需与前端 core.js 的 IMP_PALETTES 保持一致；桌面端只负责保留/校验该字段。
$script:ImpPalettePresets = [ordered]@{
  cinnabar = '#DE7A63'; amber = '#D9A84E'; jade = '#7DB98D'
  slate = '#7FA3D4'; violet = '#B08CD4'; celadon = '#6DBDB8'
}
function Get-DefaultImportancePalette {
  return [pscustomobject]@{ base = '#DE7A63'; family = 'cinnabar' }
}
function Resolve-ImpPaletteFamily([string]$base) {
  foreach ($k in $script:ImpPalettePresets.Keys) {
    if ($script:ImpPalettePresets[$k] -ieq $base) { return $k }
  }
  return 'custom'
}

# 把基色（#RRGGBB）转换为 HSL（h:0-360, s:0-1, l:0-1）
function Convert-HexToHsl([string]$hex) {
  if ($hex -notmatch '^#[0-9a-fA-F]{6}$') { $hex = '#DE7A63' }
  $n = [Convert]::ToInt32($hex.Substring(1), 16)
  $r = (($n -shr 16) -band 255) / 255.0
  $g = (($n -shr 8) -band 255) / 255.0
  $b = ($n -band 255) / 255.0
  $mx = [Math]::Max($r, [Math]::Max($g, $b))
  $mn = [Math]::Min($r, [Math]::Min($g, $b))
  $d = $mx - $mn
  $l = ($mx + $mn) / 2.0
  $h = 0.0; $s = 0.0
  if ($d -gt 0) {
    if ($l -gt 0.5) { $s = $d / (2.0 - $mx - $mn) } else { $s = $d / ($mx + $mn) }
    if ($mx -eq $r) { $h = (($g - $b) / $d) + $(if ($g -lt $b) { 6.0 } else { 0.0 }) }
    elseif ($mx -eq $g) { $h = (($b - $r) / $d) + 2.0 }
    else { $h = (($r - $g) / $d) + 4.0 }
    $h = $h / 6.0
  }
  return @(($h * 360.0), $s, $l)
}

function Convert-HslToRgb([double]$h, [double]$s, [double]$l) {
  $hh = (((($h % 360.0) + 360.0) % 360.0) / 360.0)
  $q = if ($l -lt 0.5) { $l * (1.0 + $s) } else { $l + $s - $l * $s }
  $p = 2.0 * $l - $q
  $conv = {
    param([double]$t)
    $tt = ((($t % 1.0) + 1.0) % 1.0)
    if ($tt -lt (1.0 / 6.0)) { return $p + ($q - $p) * 6.0 * $tt }
    if ($tt -lt 0.5) { return $q }
    if ($tt -lt (2.0 / 3.0)) { return $p + ($q - $p) * (2.0 / 3.0 - $tt) * 6.0 }
    return $p
  }
  $rr = & $conv ($hh + 1.0 / 3.0)
  $gg = & $conv $hh
  $bb = & $conv ($hh - 1.0 / 3.0)
  return @([int][Math]::Round($rr * 255.0), [int][Math]::Round($gg * 255.0), [int][Math]::Round($bb * 255.0))
}

# 由基色派生 5 档重要度颜色（与前端 core.js 的 impRamp 保持一致）
function Get-ImportancePaletteColors([string]$base) {
  if ($base -notmatch '^#[0-9a-fA-F]{6}$') { $base = '#DE7A63' }
  $hsl = Convert-HexToHsl $base
  $h = [double]$hsl[0]
  $s0 = [Math]::Max(0.15, [Math]::Min(0.92, [double]$hsl[1]))
  $l0 = [Math]::Max(0.56, [Math]::Min(0.72, [double]$hsl[2]))
  $stops = @(
    @(1.00, 0.000), @(0.86, 0.020), @(0.72, 0.045), @(0.58, 0.075), @(0.44, 0.110)
  )
  $out = @()
  foreach ($st in $stops) {
    $rgb = Convert-HslToRgb $h ($s0 * [double]$st[0]) ([Math]::Max(0.0, [Math]::Min(0.9, $l0 + [double]$st[1])))
    $out += [pscustomobject]@{
      R = [int]$rgb[0]; G = [int]$rgb[1]; B = [int]$rgb[2]
      Hex = ('#{0:X2}{1:X2}{2:X2}' -f [int]$rgb[0], [int]$rgb[1], [int]$rgb[2])
    }
  }
  return $out
}

# 返回当前 settings.json 配置的 5 档重要度颜色（桌面弹窗、任务管理共用，与网页色系一致）
function Get-CurrentImportanceColors {
  $cfg = Get-Settings
  $base = ''
  try { $base = [string]$cfg.importancePalette.base } catch { }
  return @(Get-ImportancePaletteColors $base)
}

function Get-DefaultSettings {
  return [pscustomobject]@{
    displayMode = 'html'; busyFactorA = 0.2; colorByImportance = $true; reminderEnabled = $true; alarms = @()
    theme = 'auto'; paperTexture = $true
    navItems = @('reminder','tasks','weekly','longterm','alarms','ai','settings','log')
    importancePalette = (Get-DefaultImportancePalette)
  }
}

function Get-Settings {
  $defaults = Get-DefaultSettings
  $path = Get-DataFile 'settings.json'
  $s = Read-JsonObject $path $null
  if ($null -ne $s) {
    if ($null -ne $s.busyFactorA) { $defaults.busyFactorA = [double]$s.busyFactorA }
    if ($null -ne $s.colorByImportance) { $defaults.colorByImportance = [bool]$s.colorByImportance }
    if ($null -ne $s.reminderEnabled) { $defaults.reminderEnabled = [bool]$s.reminderEnabled }
    if ($s.displayMode -in @('popup','html')) { $defaults.displayMode = [string]$s.displayMode }
    if ($s.theme -in @('auto','light','dark')) { $defaults.theme = [string]$s.theme }
    if ($null -ne $s.paperTexture) { $defaults.paperTexture = [bool]$s.paperTexture }
    if ($s.alarms) { $defaults.alarms = @($s.alarms) }
    if ($s.navItems) { $defaults.navItems = @($s.navItems) }
    if ($null -ne $s.importancePalette -and [string]$s.importancePalette.base -match '^#[0-9a-fA-F]{6}$') {
      # 只接受 #RRGGBB；family 由基色反查，非法/缺失时回退默认朱砂色系
      $pb = ([string]$s.importancePalette.base).ToUpper()
      $defaults.importancePalette.base = $pb
      $defaults.importancePalette.family = Resolve-ImpPaletteFamily $pb
    }
  }
  return $defaults
}

function Save-Settings($settings) {
  Write-JsonFileUtf8 (Get-DataFile 'settings.json') $settings 12
}

# 兼容旧调用名
function Set-Settings($settings) { Save-Settings $settings }

# ---------- 闹钟专用读写（跨进程互斥 + 字段级合并） ----------
# 闹钟状态由常驻进程、桌面任务管理与网页三方共享，统一走本段函数：
# 只合并 settings.json 的 alarms 字段，避免整份 settings 互相覆盖导致触发状态回滚。
$script:SettingsMutexName = 'Local\TaskReminderSettings'

function Invoke-SettingsLocked([scriptblock]$Action) {
  $mtx = New-Object System.Threading.Mutex($false, $script:SettingsMutexName)
  try {
    if (-not $mtx.WaitOne(10000)) { throw '设置文件正被其他进程写入，请稍后重试' }
    try { return & $Action }
    finally { $mtx.ReleaseMutex() }
  } finally { $mtx.Dispose() }
}

$script:AlarmDeadlineFormats = [string[]]@('yyyy-MM-dd HH:mm:ss', 'yyyy-MM-dd HH:mm', 'yyyy-MM-ddTHH:mm:ss', 'yyyy-MM-ddTHH:mm')

function Parse-AlarmDeadline([string]$text) {
  if ([string]::IsNullOrWhiteSpace($text)) { return $null }
  $dt = [datetime]::MinValue
  if ([datetime]::TryParseExact(([string]$text).Trim(), $script:AlarmDeadlineFormats, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$dt)) {
    return $dt
  }
  return $null
}

function Test-AlarmDeadline([string]$text) { return ($null -ne (Parse-AlarmDeadline $text)) }

# 校验并规范化单条闹钟；非法数据就地抛错，避免写入后让常驻进程解析失败
function Normalize-AlarmRecord($a) {
  if ($null -eq $a) { throw '闹钟数据为空' }
  $id = [string]$a.id
  if ([string]::IsNullOrWhiteSpace($id)) { $id = [guid]::NewGuid().ToString('N') }
  $type = [string]$a.type
  if ($type -notin @('countdown', 'scheduled')) { throw "未知的闹钟类型：$type" }
  $value = [string]$a.value
  $deadline = [string]$a.deadline
  if ($type -eq 'countdown') {
    $mins = 0
    if (-not [int]::TryParse($value, [ref]$mins) -or $mins -lt 1 -or $mins -gt 1440) { throw "倒计时分钟数需为 1~1440：$value" }
    if (-not (Test-AlarmDeadline $deadline)) { throw "倒计时到期时间格式不合法：$deadline" }
    $value = [string]$mins
  } else {
    $m = [regex]::Match($value.Trim().Replace('：', ':'), '^(\d{1,2}):(\d{1,2})$')
    if (-not $m.Success) { throw "每日定时时间格式不合法：$value" }
    $vh = [int]$m.Groups[1].Value; $vmin = [int]$m.Groups[2].Value
    if ($vh -gt 23 -or $vmin -gt 59) { throw "每日定时时间超出范围：$value" }
    $value = ('{0:00}:{1:00}' -f $vh, $vmin)
    $deadline = ''
  }
  $enabled = if ($a.enabled -is [string]) { ($a.enabled.Trim() -notin @('false', '0', '')) } else { [bool]$a.enabled }
  return [pscustomobject]@{
    id            = $id
    type          = $type
    value         = $value
    deadline      = $deadline
    lastFiredDate = [string]$a.lastFiredDate
    enabled       = $enabled
  }
}

function Get-AlarmsFromSettings {
  return Invoke-SettingsLocked {
    $s = Get-Settings
    return [pscustomobject]@{ ok = $true; alarms = @($s.alarms) }
  }
}

# 按 id 合并闹钟；已触发的倒计时不允许被旧页面快照重新启用或清空触发时间
function Set-AlarmsInSettings($alarms, [switch]$PreserveFiredRuntime) {
  if ($null -eq $alarms) { throw '缺少 alarms 数据' }
  return Invoke-SettingsLocked {
    $s = Get-Settings
    $oldById = @{}
    foreach ($o in @($s.alarms)) { if ($o -and $o.id) { $oldById[[string]$o.id] = $o } }
    $out = @()
    foreach ($a in @($alarms)) {
      $norm = Normalize-AlarmRecord $a
      if ($PreserveFiredRuntime -and $oldById.ContainsKey($norm.id)) {
        $old = $oldById[$norm.id]
        if ($norm.type -eq 'countdown' -and [string]$old.lastFiredDate) {
          if (-not [string]$norm.lastFiredDate) { $norm.lastFiredDate = [string]$old.lastFiredDate }
          if ($norm.enabled -and -not [bool]$old.enabled) { $norm.enabled = $false }
        } elseif ($norm.type -eq 'scheduled' -and -not [string]$norm.lastFiredDate -and [string]$old.lastFiredDate -and $norm.value -eq [string]$old.value) {
          $norm.lastFiredDate = [string]$old.lastFiredDate
        }
      }
      $out += $norm
    }
    $s.alarms = @($out)
    Save-Settings $s
    return [pscustomobject]@{ ok = $true; alarms = @($out) }
  }
}

# 常驻进程触发闹钟后立即落盘单条状态，不写回整份 settings
function Set-AlarmFiredState([string]$id, [string]$lastFiredDate, [string]$normalizedValue = '', [switch]$Disable) {
  return Invoke-SettingsLocked {
    $s = Get-Settings
    $hit = $false
    foreach ($a in @($s.alarms)) {
      if ($a -and [string]$a.id -eq $id) {
        $a.lastFiredDate = $lastFiredDate
        if ($Disable) { $a.enabled = $false }
        if ($normalizedValue) { $a.value = $normalizedValue }
        $hit = $true
        break
      }
    }
    if ($hit) { Save-Settings $s }
    return [pscustomobject]@{ ok = $hit }
  }
}

# ---------- 启动辅助（Launcher / 桌面端 / 首次向导共用） ----------

# 以隐藏窗口方式启动一个 PowerShell 脚本（绕过 Win11 下 -WindowStyle Hidden 失效问题）
function Start-HiddenPowerShellScript {
  param(
    [Parameter(Mandatory = $true)][string]$ScriptPath,
    [string]$ExtraArgs = '',
    [string]$WorkingDirectory = ''
  )
  if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) { throw "找不到脚本：$ScriptPath" }
  $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }
  $argLine = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ScriptPath + '"'
  if ($ExtraArgs) { $argLine += ' ' + $ExtraArgs }
  if (-not $WorkingDirectory) { $WorkingDirectory = Split-Path -Parent $ScriptPath }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $psExe
  $psi.Arguments = $argLine
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
  $psi.WorkingDirectory = $WorkingDirectory
  [void][System.Diagnostics.Process]::Start($psi)
}

function Test-LocalPort([int]$Port, [int]$TimeoutMs = 250) {
  $c = New-Object System.Net.Sockets.TcpClient
  try {
    $task = $c.ConnectAsync('127.0.0.1', $Port)
    if ($task.Wait($TimeoutMs) -and $c.Connected) { return $true }
    return $false
  } catch { return $false } finally { try { $c.Dispose() } catch { } }
}

function Test-TaskReminderProcess([string]$Pattern = 'desktop-reminder\.ps1') {
  try {
    $me = $PID
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
      $_.ProcessId -ne $me -and $_.CommandLine -and ($_.CommandLine -match ('(?i)-File\s+"?[^"]*' + $Pattern))
    })
    return ($procs.Count -gt 0)
  } catch { return $false }
}

# 确保后台提醒常驻进程在运行：闹钟、早/晚提醒都依赖它；单实例互斥锁保证不会重复启动
function Start-ReminderDaemonIfNeeded([int]$WaitMs = 1200) {
  if (Test-TaskReminderProcess 'desktop-reminder\.ps1') { return $true }
  $daemon = Join-Path $script:SrcDir 'desktop-reminder.ps1'
  if (-not (Test-Path -LiteralPath $daemon -PathType Leaf)) { return $false }
  try {
    Start-HiddenPowerShellScript -ScriptPath $daemon -WorkingDirectory $script:AppRoot
  } catch { return $false }
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  while ($sw.ElapsedMilliseconds -lt $WaitMs) {
    Start-Sleep -Milliseconds 150
    if (Test-TaskReminderProcess 'desktop-reminder\.ps1') { return $true }
  }
  return $false
}

# 弹出 Windows 原生 Toast 通知（WinRT，不依赖第三方模块与安装器）；失败返回 $false 由调用方忽略
function Show-WindowsToast([string]$Title, [string]$Body, [string]$Sound = 'ms-winsoundevent:Notification.Default') {
  $WarningPreference = 'SilentlyContinue'
  try {
    $audio = if ($Sound) { '<audio src="' + $Sound + '"/>' } else { '' }
    $xmlText = '<toast><visual><binding template="ToastGeneric"><text>' +
      [System.Security.SecurityElement]::Escape([string]$Title) + '</text><text>' +
      [System.Security.SecurityElement]::Escape([string]$Body) + '</text></binding></visual>' + $audio + '</toast>'
    [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
    [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
    $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
    $doc.LoadXml($xmlText)
    $toast = New-Object Windows.UI.Notifications.ToastNotification $doc
    # 桌面脚本没有自己的 AUMID，借用系统自带的 Windows PowerShell 开始菜单快捷方式作为通知来源
    $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
    return $true
  } catch { return $false }
}

# 确保本地网页服务处于运行状态（已运行则直接返回；未运行则隐藏启动并等待端口就绪）
function Start-HtmlServiceIfNeeded([int]$Port = 8765, [int]$TimeoutMs = 8000) {
  if (Test-LocalPort $Port) { return $true }
  $server = Join-Path $script:SrcDir 'html-server.ps1'
  Start-HiddenPowerShellScript -ScriptPath $server -ExtraArgs ("-Port $Port") -WorkingDirectory $script:AppRoot
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
    Start-Sleep -Milliseconds 80
    if (Test-LocalPort $Port 150) { return $true }
  }
  return $false
}

# 唤醒网页版：必要时启动本地服务，然后立即打开默认浏览器
function Open-TaskReminderWeb([int]$Port = 8765, [string]$Hash = '#/reminder') {
  if (-not (Start-HtmlServiceIfNeeded -Port $Port -TimeoutMs 8000)) {
    throw "本地网页服务启动超时（127.0.0.1:$Port）。请检查端口是否被占用，或稍后重试。"
  }
  Start-Process -FilePath ("http://127.0.0.1:$Port/$Hash")
  # 网页版唤醒后顺手确保后台提醒进程在运行，闹钟与早晚提醒才会真正触发
  try { [void](Start-ReminderDaemonIfNeeded) } catch { }
}
