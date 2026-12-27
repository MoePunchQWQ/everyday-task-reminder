# 公共基础模块：统一目录约定、用户数据迁移、JSON 读写与设置读写。
# 目录约定（程序目录可分发给他人，个人数据与 API Key 放在用户目录）：
#   <项目根>/src/*.ps1          脚本与共享库
#   <项目根>/static/            HTML / CSS / JS 前端资源
#   <项目根>/*.cmd / *.vbs      双击启动器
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
  # 临时文件名带进程与随机后缀，避免常驻进程与界面进程同时写同一文件时互相抢占固定 .tmp
  $tmp = $path + '.' + $PID + '.' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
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
# 任务文字三档配色（高=十分重要紧急 / 中=一般 / 低=可以放弃），默认值需与前端 core.js 中 IMP_TIERS 保持一致
function Get-DefaultImportanceColors {
  return [pscustomobject]@{ high = '#E39B8E'; mid = '#D9BE8C'; low = '#93A694' }
}

function Get-DefaultSettings {
  return [pscustomobject]@{
    displayMode = 'html'; busyFactorA = 0.2; colorByImportance = $true; reminderEnabled = $true; alarms = @()
    navItems = @('reminder','tasks','weekly','longterm','alarms','ai','settings','log')
    importanceColors = (Get-DefaultImportanceColors)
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
    # 已移除弹窗版：提醒形式固定为提醒页面（html），忽略历史配置中的 popup
    $defaults.displayMode = 'html'
    if ($null -ne $s.alarms) { $defaults.alarms = @($s.alarms) }
    if ($null -ne $s.navItems) { $defaults.navItems = @($s.navItems) }
    if ($null -ne $s.importanceColors) {
      # 只接受 #RRGGBB，非法值回退默认色；保留该字段，避免桌面端保存设置时把前端配色抹掉
      $ic = $s.importanceColors
      if ([string]$ic.high -match '^#[0-9a-fA-F]{6}$') { $defaults.importanceColors.high = [string]$ic.high }
      if ([string]$ic.mid  -match '^#[0-9a-fA-F]{6}$') { $defaults.importanceColors.mid  = [string]$ic.mid }
      if ([string]$ic.low  -match '^#[0-9a-fA-F]{6}$') { $defaults.importanceColors.low  = [string]$ic.low }
    }
    # 其余未显式列举的自定义字段原样保留，避免任何端回写 settings.json 时丢字段
    foreach ($prop in $s.PSObject.Properties) {
      if (-not $defaults.PSObject.Properties[$prop.Name]) {
        $defaults | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $prop.Value
      }
    }
  }
  return $defaults
}

function Save-Settings($settings) {
  Write-JsonFileUtf8 (Get-DataFile 'settings.json') $settings 12
}

# 兼容旧调用名
function Set-Settings($settings) { Save-Settings $settings }
