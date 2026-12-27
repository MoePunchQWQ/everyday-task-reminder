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


# 设置读写统一使用 common.ps1 的 Get-Settings / Set-Settings（保留 navItems、配色及扩展字段），
# 不再在本地重复定义不完整的 Get-Settings 覆盖公共版本。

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

# 校验端口上运行的是本项目 HTML 服务（含 app-token 注入），避免误连其他版本/其他程序
function Test-AppHtmlServer([int]$port) {
  try {
    $r = Invoke-WebRequest -Uri ("http://127.0.0.1:$port/") -UseBasicParsing -TimeoutSec 3
    return ($r.StatusCode -eq 200 -and $r.Content.Contains('name="app-token"'))
  } catch { return $false }
}

# 弹出独立提醒窗口（优先浏览器 --app 应用窗口，无地址栏、固定尺寸；找不到浏览器则回退默认浏览器打开）
function Open-ReminderPageWindow([string]$url) {
  $candidates = @()
  foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, ${env:ProgramW6432})) {
    if ($root) {
      $candidates += (Join-Path $root 'Microsoft\Edge\Application\msedge.exe')
      $candidates += (Join-Path $root 'Google\Chrome\Application\chrome.exe')
    }
  }
  $exe = $null
  foreach ($c in $candidates) { if (Test-Path -LiteralPath $c) { $exe = $c; break } }
  try {
    if ($exe) {
      # 使用专属配置目录，避免 --app 被并入用户现有浏览器窗口（导致变成小窗口里的普通标签页）
      $profileDir = if ($script:DataDir) { Join-Path $script:DataDir 'reminder-window-profile' } else { Join-Path $env:TEMP 'taskreminder-window-profile' }
      $psi = New-Object System.Diagnostics.ProcessStartInfo
      $psi.FileName = $exe
      $psi.Arguments = '--user-data-dir="' + $profileDir + '" --app="' + $url + '" --window-size=820,620'
      $psi.UseShellExecute = $false
      [void][System.Diagnostics.Process]::Start($psi)
      return $true
    }
    Start-Process -FilePath $url
    return $true
  } catch {
    try { Start-Process -FilePath $url; return $true } catch { return $false }
  }
}

