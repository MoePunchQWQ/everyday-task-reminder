param(
  [string]$Date,
  [string]$TasksPath,
  [switch]$SelfTest,
  [switch]$OpenSettings,
  [switch]$OpenLog
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ('TaskManager.NoActivateForm' -as [type])) {
  Add-Type @'
using System;
using System.Windows.Forms;
namespace TaskManager {
  public class NoActivateForm : Form {
    protected override bool ShowWithoutActivation { get { return true; } }
  }
}
'@ -ReferencedAssemblies 'System.Windows.Forms','System.Core','System'
}

. (Join-Path $PSScriptRoot 'common.ps1')
$Root = $script:AppRoot
if (-not $TasksPath) { $TasksPath = Get-DataFile 'tasks.json' }
$script:TasksPath = $TasksPath
$script:LogPath = Get-DataFile 'task-log.json'

$RecurringLib = Join-Path $PSScriptRoot 'recurring-lib.ps1'
if (Test-Path $RecurringLib) { . $RecurringLib }
$AiLib = Join-Path $PSScriptRoot 'ai-lib.ps1'
if (Test-Path $AiLib) { . $AiLib }
$ScheduleLib = Join-Path $PSScriptRoot 'schedule-lib.ps1'
if (Test-Path $ScheduleLib) { . $ScheduleLib }

function Get-TasksData {
  if (-not (Test-Path $script:TasksPath)) {
    return [pscustomobject]@{ schemaVersion = 2; lastUpdated = ''; days = @() }
  }
  try {
    $raw = Get-Content -Raw -Encoding UTF8 $script:TasksPath
    if (-not $raw) { throw 'empty' }
    $data = $raw | ConvertFrom-Json
    if (-not $data.days) { $data | Add-Member -NotePropertyName days -NotePropertyValue @() -Force }
    return $data
  } catch {
    throw "任务文件读取失败：$($_.Exception.Message)"
  }
}

function Save-TasksData($data) {
  $data.lastUpdated = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
  if (Get-Command Write-JsonFileUtf8 -ErrorAction SilentlyContinue) { Write-JsonFileUtf8 $script:TasksPath $data 12 }
  else { $data | ConvertTo-Json -Depth 8 | Out-File -FilePath $script:TasksPath -Encoding UTF8 }
}

function Get-LogData {
  if (Test-Path $script:LogPath) {
    try {
      $d = Get-Content -Raw -Encoding UTF8 $script:LogPath | ConvertFrom-Json
      if (-not $d.entries) { $d | Add-Member -NotePropertyName entries -NotePropertyValue @() -Force }
      return $d
    } catch { }
  }
  return [pscustomobject]@{ schemaVersion = 1; entries = @() }
}

function Save-LogData($data) {
  if (Get-Command Write-JsonFileUtf8 -ErrorAction SilentlyContinue) { Write-JsonFileUtf8 $script:LogPath $data 8 }
  else { $data | ConvertTo-Json -Depth 8 | Out-File -FilePath $script:LogPath -Encoding UTF8 }
}

function Get-DayTasks($data, $date) {
  $day = @($data.days) | Where-Object { $_.date -eq $date } | Select-Object -First 1
  if (-not $day) { return @() }
  return @($day.tasks)
}

function Set-DayTasks($data, $date, $tasks) {
  $days = @($data.days)
  $day = $days | Where-Object { $_.date -eq $date } | Select-Object -First 1
  if (-not $day) {
    $day = [pscustomobject]@{ date = $date; tasks = @() }
    $days += $day
  }
  $day.tasks = @($tasks)
  $data.days = $days
  return $data
}

# ---------- 时间格式规范化：兼容个位数、中文、全角符号 ----------
$script:CnDigit = @{ '零'=0; '〇'=0; '一'=1; '二'=2; '两'=2; '三'=3; '四'=4; '五'=5; '六'=6; '七'=7; '八'=8; '九'=9 }

function Convert-CnNumber([string]$s) {
  $s = $s.Trim()
  if ($s -match '^\d{1,2}$') { return [int]$s }
  if ($s -eq '十') { return 10 }
  if ($s -match '^十([零〇一二两三四五六七八九])$') { return 10 + [int]$script:CnDigit[$Matches[1]] }
  if ($s -match '^([二三四五六七八九])十([零〇一二两三四五六七八九])?$') {
    $n = [int]$script:CnDigit[$Matches[1]] * 10
    if ($Matches[2]) { $n += [int]$script:CnDigit[$Matches[2]] }
    return $n
  }
  if ($s.Length -eq 1 -and $script:CnDigit.ContainsKey($s)) { return [int]$script:CnDigit[$s] }
  return $null
}

function ConvertTo-Time24([string]$text) {
  if ($null -eq $text) { return '' }
  $s = [string]$text
  if ([string]::IsNullOrWhiteSpace($s)) { return '' }

  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $s.Trim().ToCharArray()) {
    $code = [int][char]$ch
    if ($code -ge 0xFF10 -and $code -le 0xFF19) { [void]$sb.Append([char]($code - 0xFEE0)) }
    elseif ($ch -eq '：' -or $ch -eq '∶' -or $ch -eq '；' -or $ch -eq ';') { [void]$sb.Append(':') }
    else { [void]$sb.Append($ch) }
  }
  $s = ($sb.ToString() -replace '\s+','').Replace('点整','点').Replace('时整','时')

  if ($s -match '^(\d{1,2}):(\d{1,2})$') {
    $h = [int]$Matches[1]; $m = [int]$Matches[2]
    if ($h -le 23 -and $m -le 59) { return ('{0:00}:{1:00}' -f $h, $m) }
    return $null
  }

  $period = $null
  if ($s -match '^(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上|夜里)') {
    $period = $Matches[1]
    $s = $s.Substring($Matches[1].Length)
  }

  $h = $null; $m = $null

  # 形式一：时段词 + 数字冒号，如「早上9:10」「下午3：05」「晚上8；30」
  if ($s -match '^(\d{1,2}):(\d{1,2})$') {
    $h = [int]$Matches[1]; $m = [int]$Matches[2]
  } else {
    # 形式二：数字/中文 + 点/时 + 分钟，如「下午3点半」
    $rest = ''
    if ($s -match '^(\d{1,2})(点|时)') {
      $h = [int]$Matches[1]; $rest = $s.Substring($Matches[0].Length)
    } elseif ($s -match '^([零〇一二两三四五六七八九十]{1,3})(点|时)') {
      $h = Convert-CnNumber $Matches[1]; $rest = $s.Substring($Matches[0].Length)
    }
    if ($null -ne $h) {
      $m = 0
      if ($rest -match '^半$') { $m = 30 }
      elseif ($rest -match '^(\d{1,2})分?$') { $m = [int]$Matches[1] }
      elseif ($rest -match '^([零〇一二两三四五六七八九十]{1,3})分?$') { $m = Convert-CnNumber $Matches[1] }
      elseif ($rest -ne '') { return $null }
    }
  }
  if ($null -eq $h -or $null -eq $m -or $h -gt 23 -or $m -gt 59) { return $null }

  if ($period) {
    if ($period -in @('下午','傍晚','晚上','夜里') -and $h -lt 12) { $h += 12 }
    elseif ($period -in @('凌晨','早上','早晨','上午') -and $h -eq 12) { $h = 0 }
    elseif ($period -eq '中午' -and $h -ge 1 -and $h -le 5) { $h += 12 }
    # 晚上/夜里 12 点按次日 00:00；中午 11 点保持 11:00
    if ($period -in @('晚上','夜里') -and $h -eq 12) { $h = 0 }
  }
  return ('{0:00}:{1:00}' -f $h, $m)
}

# ---------- 排序：按开始时间；长期任务排期生成的「全天」任务固定放在末尾 ----------
function Get-StartKey($task) {
  if ($task.allDay -or [string]$task.start -eq '全天') { return 'ZZZZ' }
  $n = ConvertTo-Time24 ([string]$task.start)
  if ($null -eq $n -or -not $n) { return '99:99' }
  return [string]$n
}