function Show-HtmlReminder {
  param([string]$Title, [array]$Tasks, [string]$Prompt, [switch]$ShowOpenButton, [switch]$Evening, [string]$TargetDate)

  # 统一走新版本地服务 + 单页应用 #/reminder，弹出独立提醒窗口并直接跳转提醒页面
  # 任一步失败（服务起不来、浏览器打不开）都回退 WinForms 弹窗，保证提醒不丢
  $dateArg = if ($TargetDate) { $TargetDate } else { (Get-Date).ToString('yyyy-MM-dd') }
  try {
    if (-not (Test-AppHtmlServer $HtmlPort)) {
      # 端口空闲才启动服务；被其他程序占用时直接回退弹窗
      if (-not (Test-HtmlServer $HtmlPort)) {
        Start-HiddenScript -ScriptName 'html-server.ps1' -ExtraArgs ('-Port ' + $HtmlPort)
      }
      for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 300
        if (Test-AppHtmlServer $HtmlPort) { break }
      }
    }
    if (Test-AppHtmlServer $HtmlPort) {
      $hash = '#/reminder?date=' + [uri]::EscapeDataString($dateArg) + '&title=' + [uri]::EscapeDataString($Title)
      if ($Prompt) { $hash += '&prompt=' + [uri]::EscapeDataString($Prompt) }
      if ($Evening) { $hash += '&evening=1' }
      if ($ShowOpenButton) { $hash += '&fill=1' }
      $hash += '&_t=' + [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
      $url = 'http://127.0.0.1:' + $HtmlPort + '/' + $hash
      $script:LastReminderUrl = $url
      if (Open-ReminderPageWindow $url) { return }
    }
  } catch {
    try { Add-Content -LiteralPath (Join-Path $script:DataDir 'reminder-error.log') -Value ('{0} [提醒] 提醒页面打开异常：{1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $_.Exception.Message) -Encoding UTF8 } catch { }
  }
  # 已删除 WinForms 弹窗版：页面窗口打开失败时仅记录日志，不再回退弹窗
  return $false
}

function Invoke-Reminder {
  param([string]$Title, [array]$Tasks, [string]$Prompt, [switch]$ShowOpenButton, [switch]$Evening, [string]$TargetDate)
  # 提醒机制统一为：弹出独立提醒窗口并跳转至提醒页面（失败自动回退系统弹窗）
  Show-HtmlReminder @PSBoundParameters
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

# -PopupMorning 兼容旧快捷方式：触发早间提醒（统一打开提醒页面窗口）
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

function Write-AlarmErrorLog([string]$message) {
  try {
    $logPath = $script:ErrorLog
    if (-not $logPath) { $logPath = Join-Path $script:DataDir 'reminder-error.log' }
    $line = '{0} [闹钟] {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $message
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
  } catch { }
}

# 解析 HH:mm（兼容 9:05 / 9:5）为当天分钟数（0~1439）；非法返回 $null
function Get-AlarmClockMinutes([string]$text) {
  if ([string]::IsNullOrWhiteSpace($text)) { return $null }
  $m = [regex]::Match($text.Trim(), '^(\d{1,2}):(\d{1,2})$')
  if (-not $m.Success) { return $null }
  $h = [int]$m.Groups[1].Value; $mi = [int]$m.Groups[2].Value
  if ($h -lt 0 -or $h -gt 23 -or $mi -lt 0 -or $mi -gt 59) { return $null }
  return ($h * 60 + $mi)
}

function Invoke-Alarms($settings) {
  $now    = Get-Date
  $today  = $now.ToString('yyyy-MM-dd')
  $nowMin = $now.Hour * 60 + $now.Minute
  # 每日定时只在设定时刻起 5 分钟窗口内触发，避免晚间添加早间闹钟立即误弹
  $windowMin = 5
  $changed = $false
  $mutated = @()
  $toFire  = @()
  foreach ($a in @($settings.alarms)) {
    try {
      if (-not $a) { continue }
      foreach ($p in @('lastFiredDate','deadline','value','type','enabled')) {
        if (-not $a.PSObject.Properties[$p]) { $a | Add-Member -NotePropertyName $p -NotePropertyValue '' }
      }
      if (-not $a.enabled) { continue }
      $fire = $false
      if ($a.type -eq 'countdown') {
        if ([string]::IsNullOrWhiteSpace([string]$a.deadline)) { throw '倒计时缺少到期时间' }
        $dl = [datetime]::Parse([string]$a.deadline)
        if ($dl -le $now) { $fire = $true }
      } elseif ($a.type -eq 'scheduled') {
        $targetMin = Get-AlarmClockMinutes ([string]$a.value)
        if ($null -eq $targetMin) { throw ('每日定时时间格式无效：' + [string]$a.value) }
        $diff = ($nowMin - $targetMin + 1440) % 1440
        if ($diff -lt $windowMin -and [string]$a.lastFiredDate -ne $today) { $fire = $true }
      }
      if ($fire) {
        # 先记录触发状态并落盘、再弹窗；倒计时触发即自动停用
        if ($a.type -eq 'countdown') {
          $a.lastFiredDate = $now.ToString('yyyy-MM-dd HH:mm:ss')
          $a.enabled = $false
        } else {
          $a.lastFiredDate = $today
        }
        $changed = $true
        $mutated += $a
        $title = if ($a.type -eq 'countdown') { "定时提醒 · 倒计时 $($a.value) 分钟" } else { "定时提醒 · $($a.value)" }
        $toFire += [pscustomobject]@{ title = $title }
      }
    } catch {
      $aid = if ($a -and $a.PSObject.Properties['id']) { [string]$a.id } else { '?' }
      Write-AlarmErrorLog ('id=' + $aid + ' 数据异常已跳过：' + $_.Exception.Message)
    }
  }
  if ($changed) {
    # 基于磁盘最新配置仅合并闹钟触发字段，保留 navItems、配色及并发写入的其他设置
    try {
      $fresh = Get-Settings
      $freshAlarms = @($fresh.alarms)
      foreach ($m in $mutated) {
        $mid = if ($m.PSObject.Properties['id']) { [string]$m.id } else { '' }
        $target = $null
        if ($mid) {
          $target = @($freshAlarms | Where-Object { $_.PSObject.Properties['id'] -and [string]$_.id -eq $mid }) | Select-Object -First 1
        }
        if ($null -eq $target) {
          $idx = [Array]::IndexOf(@($settings.alarms), $m)
          if ($idx -ge 0 -and $idx -lt $freshAlarms.Count) { $target = $freshAlarms[$idx] }
        }
        if ($null -ne $target) {
          foreach ($p in @('lastFiredDate','enabled')) {
            if (-not $target.PSObject.Properties[$p]) { $target | Add-Member -NotePropertyName $p -NotePropertyValue $m.$p }
            else { $target.$p = $m.$p }
          }
        }
      }
      Set-Settings $fresh
    } catch {
      # 状态未能落盘时不弹窗，杜绝每 15 秒重复触发
      Write-AlarmErrorLog ('触发状态保存失败，本轮不弹出：' + $_.Exception.Message)
      return
    }
  }
  foreach ($item in $toFire) {
    try {
      Invoke-Reminder -Title $item.title -Tasks (Get-DayTasks $today) -ShowOpenButton -TargetDate $today
    } catch {
      Write-AlarmErrorLog ('提醒弹出失败（' + $item.title + '）：' + $_.Exception.Message)
    }
  }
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
      # 闹钟异常不得影响早/晚提醒，且异常写诊断日志不再静默吞掉
      if (@($settings.alarms).Count -gt 0) { try { Invoke-Alarms $settings } catch { Write-AlarmErrorLog ('Invoke-Alarms 异常：' + $_.Exception.Message) } }
      # 不用 continue 跳过 Start-Sleep，避免连续触发后进入无间隔空转轮询
      if ($now.Hour -eq 23 -and $state.lastEveningDate -ne $today) { Invoke-Evening }
      if ($state.lastMorningDate -ne $today) { Invoke-Morning }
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