function Sort-TaskList($tasks) {
  return @($tasks | Sort-Object -Property `
    @{ Expression = { Get-StartKey $_ }; Ascending = $true },
    @{ Expression = { [string]$_.content }; Ascending = $true })
}

# ---------- 保存任务时保留原始记录中的来源元数据 ----------
# 界面表格只承载可视/可编辑字段；sourceId、sourceDate、assignedIndex 等字段必须从加载时的原始任务对象
# （保存在 DataGridViewRow.Tag 中）继承，否则每周任务去重失效会被重复生成、长期任务进度统计失真。
function Merge-TaskRecord {
  param($Base, [System.Collections.IDictionary]$Fields)
  $merged = [ordered]@{}
  if ($null -ne $Base) {
    foreach ($p in $Base.PSObject.Properties) { $merged[$p.Name] = $p.Value }
  }
  foreach ($k in $Fields.Keys) { $merged[$k] = $Fields[$k] }
  return [pscustomobject]$merged
}

# ---------- 保存成功提示（1 秒后 / 点击自动关闭） ----------
function Show-Toast {
  param([string]$Message)
  $toast = New-Object TaskManager.NoActivateForm
  $toast.FormBorderStyle = 'None'
  $toast.StartPosition = 'Manual'
  $toast.TopMost = $true
  $toast.ShowInTaskbar = $false
  $toast.BackColor = [System.Drawing.Color]::FromArgb(232, 245, 233)
  $toast.Size = New-Object System.Drawing.Size(220, 54)
  if ($script:form) {
    $x = [int]($script:form.Left + ($script:form.Width - $toast.Width) / 2)
    $y = [int]($script:form.Top + ($script:form.Height - $toast.Height) / 2)
  } else {
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $x = [int]($wa.Left + ($wa.Width - $toast.Width) / 2)
    $y = [int]($wa.Top + ($wa.Height - $toast.Height) / 2)
  }
  $toast.Location = New-Object System.Drawing.Point($x, $y)

  $lbl = New-Object System.Windows.Forms.Label
  $lbl.Text = $Message
  $lbl.Dock = 'Fill'
  $lbl.TextAlign = 'MiddleCenter'
  $lbl.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)
  $lbl.ForeColor = [System.Drawing.Color]::FromArgb(27, 94, 32)
  $toast.Controls.Add($lbl)

  $timer = New-Object System.Windows.Forms.Timer
  $timer.Interval = 1000
  $timer.Add_Tick({ $toast.Close() })
  $toast.Add_Click({ $toast.Close() })
  $lbl.Add_Click({ $toast.Close() })
  $toast.Add_Shown({ $timer.Start() })

  # 主窗体已有 Application.Run 消息循环，提示窗必须用 ShowDialog，不能嵌套 Run
  [void]$toast.ShowDialog()
  $timer.Stop(); $timer.Dispose(); $toast.Dispose()
}

if ($SelfTest) {
  $tmp = Join-Path $env:TEMP ('task-manager-test-' + [guid]::NewGuid().ToString('N') + '.json')
  $script:TasksPath = $tmp
  try {
    $cases = @(
      @{ i='9:5'; o='09:05' },
      @{ i='9：05'; o='09:05' },
      @{ i='9；5'; o='09:05' },
      @{ i='14;30'; o='14:30' },
      @{ i='下午3点'; o='15:00' },
      @{ i='下午3点半'; o='15:30' },
      @{ i='晚上8点30分'; o='20:30' },
      @{ i='上午9时30分'; o='09:30' },
      @{ i='凌晨1点'; o='01:00' },
      @{ i='中午12点'; o='12:00' },
      @{ i='中午11点'; o='11:00' },
      @{ i='中午1点'; o='13:00' },
      @{ i='晚上12点'; o='00:00' },
      @{ i='下午12点'; o='12:00' },
      @{ i='十点半'; o='10:30' },
      @{ i='三点二十分'; o='03:20' },
      @{ i='早上9:10'; o='09:10' },
      @{ i='早上9：10'; o='09:10' },
      @{ i='下午3:05'; o='15:05' },
      @{ i='晚上8；30'; o='20:30' },
      @{ i='上午11:59'; o='11:59' }
    )
    $bad = @()
    foreach ($c in $cases) {
      $got = ConvertTo-Time24 $c.i
      if ($got -ne $c.o) { $bad += "$($c.i)=>$got(期望$($c.o))" }
    }
    $test = [pscustomobject]@{ schemaVersion = 2; lastUpdated = ''; days = @() }
    $test = Set-DayTasks $test '2026-12-03' @(
      [pscustomobject]@{ content='晚'; start='15:00'; end='16:00'; done=$false },
      [pscustomobject]@{ content='早'; start='09:00'; end='10:00'; done=$true }
    )
    Save-TasksData $test
    $loaded = Get-TasksData
    $items = @(Sort-TaskList @(Get-DayTasks $loaded '2026-12-03'))
    $baseTask = [pscustomobject]@{
      content='背单词'; start='08:00'; end='08:30'; allDay=$false; done=$false
      importance='一般'; c=0.5; sourceId='w1'; sourceDate='2026-12-03'; sourceType='weekly'; scheduleKey=''; assignedIndex=2
    }
    $mergedTask = Merge-TaskRecord -Base $baseTask -Fields ([ordered]@{
      content='背单词'; start='08:00'; end='08:30'; allDay=$false; done=$true
      importance='紧急重要'; c=(Get-ImportanceCoefficient '紧急重要'); sourceType='weekly'; scheduleKey=''
    })
    $mergeKeepOk = ([string]$mergedTask.sourceId -eq 'w1' -and [string]$mergedTask.sourceDate -eq '2026-12-03' -and [int]$mergedTask.assignedIndex -eq 2 -and [double]$mergedTask.c -eq 1 -and [bool]$mergedTask.done)
    $newTask = Merge-TaskRecord -Base $null -Fields ([ordered]@{ content='新任务'; start='09:00'; end='10:00'; allDay=$false; done=$false; importance='一般'; c=0.5; sourceType=''; scheduleKey='' })
    $mergeNewOk = (-not ($newTask.PSObject.Properties.Name -contains 'sourceId') -and [double]$newTask.c -eq 0.5)
    "self_test=ok;time_errors=$($bad.Count);sorted=$($items[0].content),$($items[1].content);merge_ok=$($mergeKeepOk -and $mergeNewOk);detail=$($bad -join '|')"
  } finally {
    if (Test-Path $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
  }
  exit
}

# 与 HTML 版一致的配色
$script:ThemeBlue      = [System.Drawing.Color]::FromArgb(12, 68, 124)
$script:ThemeBlueBg    = [System.Drawing.Color]::FromArgb(230, 241, 251)
$script:ThemeLine      = [System.Drawing.Color]::FromArgb(214, 214, 214)
$script:ThemeText      = [System.Drawing.Color]::FromArgb(44, 44, 42)
$script:ThemeMuted     = [System.Drawing.Color]::FromArgb(95, 94, 90)
$script:ThemeHeaderBg  = [System.Drawing.Color]::FromArgb(250, 251, 252)
# 重要度文字色：从 settings.json 的 importancePalette.base 派生 5 档颜色（与 HTML 前端 impRamp 同一算法）
# 紧急重要 → 紧急不重要 → 不紧急重要 → 一般 → 不紧急不重要
function Get-ImportanceColor($label, [bool]$enabled) {
  if (-not $enabled) { return $script:ThemeText }
  $name = [string]$label
  $idx = -1
  if ($name -eq '紧急重要') { $idx = 0 }
  elseif ($name -eq '紧急不重要') { $idx = 1 }
  elseif ($name -eq '不紧急重要') { $idx = 2 }
  elseif ($name -eq '一般') { $idx = 3 }
  elseif ($name -eq '不紧急不重要') { $idx = 4 }
  if ($idx -lt 0) {
    $c = Get-ImportanceCoefficient $name
    if ($c -ge 1) { $idx = 0 } elseif ($c -le 0.25) { $idx = 4 } else { $idx = 3 }
  }
  $colors = @(Get-CurrentImportanceColors)
  if ($idx -ge $colors.Count) { return $script:ThemeText }
  $col = $colors[$idx]
  return [System.Drawing.Color]::FromArgb([int]$col.R, [int]$col.G, [int]$col.B)
}

$form = New-Object System.Windows.Forms.Form
$form.Text = '每日任务管理'
$form.StartPosition = 'CenterScreen'
$form.Size = New-Object System.Drawing.Size(900, 800)
$form.MinimumSize = New-Object System.Drawing.Size(820, 700)
$form.BackColor = [System.Drawing.Color]::FromArgb(245, 246, 247)

# 顶部标题条（对齐 HTML 版 header：白底 + 蓝色标题）
$headerBar = New-Object System.Windows.Forms.Panel
$headerBar.Dock = 'Top'; $headerBar.Height = 52; $headerBar.BackColor = [System.Drawing.Color]::White
$form.Controls.Add($headerBar)
$headerRule = New-Object System.Windows.Forms.Label
$headerRule.Dock = 'Bottom'; $headerRule.Height = 1; $headerRule.BackColor = $script:ThemeLine
$headerBar.Controls.Add($headerRule)
$lblBrand = New-Object System.Windows.Forms.Label
$lblBrand.Text = '每日任务提醒'
$lblBrand.Location = New-Object System.Drawing.Point(20, 12)
$lblBrand.AutoSize = $true
$lblBrand.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 15, [System.Drawing.FontStyle]::Bold)
$lblBrand.ForeColor = $script:ThemeBlue
$headerBar.Controls.Add($lblBrand)

$dtp = New-Object System.Windows.Forms.DateTimePicker
$dtp.Format = 'Short'
if ($Date -and ($Date -match '^\d{4}-\d{2}-\d{2}$')) {
  try { $dtp.Value = [datetime]::ParseExact($Date, 'yyyy-MM-dd', $null) } catch { $dtp.Value = Get-Date }
} else { $dtp.Value = Get-Date }
$dtp.Location = New-Object System.Drawing.Point(185, 12)
$dtp.Size = New-Object System.Drawing.Size(140, 28)

$lblDate = New-Object System.Windows.Forms.Label
$lblDate.Text = '日期'
$lblDate.Location = New-Object System.Drawing.Point(150, 20)
$lblDate.AutoSize = $true
$lblDate.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$chkAll = New-Object System.Windows.Forms.CheckBox
$chkAll.Text = '展开其他日期任务'
$chkAll.Location = New-Object System.Drawing.Point(340, 18)
$chkAll.AutoSize = $true
$chkAll.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$btnRecurring = New-Object System.Windows.Forms.Button
$btnRecurring.Text = '每周循环'
$btnRecurring.Location = New-Object System.Drawing.Point(505, 12)
$btnRecurring.Size = New-Object System.Drawing.Size(76, 28)
$btnRecurring.FlatStyle = 'Flat'; $btnRecurring.FlatAppearance.BorderSize = 1
$btnRecurring.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(133, 183, 235)
$btnRecurring.BackColor = $script:ThemeBlueBg; $btnRecurring.ForeColor = $script:ThemeBlue
$btnRecurring.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$btnSettings = New-Object System.Windows.Forms.Button
$btnSettings.Text = '设置'
$btnSettings.Location = New-Object System.Drawing.Point(682, 12)
$btnSettings.Size = New-Object System.Drawing.Size(64, 28)
$btnSettings.FlatStyle = 'Flat'; $btnSettings.FlatAppearance.BorderSize = 1
$btnSettings.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 205, 205)
$btnSettings.BackColor = [System.Drawing.Color]::White; $btnSettings.ForeColor = [System.Drawing.Color]::FromArgb(68, 68, 68)
$btnSettings.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = ''
$lblStatus.Location = New-Object System.Drawing.Point(752, 18)
$lblStatus.Size = New-Object System.Drawing.Size(140, 28)
$lblStatus.ForeColor = $script:ThemeMuted
$lblStatus.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)

$grpToday = New-Object System.Windows.Forms.GroupBox
$grpToday.Text = '当日任务（按开始时间排序）'
$grpToday.Location = New-Object System.Drawing.Point(16, 54)
$grpToday.Size = New-Object System.Drawing.Size(792, 300)
$grpToday.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$dgv = New-Object System.Windows.Forms.DataGridView
$dgv.Dock = 'Fill'
$dgv.AllowUserToAddRows = $false
$dgv.AllowUserToDeleteRows = $false
$dgv.RowHeadersVisible = $false
$dgv.SelectionMode = 'FullRowSelect'
$dgv.BackgroundColor = [System.Drawing.Color]::White
$dgv.BorderStyle = 'None'
$dgv.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$dgv.ColumnHeadersHeight = 30
[void]$dgv.Columns.Add('content', '内容')
[void]$dgv.Columns.Add('start', '开始时间')
[void]$dgv.Columns.Add('end', '结束时间')
$allDayCol = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$allDayCol.Name = 'allDay'; $allDayCol.HeaderText = '全天'
[void]$dgv.Columns.Add($allDayCol)
$chkCol = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$chkCol.Name = 'done'; $chkCol.HeaderText = '完成'
[void]$dgv.Columns.Add($chkCol)
$dgv.Columns['content'].Width = 360
$dgv.Columns['start'].Width = 100
$dgv.Columns['end'].Width = 100
$dgv.Columns['allDay'].Width = 60
$dgv.Columns['done'].Width = 70
[void]$dgv.Columns.Add('importance', '重要度')
[void]$dgv.Columns.Add('sourceType', '来源')
[void]$dgv.Columns.Add('scheduleKey', '排期键')
$dgv.Columns['importance'].Width = 100
$dgv.Columns['sourceType'].Visible = $false
$dgv.Columns['scheduleKey'].Visible = $false
foreach ($c in @('content','start','end','allDay','done','importance','sourceType','scheduleKey')) { $dgv.Columns[$c].SortMode = 'NotSortable' }
$grpToday.Controls.Add($dgv)

$grpInput = New-Object System.Windows.Forms.GroupBox
$grpInput.Text = '添加任务 / 批量操作'
$grpInput.Location = New-Object System.Drawing.Point(16, 364)
$grpInput.Size = New-Object System.Drawing.Size(792, 112)
$grpInput.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$txtContent = New-Object System.Windows.Forms.TextBox
$txtContent.Location = New-Object System.Drawing.Point(16, 30)
$txtContent.Size = New-Object System.Drawing.Size(350, 28)
$txtContent.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$txtStart = New-Object System.Windows.Forms.TextBox
$txtStart.Location = New-Object System.Drawing.Point(380, 30)
$txtStart.Size = New-Object System.Drawing.Size(80, 28)
$txtStart.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$txtEnd = New-Object System.Windows.Forms.TextBox
$txtEnd.Location = New-Object System.Drawing.Point(472, 30)
$txtEnd.Size = New-Object System.Drawing.Size(80, 28)
$txtEnd.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

# 次要按钮统一样式辅助函数
function Set-SecondaryButton($b) {
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 1
  $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 205, 205)
  $b.BackColor = [System.Drawing.Color]::White; $b.ForeColor = [System.Drawing.Color]::FromArgb(68, 68, 68)
  $b.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
}
function Set-PrimaryButton($b) {
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 1
  $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(133, 183, 235)
  $b.BackColor = $script:ThemeBlueBg; $b.ForeColor = $script:ThemeBlue
  $b.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)
}
# 保存类按钮：颜色/亮度与设置窗口「保存设置」完全一致
function Set-SaveButton($b) {
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0
  $b.BackColor = $script:ThemeBlue; $b.ForeColor = [System.Drawing.Color]::White
  $b.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)
}

$btnAdd = New-Object System.Windows.Forms.Button
$btnAdd.Text = '添加'; $btnAdd.Location = New-Object System.Drawing.Point(570, 28)
$btnAdd.Size = New-Object System.Drawing.Size(70, 32); Set-PrimaryButton $btnAdd

$btnDelete = New-Object System.Windows.Forms.Button
$btnDelete.Text = '删除选中'; $btnDelete.Location = New-Object System.Drawing.Point(650, 28)
$btnDelete.Size = New-Object System.Drawing.Size(80, 32); Set-SecondaryButton $btnDelete

$btnSave = New-Object System.Windows.Forms.Button
$btnSave.Text = '保存'; $btnSave.Location = New-Object System.Drawing.Point(740, 28)
$btnSave.Size = New-Object System.Drawing.Size(56, 32); Set-SaveButton $btnSave

$btnBulk = New-Object System.Windows.Forms.Button
$btnBulk.Text = '一键完成'; $btnBulk.Location = New-Object System.Drawing.Point(16, 66)
$btnBulk.Size = New-Object System.Drawing.Size(110, 32); Set-SecondaryButton $btnBulk

$btnClear = New-Object System.Windows.Forms.Button
$btnClear.Text = '清空已完成'; $btnClear.Location = New-Object System.Drawing.Point(136, 66)
$btnClear.Size = New-Object System.Drawing.Size(110, 32); Set-SecondaryButton $btnClear

$btnLog = New-Object System.Windows.Forms.Button
$btnLog.Text = '任务日志'; $btnLog.Location = New-Object System.Drawing.Point(256, 66)
$btnLog.Size = New-Object System.Drawing.Size(100, 32); Set-SecondaryButton $btnLog

$grpInput.Controls.Add($txtContent); $grpInput.Controls.Add($txtStart); $grpInput.Controls.Add($txtEnd)
$grpInput.Controls.Add($btnAdd); $grpInput.Controls.Add($btnDelete); $grpInput.Controls.Add($btnSave)
$grpInput.Controls.Add($btnBulk); $grpInput.Controls.Add($btnClear); $grpInput.Controls.Add($btnLog)

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Text = '时间支持 9:5 / 09：05 / 早上9:10 / 下午3点半 / 晚上8点30分，自动转为 HH:mm；改动后请点「保存」'
$lblHint.Location = New-Object System.Drawing.Point(16, 482)
$lblHint.AutoSize = $true
$lblHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$lblHint.ForeColor = $script:ThemeMuted

$grpAll = New-Object System.Windows.Forms.GroupBox
$grpAll.Text = '其他日期任务（双击行跳转到该日期）'
$grpAll.Location = New-Object System.Drawing.Point(16, 506)
$grpAll.Size = New-Object System.Drawing.Size(792, 160)
$grpAll.Visible = $false
$grpAll.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)

$dgvAll = New-Object System.Windows.Forms.DataGridView
$dgvAll.Dock = 'Fill'; $dgvAll.AllowUserToAddRows = $false; $dgvAll.AllowUserToDeleteRows = $false
$dgvAll.ReadOnly = $true; $dgvAll.RowHeadersVisible = $false
$dgvAll.SelectionMode = 'FullRowSelect'
$dgvAll.BackgroundColor = [System.Drawing.Color]::White; $dgvAll.BorderStyle = 'None'
$dgvAll.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
[void]$dgvAll.Columns.Add('date', '日期'); [void]$dgvAll.Columns.Add('content', '内容')
[void]$dgvAll.Columns.Add('start', '开始时间'); [void]$dgvAll.Columns.Add('end', '结束时间')
[void]$dgvAll.Columns.Add('done', '完成')
$dgvAll.Columns['date'].Width = 110; $dgvAll.Columns['content'].Width = 340
$dgvAll.Columns['start'].Width = 100; $dgvAll.Columns['end'].Width = 100; $dgvAll.Columns['done'].Width = 70
$grpAll.Controls.Add($dgvAll)

$headerBar.Controls.Add($lblDate); $headerBar.Controls.Add($dtp); $headerBar.Controls.Add($chkAll)
$headerBar.Controls.Add($btnRecurring); $headerBar.Controls.Add($btnSettings); $headerBar.Controls.Add($lblStatus)

# ===== 单窗口多标签：先建底部操作条与标签容器，再把原「任务管理」控件移入「每日任务」标签页 =====
$footerBar = New-Object System.Windows.Forms.Panel
$footerBar.Dock = 'Bottom'; $footerBar.Height = 50; $footerBar.BackColor = [System.Drawing.Color]::White
$form.Controls.Add($footerBar)
$footerRule = New-Object System.Windows.Forms.Label
$footerRule.Dock = 'Top'; $footerRule.Height = 1; $footerRule.BackColor = $script:ThemeLine
$footerBar.Controls.Add($footerRule)

$mainTabs = New-Object System.Windows.Forms.TabControl
$mainTabs.Dock = 'Fill'
$mainTabs.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$form.Controls.Add($mainTabs)
$mainTabs.BringToFront()
$tabDaily = New-Object System.Windows.Forms.TabPage('任务管理')
$tabDaily.BackColor = [System.Drawing.Color]::White
$tabDaily.AutoScroll = $true
[void]$mainTabs.TabPages.Add($tabDaily)
$tabDaily.Controls.Add($grpToday); $tabDaily.Controls.Add($grpInput)
$tabDaily.Controls.Add($lblHint); $tabDaily.Controls.Add($grpAll)

# 统一 DataGridView 表头样式（对齐 HTML 表头浅底 + 蓝字）
foreach ($g in @($dgv, $dgvAll)) {
  $g.EnableHeadersVisualStyles = $false
  $g.ColumnHeadersDefaultCellStyle.BackColor = $script:ThemeHeaderBg
  $g.ColumnHeadersDefaultCellStyle.ForeColor = $script:ThemeBlue
  $g.ColumnHeadersDefaultCellStyle.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9, [System.Drawing.FontStyle]::Bold)
  $g.ColumnHeadersBorderStyle = 'Single'
  $g.AlternatingRowsDefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(250, 251, 252)
}

$script:InitializeRuleTabs = {
  # 将原独立窗口「循环任务 · 长期任务 · AI 识别 · 定时闹钟」的标签页
  # 合并进主窗口的 $mainTabs，实现「任务管理 + 循环/长期」单窗口。
  $data = Get-RecurringData
  $tabs = $mainTabs

  # ==================== 每周循环 ====================
  $tabWeekly = New-Object System.Windows.Forms.TabPage('每周循环')
  [void]$tabs.TabPages.Add($tabWeekly)
  $script:tabWeekly = $tabWeekly

  $lblTip = New-Object System.Windows.Forms.Label
  $lblTip.Text = '按指定星期自动生成任务；常驻进程在对应星期自动创建，同一规则同一天只生成一次。'
  $lblTip.Location = New-Object System.Drawing.Point(16, 12); $lblTip.AutoSize = $true
  $lblTip.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $lblTip.ForeColor = $script:ThemeMuted
  $tabWeekly.Controls.Add($lblTip)

  $wTxtContent = New-Object System.Windows.Forms.TextBox
  $wTxtContent.Location = New-Object System.Drawing.Point(16, 42); $wTxtContent.Size = New-Object System.Drawing.Size(240, 28)
  $wTxtContent.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabWeekly.Controls.Add($wTxtContent)
  $wTxtStart = New-Object System.Windows.Forms.TextBox
  $wTxtStart.Location = New-Object System.Drawing.Point(266, 42); $wTxtStart.Size = New-Object System.Drawing.Size(80, 28)
  $wTxtStart.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabWeekly.Controls.Add($wTxtStart)
  $wTxtEnd = New-Object System.Windows.Forms.TextBox
  $wTxtEnd.Location = New-Object System.Drawing.Point(352, 42); $wTxtEnd.Size = New-Object System.Drawing.Size(80, 28)
  $wTxtEnd.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabWeekly.Controls.Add($wTxtEnd)
  $lblWeek = New-Object System.Windows.Forms.Label
  $lblWeek.Text = '星期'; $lblWeek.Location = New-Object System.Drawing.Point(446, 46); $lblWeek.AutoSize = $true
  $lblWeek.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabWeekly.Controls.Add($lblWeek)
  $dayChecks = @()
  $dayNames = @('一','二','三','四','五','六','日')
  for ($i = 0; $i -lt 7; $i++) {
    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Text = $dayNames[$i]; $cb.Location = New-Object System.Drawing.Point((486 + $i * 42), 44); $cb.AutoSize = $true
    $cb.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
    $tabWeekly.Controls.Add($cb); $dayChecks += $cb
  }
  $btnAddRule = New-Object System.Windows.Forms.Button
  $btnAddRule.Text = '添加规则'; $btnAddRule.Location = New-Object System.Drawing.Point(16, 82); $btnAddRule.Size = New-Object System.Drawing.Size(100, 32)
  Set-SecondaryButton $btnAddRule; $tabWeekly.Controls.Add($btnAddRule)
  $btnDelRule = New-Object System.Windows.Forms.Button
  $btnDelRule.Text = '删除选中'; $btnDelRule.Location = New-Object System.Drawing.Point(124, 82); $btnDelRule.Size = New-Object System.Drawing.Size(100, 32)
  Set-SecondaryButton $btnDelRule; $tabWeekly.Controls.Add($btnDelRule)
  $btnGenSelected = New-Object System.Windows.Forms.Button
  $btnGenSelected.Text = '生成到选中日期'; $btnGenSelected.Location = New-Object System.Drawing.Point(232, 82); $btnGenSelected.Size = New-Object System.Drawing.Size(130, 32)
  Set-SecondaryButton $btnGenSelected; $tabWeekly.Controls.Add($btnGenSelected)
  $lblGenHint = New-Object System.Windows.Forms.Label
  $lblGenHint.Text = '（忽略星期匹配，手动补生成；仍按来源去重）'
  $lblGenHint.Location = New-Object System.Drawing.Point(370, 88); $lblGenHint.AutoSize = $true
  $lblGenHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblGenHint.ForeColor = $script:ThemeMuted
  $tabWeekly.Controls.Add($lblGenHint)

  $dgvRules = New-Object System.Windows.Forms.DataGridView
  $dgvRules.Location = New-Object System.Drawing.Point(16, 124); $dgvRules.Size = New-Object System.Drawing.Size(788, 330)
  $dgvRules.AllowUserToAddRows = $false; $dgvRules.AllowUserToDeleteRows = $false
  $dgvRules.RowHeadersVisible = $false; $dgvRules.SelectionMode = 'FullRowSelect'
  $dgvRules.BackgroundColor = [System.Drawing.Color]::White; $dgvRules.BorderStyle = 'None'
  $dgvRules.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  [void]$dgvRules.Columns.Add('id', 'id')
  [void]$dgvRules.Columns.Add('content', '内容')
  [void]$dgvRules.Columns.Add('start', '开始时间')
  [void]$dgvRules.Columns.Add('end', '结束时间')
  [void]$dgvRules.Columns.Add('days', '星期')
  $enCol = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
  $enCol.Name = 'enabled'; $enCol.HeaderText = '启用'
  [void]$dgvRules.Columns.Add($enCol)
  [void]$dgvRules.Columns.Add('lastCreatedDate', '上次生成日期')
  [void]$dgvRules.Columns.Add('weekdaysRaw', 'weekdaysRaw')
  $dgvRules.Columns['id'].Visible = $false
  $dgvRules.Columns['weekdaysRaw'].Visible = $false
  $dgvRules.Columns['content'].Width = 260; $dgvRules.Columns['start'].Width = 90
  $dgvRules.Columns['end'].Width = 90; $dgvRules.Columns['days'].Width = 170
  $dgvRules.Columns['enabled'].Width = 60; $dgvRules.Columns['lastCreatedDate'].Width = 110
  foreach ($c in $dgvRules.Columns) { $c.SortMode = 'NotSortable' }
  $tabWeekly.Controls.Add($dgvRules)

  function Load-RuleRows {
    $dgvRules.Rows.Clear()
    foreach ($r in @($data.weekly)) {
      [void]$dgvRules.Rows.Add([string]$r.id, [string]$r.content, [string]$r.start, [string]$r.end,
        (Format-Weekdays $r.weekdays), [bool]$r.enabled, [string]$r.lastCreatedDate, (@($r.weekdays) -join ','))
    }
  }
  Load-RuleRows

  # ==================== 长期任务 ====================
  $tabLong = New-Object System.Windows.Forms.TabPage('长期任务')
  [void]$tabs.TabPages.Add($tabLong)
  $lblLongTip = New-Object System.Windows.Forms.Label
  $lblLongTip.Text = '按各日期的忙碌程度排期：逐条选取忙碌度最小的可用日期分配；生成任务标记为全天，排在任务列表末尾。'
  $lblLongTip.Location = New-Object System.Drawing.Point(16, 10); $lblLongTip.AutoSize = $true
  $lblLongTip.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblLongTip.ForeColor = $script:ThemeMuted
  $tabLong.Controls.Add($lblLongTip)

  $txtLContent = New-Object System.Windows.Forms.TextBox
  $txtLContent.Location = New-Object System.Drawing.Point(16, 42); $txtLContent.Size = New-Object System.Drawing.Size(230, 28)
  $txtLContent.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $tabLong.Controls.Add($txtLContent)
  $txtLStart = New-Object System.Windows.Forms.TextBox
  $txtLStart.Location = New-Object System.Drawing.Point(254, 42); $txtLStart.Size = New-Object System.Drawing.Size(110, 28)
  $txtLStart.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $tabLong.Controls.Add($txtLStart)
  $txtLEnd = New-Object System.Windows.Forms.TextBox
  $txtLEnd.Location = New-Object System.Drawing.Point(372, 42); $txtLEnd.Size = New-Object System.Drawing.Size(110, 28)
  $txtLEnd.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $tabLong.Controls.Add($txtLEnd)
  $lblLCount = New-Object System.Windows.Forms.Label
  $lblLCount.Text = '数量'; $lblLCount.Location = New-Object System.Drawing.Point(490, 46); $lblLCount.AutoSize = $true
  $lblLCount.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $tabLong.Controls.Add($lblLCount)
  $nudLCount = New-Object System.Windows.Forms.NumericUpDown
  $nudLCount.Minimum = 1; $nudLCount.Maximum = 365; $nudLCount.Value = 1
  $nudLCount.Location = New-Object System.Drawing.Point(528, 43); $nudLCount.Size = New-Object System.Drawing.Size(60, 28)
  $tabLong.Controls.Add($nudLCount)
  $cmbLImportance = New-Object System.Windows.Forms.ComboBox
  $cmbLImportance.DropDownStyle = 'DropDownList'
  $cmbLImportance.Location = New-Object System.Drawing.Point(598, 42); $cmbLImportance.Size = New-Object System.Drawing.Size(120, 28)
  foreach ($o in (Get-ImportanceOptions)) { [void]$cmbLImportance.Items.Add([string]$o.label) }
  $cmbLImportance.SelectedItem = '一般'
  $cmbLImportance.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabLong.Controls.Add($cmbLImportance)

  # 「允许加入星期」双向联动：程序化修改用 lSyncing 守卫，避免 CheckedChanged/SelectedIndexChanged 循环
  $chkLUse = New-Object System.Windows.Forms.CheckBox
  $chkLUse.Text = '允许加入星期'; $chkLUse.Location = New-Object System.Drawing.Point(16, 84); $chkLUse.AutoSize = $true
  $chkLUse.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabLong.Controls.Add($chkLUse)
  $cmbLMode = New-Object System.Windows.Forms.ComboBox
  $cmbLMode.DropDownStyle = 'DropDownList'
  $cmbLMode.Location = New-Object System.Drawing.Point(140, 80); $cmbLMode.Size = New-Object System.Drawing.Size(100, 28)
  foreach ($m in @('全周','工作日','周末','自定义')) { [void]$cmbLMode.Items.Add($m) }
  $cmbLMode.SelectedItem = '全周'; $cmbLMode.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabLong.Controls.Add($cmbLMode)
  $lblLCustom = New-Object System.Windows.Forms.Label
  $lblLCustom.Text = '星期'; $lblLCustom.Location = New-Object System.Drawing.Point(250, 88); $lblLCustom.AutoSize = $true
  $lblLCustom.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblLCustom.ForeColor = $script:ThemeMuted
  $tabLong.Controls.Add($lblLCustom)
  $lDayChecks = @()
  for ($i = 0; $i -lt 7; $i++) {
    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Text = $dayNames[$i]; $cb.Location = New-Object System.Drawing.Point((298 + $i * 40), 86); $cb.AutoSize = $true
    $cb.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
    $tabLong.Controls.Add($cb); $lDayChecks += $cb
  }
  $script:lSyncing = $false
  function Get-LCheckedDays {
    $nums = @()
    for ($i = 0; $i -lt 7; $i++) { if ($lDayChecks[$i].Checked) { $nums += ($i + 1) } }
    return $nums
  }
  function Set-LCheckedDays($nums) {
    for ($i = 0; $i -lt 7; $i++) { $lDayChecks[$i].Checked = (@($nums) -contains ($i + 1)) }
  }
  $chkLUse.Add_CheckedChanged({
    if ($script:lSyncing) { return }
    $script:lSyncing = $true
    try {
      if ($chkLUse.Checked) {
        Set-LCheckedDays @(1,2,3,4,5,6,7)
        $cmbLMode.SelectedItem = '自定义'
      } else {
        # 用户确认：取消「允许加入星期」时清空已选星期
        Set-LCheckedDays @()
        $cmbLMode.SelectedItem = '全周'
      }
    } finally { $script:lSyncing = $false }
  })
  foreach ($box in $lDayChecks) {
    $box.Add_CheckedChanged({
      if ($script:lSyncing) { return }
      $script:lSyncing = $true
      try {
        $checked = @(Get-LCheckedDays)
        if ($checked.Count -gt 0) {
          if (-not $chkLUse.Checked) { $chkLUse.Checked = $true }
          $cmbLMode.SelectedItem = '自定义'
        } else {
          if ($chkLUse.Checked) { $chkLUse.Checked = $false }
          $cmbLMode.SelectedItem = '全周'
        }
      } finally { $script:lSyncing = $false }
    })
  }
  $cmbLMode.Add_SelectedIndexChanged({
    if ($script:lSyncing) { return }
    $script:lSyncing = $true
    try {
      $mode = [string]$cmbLMode.SelectedItem
      if ($mode -eq '全周') {
        $chkLUse.Checked = $false
        Set-LCheckedDays @()
      } else {
        $chkLUse.Checked = $true
        if ($mode -eq '工作日') { Set-LCheckedDays @(1,2,3,4,5) }
        elseif ($mode -eq '周末') { Set-LCheckedDays @(6,7) }
        elseif (@(Get-LCheckedDays).Count -eq 0) { Set-LCheckedDays @(1,2,3,4,5,6,7) }
      }
    } finally { $script:lSyncing = $false }
  })
  $btnLAdd = New-Object System.Windows.Forms.Button
  $btnLAdd.Text = '添加'; $btnLAdd.Location = New-Object System.Drawing.Point(16, 120); $btnLAdd.Size = New-Object System.Drawing.Size(80, 30)
  Set-SecondaryButton $btnLAdd; $tabLong.Controls.Add($btnLAdd)
  $btnLUpdate = New-Object System.Windows.Forms.Button
  $btnLUpdate.Text = '更新选中'; $btnLUpdate.Location = New-Object System.Drawing.Point(104, 120); $btnLUpdate.Size = New-Object System.Drawing.Size(90, 30)
  Set-SecondaryButton $btnLUpdate; $tabLong.Controls.Add($btnLUpdate)
  $btnLDel = New-Object System.Windows.Forms.Button
  $btnLDel.Text = '删除选中'; $btnLDel.Location = New-Object System.Drawing.Point(202, 120); $btnLDel.Size = New-Object System.Drawing.Size(90, 30)
  Set-SecondaryButton $btnLDel; $tabLong.Controls.Add($btnLDel)
  $btnLPlan = New-Object System.Windows.Forms.Button
  $btnLPlan.Text = '排期生成'; $btnLPlan.Location = New-Object System.Drawing.Point(300, 120); $btnLPlan.Size = New-Object System.Drawing.Size(100, 30)
  Set-PrimaryButton $btnLPlan; $tabLong.Controls.Add($btnLPlan)
  $lblLHint = New-Object System.Windows.Forms.Label
  $lblLHint.Text = '日期支持 2026-12-10 / 2026年12月10日 / 12月10日 / 12-10（缺省年份为当年）。'
  $lblLHint.Location = New-Object System.Drawing.Point(412, 126); $lblLHint.AutoSize = $true
  $lblLHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblLHint.ForeColor = $script:ThemeMuted
  $tabLong.Controls.Add($lblLHint)

  $dgvLong = New-Object System.Windows.Forms.DataGridView
  $dgvLong.Location = New-Object System.Drawing.Point(16, 158); $dgvLong.Size = New-Object System.Drawing.Size(788, 300)
  $dgvLong.AllowUserToAddRows = $false; $dgvLong.AllowUserToDeleteRows = $false
  $dgvLong.RowHeadersVisible = $false; $dgvLong.SelectionMode = 'FullRowSelect'
  $dgvLong.BackgroundColor = [System.Drawing.Color]::White; $dgvLong.BorderStyle = 'None'
  $dgvLong.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  [void]$dgvLong.Columns.Add('id', 'id')
  [void]$dgvLong.Columns.Add('content', '内容')
  [void]$dgvLong.Columns.Add('start', '开始日期')
  [void]$dgvLong.Columns.Add('end', '结束日期')
  [void]$dgvLong.Columns.Add('count', '数量(剩/总)')
  [void]$dgvLong.Columns.Add('countNum', 'countNum')
  [void]$dgvLong.Columns.Add('importance', '重要度')
  [void]$dgvLong.Columns.Add('c', '重要度权重')
  [void]$dgvLong.Columns.Add('days', '允许星期')
  [void]$dgvLong.Columns.Add('dayMode', 'dayMode')
  [void]$dgvLong.Columns.Add('weekdaysRaw', 'weekdaysRaw')
  $ltEn = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
  $ltEn.Name = 'enabled'; $ltEn.HeaderText = '启用'
  [void]$dgvLong.Columns.Add($ltEn)
  [void]$dgvLong.Columns.Add('lastScheduledDate', '最近排期')
  $dgvLong.Columns['id'].Visible = $false
  $dgvLong.Columns['c'].Visible = $false
  $dgvLong.Columns['countNum'].Visible = $false
  $dgvLong.Columns['dayMode'].Visible = $false
  $dgvLong.Columns['weekdaysRaw'].Visible = $false
  $dgvLong.Columns['content'].Width = 200; $dgvLong.Columns['start'].Width = 100; $dgvLong.Columns['end'].Width = 100
  $dgvLong.Columns['count'].Width = 78; $dgvLong.Columns['importance'].Width = 110; $dgvLong.Columns['c'].Width = 55
  $dgvLong.Columns['count'].DefaultCellStyle.Font = New-Object System.Drawing.Font('Consolas', 10)
  $dgvLong.Columns['count'].DefaultCellStyle.Alignment = 'MiddleRight'
  $dgvLong.Columns['days'].Width = 140; $dgvLong.Columns['enabled'].Width = 50; $dgvLong.Columns['lastScheduledDate'].Width = 100
  foreach ($c in $dgvLong.Columns) { $c.SortMode = 'NotSortable' }
  $tabLong.Controls.Add($dgvLong)

  function LongDaysText($r) {
    $mode = [string]$r.dayMode
    if ($mode -in @('全周','工作日','周末')) { return $mode }
    $text = Format-Weekdays $r.weekdays
    if (-not $text) { return '自定义' }
    return $text
  }
  # 数量列：剩余/总数。统计 tasks.json 全量数据中该规则的已完成数，与筛选无关。
  function Get-LongDoneCount($ruleId, $taskData) {
    $done = 0
    foreach ($d in @($taskData.days)) {
      foreach ($t in @($d.tasks)) {
        if ([string]$t.sourceType -eq 'longTerm' -and [string]$t.sourceId -eq $ruleId -and $t.done) { $done++ }
      }
    }
    # 清空已完成会归档到任务日志：归档的完成数同样计入，避免进度倒退
    foreach ($e in @((Get-LogData).entries)) {
      if ([string]$e.sourceType -eq 'longTerm' -and [string]$e.sourceId -eq $ruleId -and [bool]$e.done) { $done++ }
    }
    return $done
  }
  function Get-LongProgressText($ruleId, $total, $taskData) {
    $n = [Math]::Max(0, [int]$total)
    $done = Get-LongDoneCount $ruleId $taskData
    $remain = [Math]::Max(0, $n - $done)
    return "$remain/$n"
  }
  function Load-LongRows {
    $dgvLong.Rows.Clear()
    $taskData = Get-RecurringTasksData
    foreach ($r in @($data.longTerm)) {
      $label = Get-ImportanceLabel $r.importance
      $total = [Math]::Max(0, [int]$r.count)
      [void]$dgvLong.Rows.Add([string]$r.id, [string]$r.content, [string]$r.start, [string]$r.end,
        (Get-LongProgressText ([string]$r.id) $total $taskData), $total,
        $label, [string](Get-ImportanceCoefficient $label), (LongDaysText $r),
        [string]$r.dayMode, (@($r.weekdays) -join ','), [bool]$r.enabled, [string]$r.lastScheduledDate)
    }
  }
  Load-LongRows
  # 任务完成/删除后立即刷新数量列（保存任务时由 Save-Day 调用）
  $script:RefreshLongProgress = {
    if (-not $form -or $form.IsDisposed) { return }
    $taskData = Get-RecurringTasksData
    foreach ($row in @($dgvLong.Rows)) {
      if ($row.IsNewRow) { continue }
      $total = [Math]::Max(0, [int]$row.Cells['countNum'].Value)
      $row.Cells['count'].Value = Get-LongProgressText ([string]$row.Cells['id'].Value) $total $taskData
    }
  }
  $form.Add_Activated({ if ($script:RefreshLongProgress) { & $script:RefreshLongProgress } })

  # 选中规则时回填表单（编辑路径），同样用守卫避免联动循环
  $dgvLong.Add_SelectionChanged({
    if ($dgvLong.SelectedRows.Count -eq 0) { return }
    $row = $dgvLong.SelectedRows[0]
    $script:lSyncing = $true
    try {
      $txtLContent.Text = [string]$row.Cells['content'].Value
      $txtLStart.Text = [string]$row.Cells['start'].Value
      $txtLEnd.Text = [string]$row.Cells['end'].Value
      $total = [Math]::Max(1, [int]$row.Cells['countNum'].Value)
      $nudLCount.Value = [decimal][Math]::Min(365, $total)
      $cmbLImportance.SelectedItem = Get-ImportanceLabel $row.Cells['importance'].Value
      $wd = @()
      foreach ($part in ([string]$row.Cells['weekdaysRaw'].Value -split ',')) {
        $n = 0
        if ([int]::TryParse($part, [ref]$n) -and $n -ge 1 -and $n -le 7) { $wd += $n }
      }
      if ($wd.Count -gt 0) {
        $chkLUse.Checked = $true
        Set-LCheckedDays $wd
        $mode = [string]$row.Cells['dayMode'].Value
        if ($mode -in @('全周','工作日','周末','自定义')) { $cmbLMode.SelectedItem = $mode }
        else { $cmbLMode.SelectedItem = '自定义' }
      } else {
        $chkLUse.Checked = $false
        Set-LCheckedDays @()
        $cmbLMode.SelectedItem = '全周'
      }
    } finally { $script:lSyncing = $false }
  })

  $btnLAdd.Add_Click({
    try {
      $content = $txtLContent.Text.Trim()
      if (-not $content) { throw '请填写任务内容。' }
      $sd = ConvertTo-DateString $txtLStart.Text
      $ed = ConvertTo-DateString $txtLEnd.Text
      if (-not $sd) { throw '开始日期无法识别，支持 2026-12-10 / 12月10日 / 12-10。' }
      if (-not $ed) { throw '结束日期无法识别，支持 2026-12-10 / 12月10日 / 12-10。' }
      [datetime]$ds = $sd; [datetime]$de = $ed
      if ($de -lt $ds) { throw '结束日期不能早于开始日期。' }
      if ($chkLUse.Checked) {
        $mode = [string]$cmbLMode.SelectedItem
        $wd = @(Get-LCheckedDays)
        if ($wd.Count -eq 0) { throw '已勾选「允许加入星期」，请至少选择一个星期。' }
      } else {
        $mode = '全周'
        $wd = @()
      }
      $label = [string]$cmbLImportance.SelectedItem
      $total = [Math]::Max(0, [int]$nudLCount.Value)
      [void]$dgvLong.Rows.Add([guid]::NewGuid().ToString('N'), $content, $sd, $ed, "$total/$total", $total,
        $label, [string](Get-ImportanceCoefficient $label), (if ($wd.Count -gt 0) { Format-Weekdays $wd } else { '全周' }),
        $mode, ($wd -join ','), $true, '')
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })

  $btnLUpdate.Add_Click({
    try {
      if ($dgvLong.SelectedRows.Count -eq 0) { throw '请先选中一条长期任务。' }
      $row = $dgvLong.SelectedRows[0]
      $content = $txtLContent.Text.Trim()
      if (-not $content) { throw '请填写任务内容。' }
      $sd = ConvertTo-DateString $txtLStart.Text
      $ed = ConvertTo-DateString $txtLEnd.Text
      if (-not $sd -or -not $ed) { throw '日期无法识别。' }
      if ($chkLUse.Checked) {
        $mode = [string]$cmbLMode.SelectedItem
        $wd = @(Get-LCheckedDays)
        if ($wd.Count -eq 0) { throw '已勾选「允许加入星期」，请至少选择一个星期。' }
      } else {
        $mode = '全周'
        $wd = @()
      }
      $label = [string]$cmbLImportance.SelectedItem
      $total = [Math]::Max(0, [int]$nudLCount.Value)
      $row.Cells['content'].Value = $content
      $row.Cells['start'].Value = $sd; $row.Cells['end'].Value = $ed
      $row.Cells['countNum'].Value = $total
      $row.Cells['count'].Value = Get-LongProgressText ([string]$row.Cells['id'].Value) $total (Get-RecurringTasksData)
      $row.Cells['importance'].Value = $label
      $row.Cells['c'].Value = [string](Get-ImportanceCoefficient $label)
      $row.Cells['dayMode'].Value = $mode
      $row.Cells['weekdaysRaw'].Value = ($wd -join ',')
      $row.Cells['days'].Value = $(if ($wd.Count -gt 0) { Format-Weekdays $wd } else { '全周' })
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })

  $btnLDel.Add_Click({
    foreach ($row in @($dgvLong.SelectedRows)) { $dgvLong.Rows.Remove($row) }
  })

  $btnLPlan.Add_Click({
    try {
      $cfg = Get-Settings
      $created = Invoke-LongTermSchedule -A ([double]$cfg.busyFactorA)
      $data = Get-RecurringData
      Load-LongRows
      Load-Day
      Show-Toast "长期任务排期完成，新建 $created 条"
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })

  # ==================== AI 识别（预留模块：文段本地规则解析） ====================
  $tabAi = New-Object System.Windows.Forms.TabPage('AI 文段解析')
  [void]$tabs.TabPages.Add($tabAi)
  $lblAiTip = New-Object System.Windows.Forms.Label
  $lblAiTip.Text = '输入一段文字，自动提取摘要、关键词、时间信息并创建任务；命中自定义关键词时按绑定重要度，否则为「一般」。'
  $lblAiTip.Location = New-Object System.Drawing.Point(16, 10); $lblAiTip.AutoSize = $true
  $lblAiTip.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblAiTip.ForeColor = $script:ThemeMuted
  $tabAi.Controls.Add($lblAiTip)
  $txtAiText = New-Object System.Windows.Forms.TextBox
  $txtAiText.Multiline = $true; $txtAiText.ScrollBars = 'Vertical'
  $txtAiText.Location = New-Object System.Drawing.Point(16, 42); $txtAiText.Size = New-Object System.Drawing.Size(380, 170)
  $txtAiText.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $tabAi.Controls.Add($txtAiText)
  $btnAiParse = New-Object System.Windows.Forms.Button
  $btnAiParse.Text = '解析文段'; $btnAiParse.Location = New-Object System.Drawing.Point(16, 222); $btnAiParse.Size = New-Object System.Drawing.Size(90, 30)
  Set-SecondaryButton $btnAiParse; $tabAi.Controls.Add($btnAiParse)
  $btnAiCreate = New-Object System.Windows.Forms.Button
  $btnAiCreate.Text = '创建任务'; $btnAiCreate.Location = New-Object System.Drawing.Point(114, 222); $btnAiCreate.Size = New-Object System.Drawing.Size(90, 30)
  Set-PrimaryButton $btnAiCreate; $tabAi.Controls.Add($btnAiCreate)
  $lblAiPreview = New-Object System.Windows.Forms.Label
  $lblAiPreview.Text = '解析结果将显示在这里。'
  $lblAiPreview.Location = New-Object System.Drawing.Point(16, 264); $lblAiPreview.Size = New-Object System.Drawing.Size(380, 180)
  $lblAiPreview.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblAiPreview.ForeColor = $script:ThemeText
  $tabAi.Controls.Add($lblAiPreview)

  $lblKwTip = New-Object System.Windows.Forms.Label
  $lblKwTip.Text = '自定义关键词 → 重要度'
  $lblKwTip.Location = New-Object System.Drawing.Point(420, 42); $lblKwTip.AutoSize = $true
  $lblKwTip.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)
  $lblKwTip.ForeColor = $script:ThemeBlue; $tabAi.Controls.Add($lblKwTip)
  $txtAiKeyword = New-Object System.Windows.Forms.TextBox
  $txtAiKeyword.Location = New-Object System.Drawing.Point(420, 70); $txtAiKeyword.Size = New-Object System.Drawing.Size(150, 28)
  $txtAiKeyword.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $tabAi.Controls.Add($txtAiKeyword)
  $cmbAiImportance = New-Object System.Windows.Forms.ComboBox
  $cmbAiImportance.DropDownStyle = 'DropDownList'
  $cmbAiImportance.Location = New-Object System.Drawing.Point(580, 70); $cmbAiImportance.Size = New-Object System.Drawing.Size(120, 28)
  foreach ($o in (Get-ImportanceOptions)) { [void]$cmbAiImportance.Items.Add([string]$o.label) }
  $cmbAiImportance.SelectedItem = '一般'
  $tabAi.Controls.Add($cmbAiImportance)
  $btnAiKwAdd = New-Object System.Windows.Forms.Button
  $btnAiKwAdd.Text = '添加'; $btnAiKwAdd.Location = New-Object System.Drawing.Point(420, 106); $btnAiKwAdd.Size = New-Object System.Drawing.Size(70, 28)
  Set-SecondaryButton $btnAiKwAdd; $tabAi.Controls.Add($btnAiKwAdd)
  $btnAiKwDel = New-Object System.Windows.Forms.Button
  $btnAiKwDel.Text = '删除选中'; $btnAiKwDel.Location = New-Object System.Drawing.Point(498, 106); $btnAiKwDel.Size = New-Object System.Drawing.Size(90, 28)
  Set-SecondaryButton $btnAiKwDel; $tabAi.Controls.Add($btnAiKwDel)
  $dgvAiKw = New-Object System.Windows.Forms.DataGridView
  $dgvAiKw.Location = New-Object System.Drawing.Point(420, 144); $dgvAiKw.Size = New-Object System.Drawing.Size(380, 250)
  $dgvAiKw.AllowUserToAddRows = $false; $dgvAiKw.AllowUserToDeleteRows = $false
  $dgvAiKw.RowHeadersVisible = $false; $dgvAiKw.SelectionMode = 'FullRowSelect'
  $dgvAiKw.BackgroundColor = [System.Drawing.Color]::White; $dgvAiKw.BorderStyle = 'None'
  $dgvAiKw.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  [void]$dgvAiKw.Columns.Add('keyword', '关键词')
  [void]$dgvAiKw.Columns.Add('importance', '重要度')
  [void]$dgvAiKw.Columns.Add('c', '重要度权重')
  $dgvAiKw.Columns['c'].Visible = $false
  $dgvAiKw.Columns['keyword'].Width = 170; $dgvAiKw.Columns['importance'].Width = 120; $dgvAiKw.Columns['c'].Width = 60
  foreach ($c in $dgvAiKw.Columns) { $c.SortMode = 'NotSortable' }
  $tabAi.Controls.Add($dgvAiKw)
  $lblAiKwHint = New-Object System.Windows.Forms.Label
  $lblAiKwHint.Text = '关键词配置与规则一起点「保存规则」写入 recurring.json；未命中任何关键词时重要度为「一般」。'
  $lblAiKwHint.Location = New-Object System.Drawing.Point(420, 402); $lblAiKwHint.Size = New-Object System.Drawing.Size(380, 42)
  $lblAiKwHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblAiKwHint.ForeColor = $script:ThemeMuted
  $tabAi.Controls.Add($lblAiKwHint)

  function Load-KwRows {
    $dgvAiKw.Rows.Clear()
    foreach ($k in @($data.aiKeywords)) {
      $label = Get-ImportanceLabel $k.importance
      [void]$dgvAiKw.Rows.Add([string]$k.keyword, $label, [string](Get-ImportanceCoefficient $label))
    }
  }
  Load-KwRows
  $script:aiResult = $null
  $script:aiParsedText = ''

  $btnAiParse.Add_Click({
    try {
      if ([string]::IsNullOrWhiteSpace($txtAiText.Text)) { throw '请先输入要解析的文字。' }
      $script:aiResult = Invoke-AiParseText -Text $txtAiText.Text -FallbackDate $script:dtp.Value.ToString('yyyy-MM-dd')
      $script:aiParsedText = [string]$txtAiText.Text
      $r = $script:aiResult
      $lblAiPreview.Text = "摘要：$($r.summary)`r`n关键词：$($r.keywords -join '、')`r`n日期：$($r.date)`r`n时间：$($r.start) - $($r.end)`r`n重要度：$($r.importance)"
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })
  $btnAiCreate.Add_Click({
    try {
      if ([string]::IsNullOrWhiteSpace($txtAiText.Text)) { throw '请先输入要解析的文字。' }
      # 文段改动后重新解析，避免使用上一次的过期结果（结果存入脚本作用域，跨点击保留）
      if ($null -eq $script:aiResult -or [string]$txtAiText.Text -ne [string]$script:aiParsedText) {
        $script:aiResult = Invoke-AiParseText -Text $txtAiText.Text -FallbackDate $script:dtp.Value.ToString('yyyy-MM-dd')
        $script:aiParsedText = [string]$txtAiText.Text
      }
      $aiResult = $script:aiResult
      $content = [string]$aiResult.summary
      if ([string]::IsNullOrWhiteSpace($content)) { throw '解析结果为空，无法创建任务。' }
      $target = [string]$aiResult.date
      if (-not $target) { $target = $script:dtp.Value.ToString('yyyy-MM-dd') }
      $taskData = Get-TasksData
      $list = @(Get-DayTasks $taskData $target)
      $list += [pscustomobject]@{
        content = $content
        start   = [string]$aiResult.start
        end     = [string]$aiResult.end
        done    = $false
        importance = [string]$aiResult.importance
        c          = [double]$aiResult.c
        sourceType = 'ai'
      }
      $taskData = Set-DayTasks $taskData $target $list
      Save-TasksData $taskData
      $script:dtp.Value = [datetime]::ParseExact($target, 'yyyy-MM-dd', $null)
      Load-Day
      Show-Toast "已创建任务到 $target"
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })
  $btnAiKwAdd.Add_Click({
    $kw = $txtAiKeyword.Text.Trim()
    if (-not $kw) { return }
    $label = [string]$cmbAiImportance.SelectedItem
    [void]$dgvAiKw.Rows.Add($kw, $label, [string](Get-ImportanceCoefficient $label))
    $txtAiKeyword.Clear()
  })
  $btnAiKwDel.Add_Click({
    foreach ($row in @($dgvAiKw.SelectedRows)) { $dgvAiKw.Rows.Remove($row) }
  })

  # ==================== 课表截图识别（单视觉模型） ====================
  $tabSched = New-Object System.Windows.Forms.TabPage('课表截图识别')
  [void]$tabs.TabPages.Add($tabSched)
  $lblSchedTip = New-Object System.Windows.Forms.Label
  $lblSchedTip.Text = '选择课表截图：默认由 DeepSeek API + DeepSeek V4.1 Flash 直接识别并解析为结构化课表；也可在左侧粘贴课表文字后解析。'
  $lblSchedTip.Location = New-Object System.Drawing.Point(16, 10); $lblSchedTip.AutoSize = $true
  $lblSchedTip.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblSchedTip.ForeColor = $script:ThemeMuted
  $tabSched.Controls.Add($lblSchedTip)

  $btnSchedChoose = New-Object System.Windows.Forms.Button
  $btnSchedChoose.Text = '选择课表截图并识别…'; $btnSchedChoose.Location = New-Object System.Drawing.Point(16, 40)
  $btnSchedChoose.Size = New-Object System.Drawing.Size(144, 32)
  Set-PrimaryButton $btnSchedChoose; $tabSched.Controls.Add($btnSchedChoose)
  $lblSchedImage = New-Object System.Windows.Forms.Label
  $lblSchedImage.Text = '未选择图片'; $lblSchedImage.Location = New-Object System.Drawing.Point(164, 47)
  $lblSchedImage.Size = New-Object System.Drawing.Size(150, 22); $lblSchedImage.AutoEllipsis = $true
  $lblSchedImage.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblSchedImage.ForeColor = $script:ThemeMuted
  $tabSched.Controls.Add($lblSchedImage)

  $btnSchedConfig = New-Object System.Windows.Forms.Button
  $btnSchedConfig.Text = '模型配置'; $btnSchedConfig.Location = New-Object System.Drawing.Point(322, 40)
  $btnSchedConfig.Size = New-Object System.Drawing.Size(78, 32)
  Set-SecondaryButton $btnSchedConfig; $tabSched.Controls.Add($btnSchedConfig)
  $btnSchedConfig.Add_Click({
    try { Open-AiConfigDialog } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '模型配置') }
  })

  $lblSchedOcr = New-Object System.Windows.Forms.Label
  $lblSchedOcr.Text = '课表文字（可选：模型只输出文字时会自动二次解析；也可直接粘贴课表文字）：'
  $lblSchedOcr.Location = New-Object System.Drawing.Point(16, 82); $lblSchedOcr.AutoSize = $true
  $lblSchedOcr.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblSchedOcr.ForeColor = $script:ThemeText
  $tabSched.Controls.Add($lblSchedOcr)
  $txtSchedOcr = New-Object System.Windows.Forms.TextBox
  $txtSchedOcr.Multiline = $true; $txtSchedOcr.ScrollBars = 'Vertical'; $txtSchedOcr.AcceptsReturn = $true
  $txtSchedOcr.Location = New-Object System.Drawing.Point(16, 104); $txtSchedOcr.Size = New-Object System.Drawing.Size(380, 160)
  $txtSchedOcr.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $tabSched.Controls.Add($txtSchedOcr)

  $btnSchedParse = New-Object System.Windows.Forms.Button
  $btnSchedParse.Text = '解析文字为课表'; $btnSchedParse.Location = New-Object System.Drawing.Point(16, 274)
  $btnSchedParse.Size = New-Object System.Drawing.Size(140, 30)
  Set-SecondaryButton $btnSchedParse; $tabSched.Controls.Add($btnSchedParse)

  $dtpSchedWeek = New-Object System.Windows.Forms.DateTimePicker
  $dtpSchedWeek.Format = 'Custom'; $dtpSchedWeek.CustomFormat = 'yyyy-MM-dd'
  $dtpSchedWeek.Location = New-Object System.Drawing.Point(168, 277); $dtpSchedWeek.Size = New-Object System.Drawing.Size(104, 26)
  $dtpSchedWeek.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $todayForWeek = Get-Date
  $dowForWeek = [int]$todayForWeek.DayOfWeek; if ($dowForWeek -eq 0) { $dowForWeek = 7 }
  $dtpSchedWeek.Value = $todayForWeek.Date.AddDays(-($dowForWeek - 1))
  $tabSched.Controls.Add($dtpSchedWeek)

  $btnSchedImport = New-Object System.Windows.Forms.Button
  $btnSchedImport.Text = '导入该周任务'; $btnSchedImport.Location = New-Object System.Drawing.Point(280, 274)
  $btnSchedImport.Size = New-Object System.Drawing.Size(116, 30)
  Set-SecondaryButton $btnSchedImport; $tabSched.Controls.Add($btnSchedImport)

  $lblSchedStatus = New-Object System.Windows.Forms.Label
  $lblSchedStatus.Text = '尚未识别。默认模型：DeepSeek API + DeepSeek V4.1 Flash（deepseek-flash）；可在 HTML 版「AI 识别」页配置或测试连接。'
  $lblSchedStatus.Location = New-Object System.Drawing.Point(16, 316); $lblSchedStatus.Size = New-Object System.Drawing.Size(380, 60)
  $lblSchedStatus.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblSchedStatus.ForeColor = $script:ThemeMuted
  $tabSched.Controls.Add($lblSchedStatus)
  $script:schedStatusLabel = $lblSchedStatus

  $lblSchedResult = New-Object System.Windows.Forms.Label
  $lblSchedResult.Text = '解析结果（格式化输出）'
  $lblSchedResult.Location = New-Object System.Drawing.Point(420, 42); $lblSchedResult.AutoSize = $true
  $lblSchedResult.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)
  $lblSchedResult.ForeColor = $script:ThemeBlue; $tabSched.Controls.Add($lblSchedResult)
  $txtSchedResult = New-Object System.Windows.Forms.TextBox
  $txtSchedResult.Multiline = $true; $txtSchedResult.ReadOnly = $true; $txtSchedResult.ScrollBars = 'Both'; $txtSchedResult.WordWrap = $false
  $txtSchedResult.Location = New-Object System.Drawing.Point(420, 70); $txtSchedResult.Size = New-Object System.Drawing.Size(380, 310)
  $txtSchedResult.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $txtSchedResult.BackColor = [System.Drawing.Color]::White
  $tabSched.Controls.Add($txtSchedResult)
  $lblSchedHint = New-Object System.Windows.Forms.Label
  $lblSchedHint.Text = "每次解析结果自动保存到 $(Join-Path $script:DataDir 'schedules')（json / md / ics）。「导入该周任务」按日期框所在自然周写入任务，已存在的相同课程自动跳过。"
  $lblSchedHint.Location = New-Object System.Drawing.Point(420, 388); $lblSchedHint.Size = New-Object System.Drawing.Size(380, 54)
  $lblSchedHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblSchedHint.ForeColor = $script:ThemeMuted
  $tabSched.Controls.Add($lblSchedHint)

  $script:schedResult = $null
  $script:schedBusy = $false

  $btnSchedChoose.Add_Click({
    if ($script:schedBusy) { return }
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = '选择课表截图'
    $dlg.Filter = '图片文件|*.png;*.jpg;*.jpeg;*.webp;*.bmp;*.gif|所有文件|*.*'
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $script:schedBusy = $true
    try {
      $lblSchedImage.Text = [System.IO.Path]::GetFileName($dlg.FileName)
      $lblSchedStatus.Text = '正在调用识别模型（DeepSeek API + DeepSeek V4.1 Flash 默认 · OCR + 结构化解析），请稍候…'
      $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
      [System.Windows.Forms.Application]::DoEvents()
      $dataUrl = ConvertTo-ImageDataUrl $dlg.FileName
      $res = Invoke-ScheduleRecognize -DataUrl $dataUrl
      $sched = $res.schedule
      $formatted = $res.formattedText
      $saved = $res.saved
      if ($res.ocrText) { $txtSchedOcr.Text = $res.ocrText }
      $script:schedResult = $sched
      $txtSchedResult.Text = ($formatted -replace "`r?`n", "`r`n")
      if ($res.usedTextFallback) {
        $lblSchedStatus.Text = "识别完成（模型先输出文字，已由同一模型二次解析为课表）：共 $($sched.courses.Count) 条上课安排，结果已保存到 $($saved.json)。"
      } else {
        $lblSchedStatus.Text = "识别完成：共 $($sched.courses.Count) 条上课安排，结果已保存到 $($saved.json)。可在左侧粘贴课表文字后点「解析文字为课表」。"
      }
    } catch {
      $lblSchedStatus.Text = '识别失败：' + $_.Exception.Message
      [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '课表识别失败')
    } finally {
      $form.Cursor = [System.Windows.Forms.Cursors]::Default
      $script:schedBusy = $false
    }
  })

  $btnSchedParse.Add_Click({
    if ($script:schedBusy) { return }
    $text = $txtSchedOcr.Text.Trim()
    if (-not $text) { [System.Windows.Forms.MessageBox]::Show('请先选择课表截图识别，或把课表文字粘贴到左侧文本框中。', '提示'); return }
    $script:schedBusy = $true
    try {
      $lblSchedStatus.Text = '正在调用识别模型解析课表结构，请稍候…'
      $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
      [System.Windows.Forms.Application]::DoEvents()
      $sched = Invoke-ScheduleParse -Text $text
      $formatted = Format-ScheduleText $sched
      $saved = Save-ScheduleArtifacts -Schedule $sched -OcrText $text -FormattedText $formatted
      $script:schedResult = $sched
      $txtSchedResult.Text = ($formatted -replace "`r?`n", "`r`n")
      $lblSchedStatus.Text = "解析完成：共 $($sched.courses.Count) 条上课安排，结果已保存到 $($saved.json)。"
    } catch {
      $lblSchedStatus.Text = '解析失败：' + $_.Exception.Message
      [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '课表解析失败')
    } finally {
      $form.Cursor = [System.Windows.Forms.Cursors]::Default
      $script:schedBusy = $false
    }
  })

  $btnSchedImport.Add_Click({
    if ($null -eq $script:schedResult) { [System.Windows.Forms.MessageBox]::Show('请先识别或解析课表，再导入任务。', '提示'); return }
    try {
      $weekStart = $dtpSchedWeek.Value.ToString('yyyy-MM-dd')
      $res = Import-ScheduleToTasks -Schedule $script:schedResult -WeekStart $weekStart
      Load-Day
      try { Load-All } catch { }
      $weekInfo = if ($res.weekNo -gt 0) { "学期第 $($res.weekNo) 周" } elseif ($res.termStartDate) { '目标周早于学期起始周' } else { '未设置学期起始日，按全部周次导入' }
      $lblSchedStatus.Text = "已导入：新增 $($res.created) 条，已存在跳过 $($res.skippedExisting) 条，周次不符过滤 $($res.filteredByWeek) 条（$($res.weekStart) 这一周，$weekInfo）。"
      Show-Toast "已导入 $($res.created) 条课表任务到 $($res.weekStart) 这一周"
    } catch {
      $lblSchedStatus.Text = '导入失败：' + $_.Exception.Message
      [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '导入失败')
    }
  })

  # ==================== 定时闹钟（任务管理页末尾） ====================
  $tabAlarm = New-Object System.Windows.Forms.TabPage('定时闹钟')
  [void]$tabs.TabPages.Add($tabAlarm)
  $curSettings = Get-Settings

  $rbCountdown = New-Object System.Windows.Forms.RadioButton
  $rbCountdown.Text = '倒计时'; $rbCountdown.Location = New-Object System.Drawing.Point(16, 18)
  $rbCountdown.AutoSize = $true; $rbCountdown.Checked = $true
  $rbCountdown.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabAlarm.Controls.Add($rbCountdown)
  $nudMinutes = New-Object System.Windows.Forms.NumericUpDown
  $nudMinutes.Minimum = 1; $nudMinutes.Maximum = 1440; $nudMinutes.Value = 10
  $nudMinutes.Location = New-Object System.Drawing.Point(96, 16); $nudMinutes.Size = New-Object System.Drawing.Size(80, 28)
  $tabAlarm.Controls.Add($nudMinutes)
  $lblMin = New-Object System.Windows.Forms.Label
  $lblMin.Text = '分钟后'; $lblMin.Location = New-Object System.Drawing.Point(182, 21); $lblMin.AutoSize = $true
  $lblMin.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblMin.ForeColor = $script:ThemeMuted
  $tabAlarm.Controls.Add($lblMin)

  $rbScheduled = New-Object System.Windows.Forms.RadioButton
  $rbScheduled.Text = '每日定时'; $rbScheduled.Location = New-Object System.Drawing.Point(16, 56)
  $rbScheduled.AutoSize = $true; $rbScheduled.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabAlarm.Controls.Add($rbScheduled)
  $txtAlarmTime = New-Object System.Windows.Forms.TextBox
  $txtAlarmTime.Location = New-Object System.Drawing.Point(96, 54); $txtAlarmTime.Size = New-Object System.Drawing.Size(80, 28)
  $txtAlarmTime.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabAlarm.Controls.Add($txtAlarmTime)
  $lblTimeHint = New-Object System.Windows.Forms.Label
  $lblTimeHint.Text = 'HH:mm，也支持 9:5 / 下午3点'; $lblTimeHint.Location = New-Object System.Drawing.Point(182, 59)
  $lblTimeHint.AutoSize = $true; $lblTimeHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $lblTimeHint.ForeColor = $script:ThemeMuted
  $tabAlarm.Controls.Add($lblTimeHint)

  $btnAddAlarm = New-Object System.Windows.Forms.Button
  $btnAddAlarm.Text = '添加闹钟'; $btnAddAlarm.Location = New-Object System.Drawing.Point(300, 20)
  $btnAddAlarm.Size = New-Object System.Drawing.Size(100, 32)
  Set-SecondaryButton $btnAddAlarm; $tabAlarm.Controls.Add($btnAddAlarm)

  $dgvAlarms = New-Object System.Windows.Forms.DataGridView
  $dgvAlarms.Location = New-Object System.Drawing.Point(16, 100)
  $dgvAlarms.Size = New-Object System.Drawing.Size(788, 330)
  $dgvAlarms.AllowUserToAddRows = $false; $dgvAlarms.AllowUserToDeleteRows = $false
  $dgvAlarms.RowHeadersVisible = $false; $dgvAlarms.SelectionMode = 'FullRowSelect'
  $dgvAlarms.BackgroundColor = [System.Drawing.Color]::White; $dgvAlarms.BorderStyle = 'None'
  $dgvAlarms.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  [void]$dgvAlarms.Columns.Add('id', 'id')
  [void]$dgvAlarms.Columns.Add('type', '类型')
  [void]$dgvAlarms.Columns.Add('value', '设置')
  [void]$dgvAlarms.Columns.Add('deadline', '到期时间')
  [void]$dgvAlarms.Columns.Add('lastFiredDate', '上次触发')
  $alarmEnabledCol = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
  $alarmEnabledCol.Name = 'enabled'; $alarmEnabledCol.HeaderText = '启用'
  [void]$dgvAlarms.Columns.Add($alarmEnabledCol)
  $dgvAlarms.Columns['id'].Visible = $false
  $dgvAlarms.Columns['type'].Width = 90; $dgvAlarms.Columns['value'].Width = 100
  $dgvAlarms.Columns['deadline'].Width = 170; $dgvAlarms.Columns['lastFiredDate'].Width = 170
  $dgvAlarms.Columns['enabled'].Width = 70
  # 只允许通过按钮新增/删除、通过复选框启用/停用，防止手改文本写出非法 deadline 或伪造触发记录
  foreach ($c in @('id','type','value','deadline','lastFiredDate')) { $dgvAlarms.Columns[$c].ReadOnly = $true }
  foreach ($a in @($curSettings.alarms)) {
    [void]$dgvAlarms.Rows.Add(
      [string]$a.id,
      $(if ($a.type -eq 'countdown') { '倒计时' } else { '每日定时' }),
      [string]$a.value,
      [string]$a.deadline,
      [string]$a.lastFiredDate,
      [bool]$a.enabled
    )
  }
  $tabAlarm.Controls.Add($dgvAlarms)

  $btnDelAlarm = New-Object System.Windows.Forms.Button
  $btnDelAlarm.Text = '删除选中'; $btnDelAlarm.Location = New-Object System.Drawing.Point(16, 440)
  $btnDelAlarm.Size = New-Object System.Drawing.Size(100, 32)
  Set-SecondaryButton $btnDelAlarm; $tabAlarm.Controls.Add($btnDelAlarm)
  $btnSaveAlarm = New-Object System.Windows.Forms.Button
  $btnSaveAlarm.Text = '保存闹钟'; $btnSaveAlarm.Location = New-Object System.Drawing.Point(126, 440)
  $btnSaveAlarm.Size = New-Object System.Drawing.Size(110, 32)
  Set-SaveButton $btnSaveAlarm; $tabAlarm.Controls.Add($btnSaveAlarm)
  $lblAlarmHint = New-Object System.Windows.Forms.Label
  $lblAlarmHint.Text = '倒计时与每日定时可同时添加多条；常驻提醒进程每 15 秒检查，倒计时到期后自动停用。改动后点「保存闹钟」写入 settings.json。'
  $lblAlarmHint.Location = New-Object System.Drawing.Point(250, 447); $lblAlarmHint.AutoSize = $true
  $lblAlarmHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblAlarmHint.ForeColor = $script:ThemeMuted
  $tabAlarm.Controls.Add($lblAlarmHint)

  function Save-AlarmsFromGrid {
    $alarms = @()
    foreach ($row in @($dgvAlarms.Rows)) {
      if ($row.IsNewRow) { continue }
      $alarms += [pscustomobject]@{
        id            = [string]$row.Cells['id'].Value
        type          = $(if ([string]$row.Cells['type'].Value -eq '倒计时') { 'countdown' } else { 'scheduled' })
        value         = [string]$row.Cells['value'].Value
        deadline      = [string]$row.Cells['deadline'].Value
        lastFiredDate = [string]$row.Cells['lastFiredDate'].Value
        enabled       = [bool]$row.Cells['enabled'].Value
      }
    }
    # 只合并 alarms 字段；同时用服务端最新状态回填表格，避免旧快照覆盖常驻进程的触发记录
    $res = Set-AlarmsInSettings $alarms -PreserveFiredRuntime
    $dgvAlarms.Rows.Clear()
    foreach ($a in @($res.alarms)) {
      [void]$dgvAlarms.Rows.Add(
        [string]$a.id,
        $(if ($a.type -eq 'countdown') { '倒计时' } else { '每日定时' }),
        [string]$a.value,
        [string]$a.deadline,
        [string]$a.lastFiredDate,
        [bool]$a.enabled
      )
    }
  }
  $btnAddAlarm.Add_Click({
    try {
      if ($rbCountdown.Checked) {
        $mins = [int]$nudMinutes.Value
        $deadline = (Get-Date).AddMinutes($mins).ToString('yyyy-MM-dd HH:mm:ss')
        [void]$dgvAlarms.Rows.Add([guid]::NewGuid().ToString('N'), '倒计时', [string]$mins, $deadline, '', $true)
      } else {
        $t = ConvertTo-Time24 $txtAlarmTime.Text
        if (-not $t) { throw '请填写每日定时时间，如 9:5 / 21:30 / 下午3点。' }
        # 添加时该时间已过：记为今天已触发，避免保存后立刻补弹，次日起正常提醒
        $nowAlarm = Get-Date
        $firedToday = if ($t -le $nowAlarm.ToString('HH:mm')) { $nowAlarm.ToString('yyyy-MM-dd') } else { '' }
        [void]$dgvAlarms.Rows.Add([guid]::NewGuid().ToString('N'), '每日定时', $t, '', $firedToday, $true)
      }
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })
  $btnDelAlarm.Add_Click({
    foreach ($r in @($dgvAlarms.SelectedRows)) { $dgvAlarms.Rows.Remove($r) }
  })
  $btnSaveAlarm.Add_Click({
    try { Save-AlarmsFromGrid; [void](Start-ReminderDaemonIfNeeded); Show-Toast '闹钟已保存' }
    catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })

  # ==================== 底部按钮（合并进主窗口底部操作条） ====================
  $btnSaveRules = New-Object System.Windows.Forms.Button
  $btnSaveRules.Text = '保存规则'; $btnSaveRules.Location = New-Object System.Drawing.Point(770, 9); $btnSaveRules.Size = New-Object System.Drawing.Size(110, 32)
  Set-SaveButton $btnSaveRules
  $footerBar.Controls.Add($btnSaveRules)
  $lblFooterHint = New-Object System.Windows.Forms.Label
  $lblFooterHint.Text = '循环 / 长期 / AI 关键词修改后请点「保存规则」；闹钟在其标签页单独保存。'
  $lblFooterHint.Location = New-Object System.Drawing.Point(16, 16); $lblFooterHint.AutoSize = $true
  $lblFooterHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblFooterHint.ForeColor = $script:ThemeMuted
  $footerBar.Controls.Add($lblFooterHint)

  $btnAddRule.Add_Click({
    try {
      $content = $wTxtContent.Text.Trim()
      if (-not $content) { throw '请填写任务内容。' }
      $s = ConvertTo-Time24 $wTxtStart.Text
      $e = ConvertTo-Time24 $wTxtEnd.Text
      if ($null -eq $s) { throw '开始时间无法识别，支持 9:5 / 下午3点半 等格式。' }
      if ($null -eq $e) { throw '结束时间无法识别，支持 9:5 / 下午3点半 等格式。' }
      $wd = @()
      for ($i = 0; $i -lt 7; $i++) { if ($dayChecks[$i].Checked) { $wd += ($i + 1) } }
      if ($wd.Count -eq 0) { throw '请至少选择一个星期。' }
      [void]$dgvRules.Rows.Add([guid]::NewGuid().ToString('N'), $content, $s, $e, (Format-Weekdays $wd), $true, '', ($wd -join ','))
      $wTxtContent.Clear(); $wTxtStart.Clear(); $wTxtEnd.Clear()
      foreach ($cb in $dayChecks) { $cb.Checked = $false }
      $wTxtContent.Focus()
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })
  $btnDelRule.Add_Click({
    foreach ($row in @($dgvRules.SelectedRows)) { $dgvRules.Rows.Remove($row) }
  })
  $btnGenSelected.Add_Click({
    try {
      $dateStr = $script:dtp.Value.ToString('yyyy-MM-dd')
      [void](Invoke-WeeklyMaterialize -DateStr $dateStr -Automatic $false)
      Load-Day
      Show-Toast "已生成到 $dateStr"
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })
  $btnSaveRules.Add_Click({
    try {
      $weekly = @()
      foreach ($row in @($dgvRules.Rows)) {
        if ($row.IsNewRow) { continue }
        # 星期列显示的是中文“周一 周三”，必须从隐藏的原始数字列读取，避免正则取不到数字导致全部规则被存成空星期
        $dayNums = @()
        $rawDays = [string]$row.Cells['weekdaysRaw'].Value
        if ($rawDays) {
          foreach ($part in ($rawDays -split ',')) {
            $n = 0
            if ([int]::TryParse($part.Trim(), [ref]$n) -and $n -ge 1 -and $n -le 7 -and ($dayNums -notcontains $n)) { $dayNums += $n }
          }
        }
        if ($dayNums.Count -eq 0) {
          $dayText = [string]$row.Cells['days'].Value
          $dayChars = @('一','二','三','四','五','六','日')
          foreach ($m in [regex]::Matches($dayText, '[一二三四五六日]')) {
            $idx = [array]::IndexOf($dayChars, [string]$m.Value) + 1
            if ($idx -ge 1 -and $idx -le 7 -and ($dayNums -notcontains $idx)) { $dayNums += $idx }
          }
        }
        $weekly += [pscustomobject]@{
          id = [string]$row.Cells['id'].Value; content = [string]$row.Cells['content'].Value
          start = [string]$row.Cells['start'].Value; end = [string]$row.Cells['end'].Value
          weekdays = @($dayNums); enabled = [bool]$row.Cells['enabled'].Value
          lastCreatedDate = [string]$row.Cells['lastCreatedDate'].Value
        }
      }
      $longTerm = @()
      foreach ($row in @($dgvLong.Rows)) {
        if ($row.IsNewRow) { continue }
        $mode = [string]$row.Cells['dayMode'].Value
        $rawDays = [string]$row.Cells['weekdaysRaw'].Value
        $wd = @()
        foreach ($part in ($rawDays -split ',')) {
          $n = 0
          if ([int]::TryParse($part, [ref]$n) -and $n -ge 1 -and $n -le 7) { $wd += $n }
        }
        $label = Get-ImportanceLabel $row.Cells['importance'].Value
        $longTerm += [pscustomobject]@{
          id = [string]$row.Cells['id'].Value; content = [string]$row.Cells['content'].Value
          start = [string]$row.Cells['start'].Value; end = [string]$row.Cells['end'].Value
          count = [Math]::Max(0, [int]$row.Cells['countNum'].Value); importance = $label
          c = Get-ImportanceCoefficient $label; dayMode = $mode; weekdays = @($wd)
          enabled = [bool]$row.Cells['enabled'].Value
          lastScheduledDate = [string]$row.Cells['lastScheduledDate'].Value
        }
      }
      $keywords = @()
      foreach ($row in @($dgvAiKw.Rows)) {
        if ($row.IsNewRow) { continue }
        $kw = [string]$row.Cells['keyword'].Value
        if (-not $kw) { continue }
        $label = Get-ImportanceLabel $row.Cells['importance'].Value
        $keywords += [pscustomobject]@{ keyword = $kw; importance = $label; c = Get-ImportanceCoefficient $label }
      }
      $data.weekly = @($weekly); $data.longTerm = @($longTerm); $data.aiKeywords = @($keywords)
      Save-RecurringData $data
      Show-Toast '规则已保存（含长期任务与 AI 关键词）'
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
  })

}

function Set-DlgPaletteBase([string]$Base) {
  $Base = ([string]$Base).Trim().ToUpper()
  if ($Base -notmatch '^#[0-9A-F]{6}$') { $Base = '#DE7A63' }
  $script:dlgPaletteBase = $Base
  $cols = @(Get-ImportancePaletteColors $Base)
  if ($script:dlgPaletteLabels) {
    for ($i = 0; $i -lt $script:dlgPaletteLabels.Count -and $i -lt $cols.Count; $i++) {
      $c = $cols[$i]
      $script:dlgPaletteLabels[$i].ForeColor = [System.Drawing.Color]::FromArgb([int]$c.R, [int]$c.G, [int]$c.B)
    }
  }
  $presetNames = @{
    '#DE7A63' = '朱砂'; '#D9A84E' = '琥珀'; '#7DB98D' = '松绿'
    '#7FA3D4' = '黛蓝'; '#B08CD4' = '藕紫'; '#6DBDB8' = '青瓷'
  }
  $isPreset = $presetNames.ContainsKey($Base)
  if ($script:dlgPaletteButtons) {
    foreach ($b in $script:dlgPaletteButtons) {
      $tag = [string]$b.Tag
      $active = if ($tag -eq 'custom') { -not $isPreset } else { $tag -ieq $Base }
      if ($active) {
        $b.BackColor = $script:ThemeBlueBg
        $b.ForeColor = $script:ThemeBlue
        $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(133, 183, 235)
        $b.FlatAppearance.BorderSize = 2
      } else {
        $b.BackColor = [System.Drawing.Color]::White
        $b.ForeColor = [System.Drawing.Color]::FromArgb(68, 68, 68)
        $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(205, 205, 205)
        $b.FlatAppearance.BorderSize = 1
      }
    }
  }
  if ($script:dlgPaletteInfo) {
    $nm = if ($isPreset) { $presetNames[$Base] } else { '自定义' }
    $script:dlgPaletteInfo.Text = "当前色系：$nm（基色 $Base）—— 5 档深浅与网页版保持同步"
  }
}

function Open-AiConfigDialog {
  $dlg = New-Object System.Windows.Forms.Form
  $dlg.Text = '课表识别模型配置'
  $dlg.StartPosition = 'CenterParent'
  $dlg.Size = New-Object System.Drawing.Size(620, 540)
  $dlg.FormBorderStyle = 'FixedDialog'
  $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
  $dlg.BackColor = [System.Drawing.Color]::FromArgb(250, 250, 250)
  $font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $pub = Get-AiConfigPublic
  $vis = $pub.vision
  $addLbl = {
    param([string]$text, [int]$y)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point(24, $y); $l.AutoSize = $true; $l.Font = $font
    $dlg.Controls.Add($l)
  }
  $addBox = {
    param([string]$value, [int]$y, [bool]$password = $false)
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point(24, $y); $t.Size = New-Object System.Drawing.Size(552, 28)
    $t.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
    $t.Text = $value
    if ($password) { $t.UseSystemPasswordChar = $true }
    $dlg.Controls.Add($t)
    return $t
  }
  & $addLbl '接口地址 Base URL（DeepSeek API / OpenAI 兼容）' 16
  $txtBase = & $addBox ([string]$vis.baseUrl) 40
  & $addLbl '模型名称' 80
  $txtModel = & $addBox ([string]$vis.model) 104
  & $addLbl 'API Key（已配置时留空保持不变）' 144
  $txtKey = & $addBox '' 168 $true
  $keyHintText = if ($vis.hasKey) { "已配置（$($vis.apiKeyMasked)，来源：$($vis.keySource)）；留空不会覆盖现有 Key" } elseif ($vis.isLocal) { '本地接口可留空（服务需要鉴权时再填写）' } else { "未配置 Key；也可改用环境变量 $($vis.apiKeyEnv)" }
  $lblKeyHint = New-Object System.Windows.Forms.Label
  $lblKeyHint.Text = $keyHintText; $lblKeyHint.Location = New-Object System.Drawing.Point(24, 200); $lblKeyHint.Size = New-Object System.Drawing.Size(552, 20)
  $lblKeyHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8); $lblKeyHint.ForeColor = $script:ThemeMuted
  $dlg.Controls.Add($lblKeyHint)
  & $addLbl '环境变量名（可选，apiKey 留空时读取）' 228
  $txtEnv = & $addBox ([string]$vis.apiKeyEnv) 252
  & $addLbl '学期第 1 周周一（可选，yyyy-MM-dd）' 292
  $txtTerm = & $addBox ([string]$pub.schedule.termStartDate) 316
  $lblPath = New-Object System.Windows.Forms.Label
  $lblPath.Text = "配置文件：$($pub.configPath)`r`n识别模型仅使用这一个视觉模型；测试连接会用一张带字小图实际调用模型。"
  $lblPath.Location = New-Object System.Drawing.Point(24, 356); $lblPath.Size = New-Object System.Drawing.Size(552, 40)
  $lblPath.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8); $lblPath.ForeColor = $script:ThemeMuted
  $dlg.Controls.Add($lblPath)

  $lblRes = New-Object System.Windows.Forms.Label
  $lblRes.Text = ''; $lblRes.Location = New-Object System.Drawing.Point(24, 444); $lblRes.Size = New-Object System.Drawing.Size(552, 44)
  $lblRes.Font = $font
  $dlg.Controls.Add($lblRes)

  $btnSave = New-Object System.Windows.Forms.Button
  $btnSave.Text = '保存配置'; $btnSave.Location = New-Object System.Drawing.Point(24, 404); $btnSave.Size = New-Object System.Drawing.Size(110, 32)
  Set-SaveButton $btnSave; $dlg.Controls.Add($btnSave)
  $btnTest = New-Object System.Windows.Forms.Button
  $btnTest.Text = '测试连接'; $btnTest.Location = New-Object System.Drawing.Point(144, 404); $btnTest.Size = New-Object System.Drawing.Size(100, 32)
  Set-SecondaryButton $btnTest; $dlg.Controls.Add($btnTest)
  $btnClose = New-Object System.Windows.Forms.Button
  $btnClose.Text = '关闭'; $btnClose.Location = New-Object System.Drawing.Point(476, 404); $btnClose.Size = New-Object System.Drawing.Size(100, 32)
  Set-SecondaryButton $btnClose; $dlg.Controls.Add($btnClose)
  $btnClose.Add_Click({ $dlg.Close() })

  $buildVision = {
    $v = [ordered]@{ baseUrl = $txtBase.Text.Trim(); model = $txtModel.Text.Trim(); apiKeyEnv = $txtEnv.Text.Trim() }
    $k = $txtKey.Text.Trim()
    if ($k -and $k -notmatch '[•*]') { $v.apiKey = $k }
    return [pscustomobject]$v
  }

  $btnSave.Add_Click({
    try {
      $payload = [pscustomobject]@{
        vision = (& $buildVision)
        schedule = [pscustomobject]@{ termStartDate = $txtTerm.Text.Trim() }
      }
      $newPub = Save-AiConfigFromPayload $payload
      $v = $newPub.vision
      $lblRes.ForeColor = [System.Drawing.Color]::FromArgb(27, 94, 32)
      $lblRes.Text = "配置已保存：$($v.model) @ $($v.baseUrl)"
      if ($script:schedStatusLabel) {
        $script:schedStatusLabel.Text = "已更新识别模型配置：$($v.model)（$($v.baseUrl)）。可点击「选择课表截图并识别…」开始识别。"
      }
    } catch {
      $lblRes.ForeColor = [System.Drawing.Color]::FromArgb(163, 43, 31)
      $lblRes.Text = '保存失败：' + $_.Exception.Message
    }
  })
  $btnTest.Add_Click({
    try {
      $btnTest.Enabled = $false
      $lblRes.ForeColor = $script:ThemeMuted
      $lblRes.Text = '正在测试连接，请稍候…'
      $dlg.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
      [System.Windows.Forms.Application]::DoEvents()
      $ov = [pscustomobject]@{ vision = (& $buildVision) }
      $res = Test-AiEngines -Overrides $ov
      $lblRes.ForeColor = if ($res.ok) { [System.Drawing.Color]::FromArgb(27, 94, 32) } else { [System.Drawing.Color]::FromArgb(163, 43, 31) }
      $lblRes.Text = [string]$res.message
    } catch {
      $lblRes.ForeColor = [System.Drawing.Color]::FromArgb(163, 43, 31)
      $lblRes.Text = '测试失败：' + $_.Exception.Message
    } finally {
      $btnTest.Enabled = $true
      $dlg.Cursor = [System.Windows.Forms.Cursors]::Default
    }
  })
  [void]$dlg.ShowDialog()
}

function Open-SettingsDialog {
  $dlg = New-Object System.Windows.Forms.Form
  $dlg.Text = '设置'
  $dlg.StartPosition = 'CenterParent'
  $dlg.Size = New-Object System.Drawing.Size(820, 700)
  $dlg.FormBorderStyle = 'FixedDialog'
  $dlg.MinimizeBox = $false; $dlg.MaximizeBox = $false

  $tabs = New-Object System.Windows.Forms.TabControl
  $tabs.Location = New-Object System.Drawing.Point(12, 12)
  $tabs.Size = New-Object System.Drawing.Size(760, 570)
  $tabs.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $dlg.Controls.Add($tabs)
  $tabPopup = New-Object System.Windows.Forms.TabPage('提醒与弹窗')
  [void]$tabs.TabPages.Add($tabPopup)

  $cur = Get-Settings

  $lblA = New-Object System.Windows.Forms.Label
  $lblA.Text = '忙碌度权重（长期任务排期）'; $lblA.Location = New-Object System.Drawing.Point(20, 24)
  $lblA.AutoSize = $true; $lblA.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $tabPopup.Controls.Add($lblA)
  $nudA = New-Object System.Windows.Forms.NumericUpDown
  $nudA.Minimum = 0; $nudA.Maximum = 1; $nudA.DecimalPlaces = 2; $nudA.Increment = 0.05
  $av = [double]$cur.busyFactorA
  if ($av -lt 0 -or $av -gt 1) { $av = 0.2 }
  $nudA.Value = [decimal]$av
  $nudA.Location = New-Object System.Drawing.Point(200, 20); $nudA.Size = New-Object System.Drawing.Size(90, 28)
  $nudA.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabPopup.Controls.Add($nudA)
  $chkColor = New-Object System.Windows.Forms.CheckBox
  $chkColor.Text = '任务重要度标色（内容文字按重要度着色）'
  $chkColor.Location = New-Object System.Drawing.Point(310, 22)
  $chkColor.AutoSize = $true
  $chkColor.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $chkColor.Checked = [bool]$cur.colorByImportance
  $tabPopup.Controls.Add($chkColor)

  $grpMode = New-Object System.Windows.Forms.GroupBox
  $grpMode.Text = '提醒形式'
  $grpMode.Location = New-Object System.Drawing.Point(20, 64)
  $grpMode.Size = New-Object System.Drawing.Size(710, 110)
  $grpMode.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabPopup.Controls.Add($grpMode)
  $rbPopup = New-Object System.Windows.Forms.RadioButton
  $rbPopup.Text = '弹窗提醒（WinForms 浮窗）'; $rbPopup.Location = New-Object System.Drawing.Point(24, 30)
  $rbPopup.AutoSize = $true; $rbPopup.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $rbPopup.Checked = ($cur.displayMode -eq 'popup')
  $grpMode.Controls.Add($rbPopup)
  $rbHtml = New-Object System.Windows.Forms.RadioButton
  $rbHtml.Text = 'HTML 页面提醒（用默认浏览器打开本地页面）'; $rbHtml.Location = New-Object System.Drawing.Point(24, 68)
  $rbHtml.AutoSize = $true; $rbHtml.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $rbHtml.Checked = ($cur.displayMode -eq 'html')
  $grpMode.Controls.Add($rbHtml)

  # 提醒总开关：关闭后常驻进程不再弹早间/23:00/闹钟提醒（循环生成与长期排期照常）
  $grpReminder = New-Object System.Windows.Forms.GroupBox
  $grpReminder.Text = '提醒开关'
  $grpReminder.Location = New-Object System.Drawing.Point(20, 190)
  $grpReminder.Size = New-Object System.Drawing.Size(710, 96)
  $grpReminder.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabPopup.Controls.Add($grpReminder)
  $chkReminder = New-Object System.Windows.Forms.CheckBox
  $chkReminder.Text = '开启提醒功能'
  $chkReminder.Location = New-Object System.Drawing.Point(24, 30)
  $chkReminder.AutoSize = $true
  $chkReminder.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)
  $chkReminder.Checked = [bool]$cur.reminderEnabled
  $grpReminder.Controls.Add($chkReminder)
  $lblReminderHint = New-Object System.Windows.Forms.Label
  $lblReminderHint.Text = '勾选：正常弹出早间、23:00 与定时闹钟提醒；取消勾选：全部禁止弹出（任务数据与循环生成不受影响）。'
  $lblReminderHint.Location = New-Object System.Drawing.Point(24, 60)
  $lblReminderHint.AutoSize = $true
  $lblReminderHint.ForeColor = [System.Drawing.Color]::FromArgb(95, 94, 90)
  $lblReminderHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $grpReminder.Controls.Add($lblReminderHint)

  # ==================== 任务文字颜色（与 HTML 同一套色系 + 5 档深浅） ====================
  $tabColor = New-Object System.Windows.Forms.TabPage('任务文字颜色')
  [void]$tabs.TabPages.Add($tabColor)
  $lblPalTip = New-Object System.Windows.Forms.Label
  $lblPalTip.Text = '选择色系基色：同一色系自动分 5 档深浅（越重要越浓、越次要越淡），保存后网页版与桌面端同步生效。'
  $lblPalTip.Location = New-Object System.Drawing.Point(20, 16); $lblPalTip.AutoSize = $true
  $lblPalTip.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblPalTip.ForeColor = $script:ThemeMuted
  $tabColor.Controls.Add($lblPalTip)

  $flowPal = New-Object System.Windows.Forms.FlowLayoutPanel
  $flowPal.Location = New-Object System.Drawing.Point(20, 44); $flowPal.Size = New-Object System.Drawing.Size(716, 88)
  $tabColor.Controls.Add($flowPal)
  $script:dlgPaletteButtons = New-Object System.Collections.ArrayList
  $script:dlgPaletteLabels = New-Object System.Collections.ArrayList
  $script:dlgPaletteInfo = $null
  $presetMap = [ordered]@{ '朱砂' = '#DE7A63'; '琥珀' = '#D9A84E'; '松绿' = '#7DB98D'; '黛蓝' = '#7FA3D4'; '藕紫' = '#B08CD4'; '青瓷' = '#6DBDB8' }
  foreach ($pname in $presetMap.Keys) {
    $pb = New-Object System.Windows.Forms.Button
    $pb.Text = '● ' + $pname
    $pb.Tag = $presetMap[$pname]
    $pb.Size = New-Object System.Drawing.Size(100, 34)
    $pb.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 6)
    $pb.FlatStyle = 'Flat'; $pb.BackColor = [System.Drawing.Color]::White
    $pb.ForeColor = [System.Drawing.Color]::FromArgb(68, 68, 68)
    $pb.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
    $pb.Add_Click({ param($s, $e) Set-DlgPaletteBase ([string]$s.Tag) })
    [void]$flowPal.Controls.Add($pb)
    [void]$script:dlgPaletteButtons.Add($pb)
  }
  $btnCustomPal = New-Object System.Windows.Forms.Button
  $btnCustomPal.Text = '自定义…'; $btnCustomPal.Tag = 'custom'
  $btnCustomPal.Size = New-Object System.Drawing.Size(100, 34)
  $btnCustomPal.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 6)
  $btnCustomPal.FlatStyle = 'Flat'; $btnCustomPal.BackColor = [System.Drawing.Color]::White
  $btnCustomPal.ForeColor = [System.Drawing.Color]::FromArgb(68, 68, 68)
  $btnCustomPal.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
  $btnCustomPal.Add_Click({
    $cd = New-Object System.Windows.Forms.ColorDialog
    $cd.FullOpen = $true
    try { $cd.Color = [System.Drawing.ColorTranslator]::FromHtml($script:dlgPaletteBase) } catch { }
    if ($cd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
      Set-DlgPaletteBase ('#{0:X2}{1:X2}{2:X2}' -f $cd.Color.R, $cd.Color.G, $cd.Color.B)
    }
  })
  [void]$flowPal.Controls.Add($btnCustomPal)
  [void]$script:dlgPaletteButtons.Add($btnCustomPal)

  $lblPalInfo = New-Object System.Windows.Forms.Label
  $lblPalInfo.Location = New-Object System.Drawing.Point(20, 140); $lblPalInfo.AutoSize = $true
  $lblPalInfo.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9, [System.Drawing.FontStyle]::Bold)
  $lblPalInfo.ForeColor = $script:ThemeText
  $tabColor.Controls.Add($lblPalInfo)
  $script:dlgPaletteInfo = $lblPalInfo

  $pnlPreview = New-Object System.Windows.Forms.Panel
  $pnlPreview.Location = New-Object System.Drawing.Point(20, 172); $pnlPreview.Size = New-Object System.Drawing.Size(716, 210)
  $pnlPreview.BorderStyle = 'FixedSingle'; $pnlPreview.BackColor = [System.Drawing.Color]::White
  $tabColor.Controls.Add($pnlPreview)
  $samples = @(
    @{ label = '紧急重要';     text = '赶在截止前提交课程报告' },
    @{ label = '紧急不重要';   text = '回复群里的临时通知' },
    @{ label = '不紧急重要';   text = '整理课堂笔记并完成课后练习' },
    @{ label = '一般';         text = '取快递、整理桌面' },
    @{ label = '不紧急不重要'; text = '刷刷资讯、整理收藏夹' }
  )
  $py = 16
  foreach ($sp in $samples) {
    $pl = New-Object System.Windows.Forms.Label
    $pl.Text = "$($sp.label)：$($sp.text)  [$($sp.label)]"
    $pl.Location = New-Object System.Drawing.Point(20, $py); $pl.AutoSize = $true
    $pl.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 11)
    $pnlPreview.Controls.Add($pl)
    [void]$script:dlgPaletteLabels.Add($pl)
    $py += 36
  }

  $btnPalReset = New-Object System.Windows.Forms.Button
  $btnPalReset.Text = '恢复默认色系'; $btnPalReset.Location = New-Object System.Drawing.Point(20, 398); $btnPalReset.Size = New-Object System.Drawing.Size(120, 32)
  Set-SecondaryButton $btnPalReset; $tabColor.Controls.Add($btnPalReset)
  $btnPalReset.Add_Click({ Set-DlgPaletteBase '#DE7A63' })
  $lblPalNote = New-Object System.Windows.Forms.Label
  $lblPalNote.Text = '说明：五档颜色由基色自动派生，分别对应 紧急重要 → 紧急不重要 → 不紧急重要 → 一般 → 不紧急不重要；关闭「任务重要度标色」后统一使用默认文字色。'
  $lblPalNote.Location = New-Object System.Drawing.Point(20, 444); $lblPalNote.Size = New-Object System.Drawing.Size(716, 44)
  $lblPalNote.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblPalNote.ForeColor = $script:ThemeMuted
  $tabColor.Controls.Add($lblPalNote)
  Set-DlgPaletteBase ([string]$cur.importancePalette.base)

  # ==================== 网页外观（主题 / 纸纹，与 HTML 设置页共享） ====================
  $tabAppearance = New-Object System.Windows.Forms.TabPage('网页外观')
  [void]$tabs.TabPages.Add($tabAppearance)
  $grpTheme = New-Object System.Windows.Forms.GroupBox
  $grpTheme.Text = '界面主题（HTML 网页版）'
  $grpTheme.Location = New-Object System.Drawing.Point(20, 20); $grpTheme.Size = New-Object System.Drawing.Size(716, 140)
  $grpTheme.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabAppearance.Controls.Add($grpTheme)
  $rbThemeAuto = New-Object System.Windows.Forms.RadioButton
  $rbThemeAuto.Text = '跟随系统（推荐）'; $rbThemeAuto.Location = New-Object System.Drawing.Point(24, 34); $rbThemeAuto.AutoSize = $true
  $rbThemeAuto.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $rbThemeAuto.Checked = ($cur.theme -eq 'auto'); $grpTheme.Controls.Add($rbThemeAuto)
  $rbThemeLight = New-Object System.Windows.Forms.RadioButton
  $rbThemeLight.Text = '浅色'; $rbThemeLight.Location = New-Object System.Drawing.Point(24, 72); $rbThemeLight.AutoSize = $true
  $rbThemeLight.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $rbThemeLight.Checked = ($cur.theme -eq 'light'); $grpTheme.Controls.Add($rbThemeLight)
  $rbThemeDark = New-Object System.Windows.Forms.RadioButton
  $rbThemeDark.Text = '深色'; $rbThemeDark.Location = New-Object System.Drawing.Point(24, 106); $rbThemeDark.AutoSize = $true
  $rbThemeDark.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $rbThemeDark.Checked = ($cur.theme -eq 'dark'); $grpTheme.Controls.Add($rbThemeDark)
  $lblThemeHint = New-Object System.Windows.Forms.Label
  $lblThemeHint.Text = '与 HTML 设置页的「外观与背景」是同一份设置，任一端修改后另一端同步生效。'
  $lblThemeHint.Location = New-Object System.Drawing.Point(220, 44); $lblThemeHint.AutoSize = $true
  $lblThemeHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblThemeHint.ForeColor = $script:ThemeMuted
  $grpTheme.Controls.Add($lblThemeHint)

  $grpPaper = New-Object System.Windows.Forms.GroupBox
  $grpPaper.Text = '背景'
  $grpPaper.Location = New-Object System.Drawing.Point(20, 176); $grpPaper.Size = New-Object System.Drawing.Size(716, 100)
  $grpPaper.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  $tabAppearance.Controls.Add($grpPaper)
  $chkPaper = New-Object System.Windows.Forms.CheckBox
  $chkPaper.Text = '显示纸纹背景（关闭后使用纯色背景）'; $chkPaper.Location = New-Object System.Drawing.Point(24, 34); $chkPaper.AutoSize = $true
  $chkPaper.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10); $chkPaper.Checked = [bool]$cur.paperTexture; $grpPaper.Controls.Add($chkPaper)
  $lblPaperHint = New-Object System.Windows.Forms.Label
  $lblPaperHint.Text = '关闭纸纹后仍跟随所选深浅色主题；桌面窗口本身保持浅色界面。'
  $lblPaperHint.Location = New-Object System.Drawing.Point(24, 64); $lblPaperHint.AutoSize = $true
  $lblPaperHint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblPaperHint.ForeColor = $script:ThemeMuted
  $grpPaper.Controls.Add($lblPaperHint)

  # ==================== 网页快捷栏显示（navItems，与 HTML 设置页共享） ====================
  $tabNav = New-Object System.Windows.Forms.TabPage('网页快捷栏')
  [void]$tabs.TabPages.Add($tabNav)
  $lblNavTip = New-Object System.Windows.Forms.Label
  $lblNavTip.Text = '勾选要在 HTML 顶部导航栏显示的页面；「设置」始终保留。被隐藏的页面仍可从设置页「全部功能目录」进入。'
  $lblNavTip.Location = New-Object System.Drawing.Point(24, 20); $lblNavTip.AutoSize = $true
  $lblNavTip.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9); $lblNavTip.ForeColor = $script:ThemeMuted
  $tabNav.Controls.Add($lblNavTip)
  $script:dlgNavChecks = @{}
  $navDefs = @(
    @{ key='reminder'; label='提醒' }, @{ key='tasks'; label='任务管理' }, @{ key='weekly'; label='每周循环' },
    @{ key='longterm'; label='长期任务' }, @{ key='alarms'; label='定时闹钟' }, @{ key='ai'; label='AI 识别' },
    @{ key='log'; label='任务日志' }, @{ key='settings'; label='设置（始终显示）' }
  )
  $ny = 58
  foreach ($nd in $navDefs) {
    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Text = $nd.label; $cb.Location = New-Object System.Drawing.Point(30, $ny); $cb.AutoSize = $true
    $cb.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
    $cb.Checked = (@($cur.navItems) -contains $nd.key)
    if ($nd.key -eq 'settings') { $cb.Checked = $true; $cb.Enabled = $false }
    $tabNav.Controls.Add($cb)
    $script:dlgNavChecks[$nd.key] = $cb
    $ny += 32
  }

  $btnOk = New-Object System.Windows.Forms.Button
  $btnOk.Text = '保存设置'; $btnOk.Location = New-Object System.Drawing.Point(280, 596)
  $btnOk.Size = New-Object System.Drawing.Size(150, 38)
  $btnOk.DialogResult = 'OK'
  Set-SaveButton $btnOk
  $dlg.Controls.Add($btnOk)
  $btnCancel = New-Object System.Windows.Forms.Button
  $btnCancel.Text = '取消'; $btnCancel.Location = New-Object System.Drawing.Point(442, 599)
  $btnCancel.Size = New-Object System.Drawing.Size(80, 32)
  $btnCancel.DialogResult = 'Cancel'
  $dlg.Controls.Add($btnCancel)
  $btnOk.BringToFront(); $btnCancel.BringToFront()
  $dlg.AcceptButton = $btnOk; $dlg.CancelButton = $btnCancel

  if ($dlg.ShowDialog() -ne 'OK') { return }

  $out = Get-Settings
  $out.busyFactorA = [double]$nudA.Value
  $out.colorByImportance = [bool]$chkColor.Checked
  $out.reminderEnabled = [bool]$chkReminder.Checked
  $out.displayMode = if ($rbHtml.Checked) { 'html' } else { 'popup' }
  $palBase = ([string]$script:dlgPaletteBase).Trim().ToUpper()
  if ($palBase -notmatch '^#[0-9A-F]{6}$') { $palBase = '#DE7A63' }
  $out.importancePalette = [pscustomobject]@{ base = $palBase; family = (Resolve-ImpPaletteFamily $palBase) }
  $out.theme = if ($rbThemeLight.Checked) { 'light' } elseif ($rbThemeDark.Checked) { 'dark' } else { 'auto' }
  $out.paperTexture = [bool]$chkPaper.Checked
  $nav = @()
  foreach ($k in @('reminder','tasks','weekly','longterm','alarms','ai','log','settings')) {
    if ($script:dlgNavChecks.ContainsKey($k) -and $script:dlgNavChecks[$k].Checked) { $nav += $k }
  }
  if ($nav -notcontains 'settings') { $nav += 'settings' }
  $out.navItems = @($nav)
  Set-Settings $out
  # 立即刷新任务列表文字颜色（桌面端与网页端共用配色），无需重开窗口
  Load-Day
  Show-Toast '设置已保存'
}

function Update-BulkButton {
  $rows = @($script:dgv.Rows | Where-Object { -not $_.IsNewRow })
  $allDone = ($rows.Count -gt 0) -and (@($rows | Where-Object { -not $_.Cells['done'].Value }).Count -eq 0)
  $script:btnBulk.Text = if ($allDone) { '一键取消' } else { '一键完成' }
}

function Load-Day {
  $date = $script:dtp.Value.ToString('yyyy-MM-dd')
  $data = Get-TasksData
  $script:dgv.Rows.Clear()
  $cfg = Get-Settings
  $useColor = [bool]$cfg.colorByImportance
  foreach ($t in @(Sort-TaskList @(Get-DayTasks $data $date))) {
    $ad = [bool]$t.allDay
    [void]$script:dgv.Rows.Add(
      [string]$t.content,
      $(if ($ad) { '全天' } else { [string]$t.start }),
      $(if ($ad) { '—' } else { [string]$t.end }),
      $ad, [bool]$t.done,
      [string]$t.importance, [string]$t.sourceType, [string]$t.scheduleKey)
    $idx = $script:dgv.Rows.Count - 1
    # 保留原始任务对象，保存时据此还原 sourceId/sourceDate/assignedIndex 等未显示字段
    $script:dgv.Rows[$idx].Tag = $t
    $script:dgv.Rows[$idx].Cells['content'].Style.ForeColor = Get-ImportanceColor ([string]$t.importance) $useColor
  }
  $script:lblStatus.Text = "$date · $($script:dgv.Rows.Count) 条"
  Update-BulkButton
  if ($script:chkAll.Checked) { Load-All }
}

function Load-All {
  $data = Get-TasksData
  $script:dgvAll.Rows.Clear()
  foreach ($day in @($data.days)) {
    foreach ($t in @(Sort-TaskList @($day.tasks))) {
      [void]$script:dgvAll.Rows.Add([string]$day.date, [string]$t.content, [string]$t.start, [string]$t.end, $(if ($t.done) { '是' } else { '否' }))
    }
  }
}

function Save-Day {
  param([string]$ToastMessage = '保存成功')
  $date = $script:dtp.Value.ToString('yyyy-MM-dd')
  $tasks = @()
  foreach ($row in @($script:dgv.Rows)) {
    if ($row.IsNewRow) { continue }
    $ad = [bool]$row.Cells['allDay'].Value
    if ($ad) {
      $s = ''; $e = ''
    } else {
      $s = ConvertTo-Time24 ([string]$row.Cells['start'].Value)
      $e = ConvertTo-Time24 ([string]$row.Cells['end'].Value)
      if ($null -eq $s) { throw "开始时间无法识别：$($row.Cells['start'].Value)" }
      if ($null -eq $e) { throw "结束时间无法识别：$($row.Cells['end'].Value)" }
      $row.Cells['start'].Value = $s
      $row.Cells['end'].Value = $e
    }
    $importance = [string]$row.Cells['importance'].Value
    $tasks += Merge-TaskRecord -Base $row.Tag -Fields ([ordered]@{
      content     = [string]$row.Cells['content'].Value
      start       = $s
      end         = $e
      allDay      = $ad
      done        = [bool]$row.Cells['done'].Value
      importance  = $importance
      c           = Get-ImportanceCoefficient $importance
      sourceType  = [string]$row.Cells['sourceType'].Value
      scheduleKey = [string]$row.Cells['scheduleKey'].Value
    })
  }
  $tasks = @(Sort-TaskList $tasks)
  $data = Get-TasksData
  $data = Set-DayTasks $data $date $tasks
  Save-TasksData $data
  $script:lblStatus.Text = "$date · 已保存 $($tasks.Count) 条"
  Update-BulkButton
  if ($script:chkAll.Checked) { Load-All }
  # 完成/新增/删除任务后，若长期任务窗口打开则即时刷新数量进度
  if ($script:RefreshLongProgress) { & $script:RefreshLongProgress }
  Show-Toast $ToastMessage
}

function Open-ClearDialog {
  $date = $script:dtp.Value.ToString('yyyy-MM-dd')
  $doneRows = @($script:dgv.Rows | Where-Object { -not $_.IsNewRow -and $_.Cells['done'].Value })
  if ($doneRows.Count -eq 0) {
    [System.Windows.Forms.MessageBox]::Show('当前日期没有已完成的任务。', '提示')
    return
  }

  $dlg = New-Object System.Windows.Forms.Form
  $dlg.Text = "清空已完成任务 · $date"
  $dlg.StartPosition = 'CenterParent'
  $dlg.Size = New-Object System.Drawing.Size(520, 380)
  $dlg.MinimizeBox = $false; $dlg.MaximizeBox = $false

  $clb = New-Object System.Windows.Forms.CheckedListBox
  $clb.Location = New-Object System.Drawing.Point(16, 16)
  $clb.Size = New-Object System.Drawing.Size(486, 250)
  $clb.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  foreach ($r in $doneRows) {
    $label = '{0}    {1} - {2}' -f $r.Cells['content'].Value, $r.Cells['start'].Value, $r.Cells['end'].Value
    [void]$clb.Items.Add($label, $false)
  }
  $dlg.Controls.Add($clb)

  $btnSelectAll = New-Object System.Windows.Forms.Button
  $btnSelectAll.Text = '全选'; $btnSelectAll.Location = New-Object System.Drawing.Point(16, 282)
  $btnSelectAll.Size = New-Object System.Drawing.Size(80, 30)
  $btnSelectAll.Add_Click({
    for ($i = 0; $i -lt $script:clbClear.Items.Count; $i++) { $script:clbClear.SetItemChecked($i, $true) }
  })

  $btnClearSel = New-Object System.Windows.Forms.Button
  $btnClearSel.Text = '取消全选'; $btnClearSel.Location = New-Object System.Drawing.Point(104, 282)
  $btnClearSel.Size = New-Object System.Drawing.Size(90, 30)
  $btnClearSel.Add_Click({
    for ($i = 0; $i -lt $script:clbClear.Items.Count; $i++) { $script:clbClear.SetItemChecked($i, $false) }
  })

  $btnOk = New-Object System.Windows.Forms.Button
  $btnOk.Text = '清空选中'; $btnOk.Location = New-Object System.Drawing.Point(316, 282)
  $btnOk.Size = New-Object System.Drawing.Size(90, 30)
  $btnOk.Add_Click({ $dlg.DialogResult = 'OK'; $dlg.Close() })

  $btnCancel = New-Object System.Windows.Forms.Button
  $btnCancel.Text = '取消'; $btnCancel.Location = New-Object System.Drawing.Point(414, 282)
  $btnCancel.Size = New-Object System.Drawing.Size(88, 30)
  $btnCancel.Add_Click({ $dlg.DialogResult = 'Cancel'; $dlg.Close() })

  $script:clbClear = $clb
  $dlg.Controls.Add($btnSelectAll); $dlg.Controls.Add($btnClearSel)
  $dlg.Controls.Add($btnOk); $dlg.Controls.Add($btnCancel)
  $dlg.AcceptButton = $btnOk; $dlg.CancelButton = $btnCancel

  if ($dlg.ShowDialog() -ne 'OK') { return }
  $idx = @($clb.CheckedIndices)
  if ($idx.Count -eq 0) { return }

  $archived = @()
  foreach ($i in $idx) {
    $r = $doneRows[$i]
    $orig = $r.Tag
    $archived += [pscustomobject]@{
      content      = [string]$r.Cells['content'].Value
      start        = [string]$r.Cells['start'].Value
      end          = [string]$r.Cells['end'].Value
      done         = $true
      sourceType   = $(if ($orig) { [string]$orig.sourceType } else { '' })
      sourceId     = $(if ($orig) { [string]$orig.sourceId } else { '' })
      sourceDate   = $(if ($orig) { [string]$orig.sourceDate } else { '' })
      scheduleKey  = $(if ($orig) { [string]$orig.scheduleKey } else { '' })
    }
  }
  for ($i = $doneRows.Count - 1; $i -ge 0; $i--) {
    if ($idx -contains $i) { $script:dgv.Rows.Remove($doneRows[$i]) }
  }

  $log = Get-LogData
  $entries = @($log.entries)
  foreach ($t in $archived) {
    $entries += [pscustomobject]@{
      originalDate = $date
      archivedAt   = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
      content      = $t.content
      start        = $t.start
      end          = $t.end
      done         = $true
      sourceType   = $t.sourceType
      sourceId     = $t.sourceId
      sourceDate   = $t.sourceDate
      scheduleKey  = $t.scheduleKey
    }
  }
  $log.entries = $entries
  Save-LogData $log
  Save-Day -ToastMessage ("已清空 $($archived.Count) 条")
}

function Open-LogDialog {
  $log = Get-LogData
  $dlg = New-Object System.Windows.Forms.Form
  $dlg.Text = '任务日志（已清空的任务）'
  $dlg.StartPosition = 'CenterParent'
  $dlg.Size = New-Object System.Drawing.Size(720, 420)
  $dlg.MinimizeBox = $false; $dlg.MaximizeBox = $false
  $g = New-Object System.Windows.Forms.DataGridView
  $g.Dock = 'Fill'; $g.ReadOnly = $true; $g.RowHeadersVisible = $false
  $g.AllowUserToAddRows = $false; $g.BackgroundColor = [System.Drawing.Color]::White
  $g.BorderStyle = 'None'; $g.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
  [void]$g.Columns.Add('originalDate', '原日期'); [void]$g.Columns.Add('content', '内容')
  [void]$g.Columns.Add('start', '开始时间'); [void]$g.Columns.Add('end', '结束时间')
  [void]$g.Columns.Add('archivedAt', '归档时间')
  $g.Columns['originalDate'].Width = 110; $g.Columns['content'].Width = 250
  $g.Columns['start'].Width = 90; $g.Columns['end'].Width = 90; $g.Columns['archivedAt'].Width = 150
  foreach ($e in @($log.entries)) {
    [void]$g.Rows.Add([string]$e.originalDate, [string]$e.content, [string]$e.start, [string]$e.end, [string]$e.archivedAt)
  }
  $dlg.Controls.Add($g)
  [void]$dlg.ShowDialog()
}

$dtp.Add_ValueChanged({
  try { Load-Day } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$chkAll.Add_CheckedChanged({
  if ($script:chkAll.Checked) {
    $script:grpAll.Visible = $true; Load-All
  } else {
    $script:grpAll.Visible = $false
  }
})

$btnRecurring.Add_Click({
  try { if ($script:tabWeekly) { $mainTabs.SelectedTab = $script:tabWeekly } }
  catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnSettings.Add_Click({
  try { Open-SettingsDialog }
  catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnAdd.Add_Click({
  try {
    $content = $script:txtContent.Text.Trim()
    if (-not $content) { throw '请填写任务内容。' }
    $s = ConvertTo-Time24 $script:txtStart.Text
    $e = ConvertTo-Time24 $script:txtEnd.Text
    if ($null -eq $s) { throw '开始时间无法识别，支持 9:5 / 下午3点半 等格式。' }
    if ($null -eq $e) { throw '结束时间无法识别，支持 9:5 / 下午3点半 等格式。' }
    [void]$script:dgv.Rows.Add($content, $s, $e, $false, $false, '一般', '', '')
    $script:dgv.Rows[$script:dgv.Rows.Count - 1].Cells['content'].Style.ForeColor = Get-ImportanceColor '一般' ([bool](Get-Settings).colorByImportance)
    Save-Day
    $script:txtContent.Clear(); $script:txtStart.Clear(); $script:txtEnd.Clear()
    $script:txtContent.Focus()
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnDelete.Add_Click({
  try {
    foreach ($row in @($script:dgv.SelectedRows)) { $script:dgv.Rows.Remove($row) }
    Save-Day -ToastMessage '已删除并保存'
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnSave.Add_Click({
  try { Save-Day } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnBulk.Add_Click({
  try {
    $rows = @($script:dgv.Rows | Where-Object { -not $_.IsNewRow })
    if ($rows.Count -eq 0) { return }
    $allDone = @($rows | Where-Object { -not $_.Cells['done'].Value }).Count -eq 0
    $newState = -not $allDone
    foreach ($r in $rows) { $r.Cells['done'].Value = $newState }
    Save-Day -ToastMessage $(if ($allDone) { '已一键取消' } else { '已一键完成' })
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnClear.Add_Click({
  try { Open-ClearDialog } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$btnLog.Add_Click({
  try { Open-LogDialog } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

$dgv.Add_CurrentCellDirtyStateChanged({
  if ($script:dgv.IsCurrentCellDirty) { $script:dgv.CommitEdit('Commit') }
})

$dgv.Add_CellValueChanged({
  param($sender, $e)
  Update-BulkButton
  if ($e.ColumnIndex -eq $script:dgv.Columns['importance'].Index -and $e.RowIndex -ge 0) {
    try {
      $label = [string]$script:dgv.Rows[$e.RowIndex].Cells['importance'].Value
      $script:dgv.Rows[$e.RowIndex].Cells['content'].Style.ForeColor = Get-ImportanceColor $label ([bool](Get-Settings).colorByImportance)
    } catch { }
  }
})

$dgvAll.Add_CellDoubleClick({
  if ($_.RowIndex -lt 0) { return }
  $d = $script:dgvAll.Rows[$_.RowIndex].Cells['date'].Value
  $script:dtp.Value = [datetime]::Parse([string]$d)
})

$form.Add_Shown({
  try {
    # 打开任务页时按星期补生成当天循环任务（幂等），并执行长期任务排期
    $todayStr = (Get-Date).ToString('yyyy-MM-dd')
    try { [void](Invoke-WeeklyMaterializeWeek -DateStr $todayStr) } catch { }
    try {
      $cfg = Get-Settings
      [void](Invoke-LongTermSchedule -A ([double]$cfg.busyFactorA))
    } catch { }
    Load-Day
    $script:txtContent.Focus()
  } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }
})

# 将循环/长期/AI/闹钟标签页合并进主窗口（一次性构建）
try { . $script:InitializeRuleTabs } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '错误') }

# 标签页顺序与 HTML 顶部导航对齐：任务管理 → 每周循环 → 长期任务 → 定时闹钟 → AI 文段解析 → 课表截图识别
try {
  if ($tabDaily -and $tabWeekly -and $tabLong -and $tabAlarm -and $tabAi -and $tabSched) {
    $orderedTabs = @($tabDaily, $tabWeekly, $tabLong, $tabAlarm, $tabAi, $tabSched)
    $mainTabs.TabPages.Clear()
    foreach ($tp in $orderedTabs) { [void]$mainTabs.TabPages.Add($tp) }
    $mainTabs.SelectedTab = $tabDaily
  }
} catch { }

# 由提醒浮窗的「设置 / 任务日志」按钮经隐藏启动器直达对应窗口
if ($OpenSettings) {
  Open-SettingsDialog
  return
}
if ($OpenLog) {
  Open-LogDialog
  return
}

[System.Windows.Forms.Application]::Run($form)
