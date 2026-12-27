# 循环/长期任务共享库：数据结构、按星期生成、长期排期、重要度系数。
# 由 desktop-reminder.ps1 / task-manager.ps1 / html-server.ps1 共用。
# 星期编号：1=周一 ... 7=周日（ISO 8601）。

if (-not (Get-Command Get-DataFile -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'common.ps1') }
$script:RecurringRoot = $script:AppRoot
$script:RecurringFile = Get-DataFile 'recurring.json'
$script:RecurringTasksFile = Get-DataFile 'tasks.json'

# 任务重要度系数：紧急重要=1 / 紧急不重要=0.75 / 不紧急重要=0.75 / 一般=0.5 / 不紧急不重要=0.25
$script:ImportanceMap = [ordered]@{
  '紧急重要'     = 1.0
  '紧急不重要'   = 0.75
  '不紧急重要'   = 0.75
  '一般'         = 0.5
  '不紧急不重要' = 0.25
}

$script:ImportanceAliases = @{
  'urgentImportant'       = '紧急重要'
  'urgentNotImportant'    = '紧急不重要'
  'notUrgentImportant'    = '不紧急重要'
  'normal'                = '一般'
  'notUrgentNotImportant' = '不紧急不重要'
  'c=1'                   = '紧急重要'
  'c=0.75'                = '紧急不重要'
  'c=0.5'                 = '一般'
  'c=0.25'                = '不紧急不重要'
}

function Get-ImportanceOptions {
  $out = @()
  foreach ($k in $script:ImportanceMap.Keys) {
    $out += [pscustomobject]@{ label = [string]$k; c = [double]$script:ImportanceMap[$k] }
  }
  return $out
}

function Get-ImportanceCoefficient($value) {
  if ($null -eq $value) { return 0.5 }
  $s = ([string]$value).Trim()
  if (-not $s) { return 0.5 }
  if ($script:ImportanceMap.Contains($s)) { return [double]$script:ImportanceMap[$s] }
  $key = $s.ToLowerInvariant()
  if ($script:ImportanceAliases.ContainsKey($key)) { return [double]$script:ImportanceMap[$script:ImportanceAliases[$key]] }
  if ($key -match '^c\s*=\s*([0-9.]+)$') {
    $d = 0.0
    if ([double]::TryParse($Matches[1], [ref]$d)) { return $d }
  }
  $d = 0.0
  if ([double]::TryParse($s, [ref]$d) -and $d -gt 0 -and $d -le 1) { return $d }
  return 0.5
}

function Get-ImportanceLabel($value) {
  if ($null -eq $value) { return '一般' }
  $s = ([string]$value).Trim()
  if ($script:ImportanceMap.Contains($s)) { return $s }
  $key = $s.ToLowerInvariant()
  if ($script:ImportanceAliases.ContainsKey($key)) { return $script:ImportanceAliases[$key] }
  # 0.75 同时对应两个标签，默认取「紧急不重要」；精确语义请在规则中直接写中文标签。
  if ($key -eq '0.75') { return '紧急不重要' }
  return '一般'
}

# 已生成记录（materialized）：保证「同一规则同一日期只生成一次」在任务被完成清理或手动删除后依然成立；
# 同时长期任务排期用 scheduleKey 去重，不因任务被清空而重复排期。
function Ensure-RecurringMaterialized($rules) {
  if ($null -eq $rules) { return $null }
  $m = $null
  if ($rules.PSObject.Properties['materialized']) { $m = $rules.materialized }
  if ($null -eq $m) {
    $m = [pscustomobject]@{ weekly = @(); longTerm = @() }
    $rules | Add-Member -NotePropertyName materialized -NotePropertyValue $m -Force
  } else {
    if (-not $m.PSObject.Properties['weekly'] -or $null -eq $m.weekly) { $m | Add-Member -NotePropertyName weekly -NotePropertyValue @() -Force }
    if (-not $m.PSObject.Properties['longTerm'] -or $null -eq $m.longTerm) { $m | Add-Member -NotePropertyName longTerm -NotePropertyValue @() -Force }
  }
  return $m
}

function New-RecurringDataDefault {
  return [pscustomobject]@{
    schemaVersion = 2; weekly = @(); longTerm = @(); aiKeywords = @()
    materialized = [pscustomobject]@{ weekly = @(); longTerm = @() }
  }
}

function Get-RecurringData {
  if (-not (Test-Path $script:RecurringFile)) {
    return (New-RecurringDataDefault)
  }
  try {
    $raw = Get-Content -Raw -Encoding UTF8 $script:RecurringFile
    if (-not $raw) { throw 'empty' }
    $d = $raw | ConvertFrom-Json
    if (-not $d.weekly) { $d | Add-Member -NotePropertyName weekly -NotePropertyValue @() -Force }
    if (-not $d.longTerm) { $d | Add-Member -NotePropertyName longTerm -NotePropertyValue @() -Force }
    if (-not $d.aiKeywords) { $d | Add-Member -NotePropertyName aiKeywords -NotePropertyValue @() -Force }
    if (-not $d.schemaVersion) { $d | Add-Member -NotePropertyName schemaVersion -NotePropertyValue 2 -Force }
    [void](Ensure-RecurringMaterialized $d)
    return $d
  } catch {
    return (New-RecurringDataDefault)
  }
}

function Save-RecurringData($data) {
  if (-not $data.weekly) { $data | Add-Member -NotePropertyName weekly -NotePropertyValue @() -Force }
  if (-not $data.longTerm) { $data | Add-Member -NotePropertyName longTerm -NotePropertyValue @() -Force }
  if (-not $data.aiKeywords) { $data | Add-Member -NotePropertyName aiKeywords -NotePropertyValue @() -Force }
  [void](Ensure-RecurringMaterialized $data)
  $data.schemaVersion = 2
  if (Get-Command Write-JsonFileUtf8 -ErrorAction SilentlyContinue) { Write-JsonFileUtf8 $script:RecurringFile $data 8 }
  else { $data | ConvertTo-Json -Depth 8 | Out-File -FilePath $script:RecurringFile -Encoding UTF8 }
}

function Get-RecurringTasksData {
  if (-not (Test-Path $script:RecurringTasksFile)) {
    return [pscustomobject]@{ schemaVersion = 2; lastUpdated = ''; days = @() }
  }
  try {
    $raw = Get-Content -Raw -Encoding UTF8 $script:RecurringTasksFile
    if (-not $raw) { throw 'empty' }
    $d = $raw | ConvertFrom-Json
    if (-not $d.days) { $d | Add-Member -NotePropertyName days -NotePropertyValue @() -Force }
    return $d
  } catch {
    return [pscustomobject]@{ schemaVersion = 2; lastUpdated = ''; days = @() }
  }
}

function Save-RecurringTasksData($data) {
  $data.lastUpdated = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
  if (Get-Command Write-JsonFileUtf8 -ErrorAction SilentlyContinue) { Write-JsonFileUtf8 $script:RecurringTasksFile $data 8 }
  else { $data | ConvertTo-Json -Depth 8 | Out-File -FilePath $script:RecurringTasksFile -Encoding UTF8 }
}

function Get-IsoWeekday([datetime]$dt) {
  $n = [int]$dt.DayOfWeek
  if ($n -eq 0) { return 7 }
  return $n
}

function Get-WeekdayLabel([int]$n) {
  $names = @{ 1='一'; 2='二'; 3='三'; 4='四'; 5='五'; 6='六'; 7='日' }
  if ($names.ContainsKey($n)) { return "周$($names[$n])" }
  return "周$n"
}

function Format-Weekdays($weekdays) {
  $nums = @($weekdays | ForEach-Object { [int]$_ } | Sort-Object)
  if ($nums.Count -eq 0) { return '' }
  return (@($nums | ForEach-Object { Get-WeekdayLabel $_ })) -join ' '
}

# ---------- 日期解析：兼容汉字/中英文分隔符，缺年份自动补当年 ----------
function ConvertTo-DateString([string]$text) {
  if ($null -eq $text) { return '' }
  $s = ([string]$text).Trim()
  if (-not $s) { return '' }
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $s.ToCharArray()) {
    $code = [int][char]$ch
    if ($code -ge 0xFF10 -and $code -le 0xFF19) { [void]$sb.Append([char]($code - 0xFEE0)) }
    else { [void]$sb.Append($ch) }
  }
  $s = ($sb.ToString() -replace '\s+','').Replace('年','-').Replace('月','-').Replace('日','').Replace('号','').Replace('.','-').Replace('/','-').Replace('\','-')
  $s = $s -replace '-+','-'
  $y = (Get-Date).Year
  $m = $null; $d = $null
  if ($s -match '^(\d{4})-(\d{1,2})-(\d{1,2})$') {
    $y = [int]$Matches[1]; $m = [int]$Matches[2]; $d = [int]$Matches[3]
  } elseif ($s -match '^(\d{1,2})-(\d{1,2})$') {
    $m = [int]$Matches[1]; $d = [int]$Matches[2]
  } else {
    return $null
  }
  try {
    $dt = [datetime]::ParseExact(('{0:0000}-{1:00}-{2:00}' -f $y, $m, $d), 'yyyy-MM-dd', $null)
    return $dt.ToString('yyyy-MM-dd')
  } catch { return $null }
}

# 允许加入星期：全周 / 工作日 / 周末 / 自定义
function Get-AllowedWeekdays($mode, $custom) {
  $preset = ([string]$mode).Trim()
  if ($preset -in @('全周','all','每周','全星期')) { return @(1,2,3,4,5,6,7) }
  if ($preset -in @('工作日','weekdays','workday')) { return @(1,2,3,4,5) }
  if ($preset -in @('周末','weekend')) { return @(6,7) }
  $nums = @($custom | ForEach-Object { [int]$_ } | Sort-Object)
  return @($nums)
}

# 某日忙碌度：I = N*a + Σ(T_i*c_i)
# N = 当天已有任务数；T_i = 任务时长（小时，全天任务按 24 小时计）；c_i = 任务重要度系数。
function Get-DateBusy([string]$dateStr, $tasksData, [double]$a = 0.2) {
  $day = @($tasksData.days) | Where-Object { $_.date -eq $dateStr } | Select-Object -First 1
  if (-not $day) { return 0.0 }
  $tasks = @($day.tasks)
  $sum = 0.0
  foreach ($t in $tasks) {
    $c = Get-ImportanceCoefficient $t.importance
    $hours = 0.0
    if ($t.allDay -or [string]$t.start -eq '全天') {
      $hours = 24.0
    } else {
      $sm = [regex]::Match([string]$t.start, '^(\d{1,2}):(\d{2})')
      $em = [regex]::Match([string]$t.end, '^(\d{1,2}):(\d{2})')
      if ($sm.Success -and $em.Success) {
        $mins = ([int]$em.Groups[1].Value * 60 + [int]$em.Groups[2].Value) - ([int]$sm.Groups[1].Value * 60 + [int]$sm.Groups[2].Value)
        if ($mins -gt 0) { $hours = $mins / 60.0 }
      }
    }
    $sum += $hours * $c
  }
  return [math]::Round(($tasks.Count * $a + $sum), 4)
}

# 按规则为指定日期生成任务。
# 参数：
#   $DateStr    目标日期 yyyy-MM-dd
#   $Automatic  $true：仅当日期星期匹配、且当天未生成时创建（常驻进程调用）
#               $false：手动"生成到选中日期"，忽略星期匹配，仍按来源去重
# 返回：新建任务数
function Invoke-WeeklyMaterialize {
  param([string]$DateStr, [bool]$Automatic = $true)

  if ($DateStr -notmatch '^\d{4}-\d{2}-\d{2}$') { return 0 }
  $dt = [datetime]::ParseExact($DateStr, 'yyyy-MM-dd', $null)
  $wd = Get-IsoWeekday $dt

  $rules = Get-RecurringData
  $enabled = @($rules.weekly | Where-Object { $_.enabled })
  if ($enabled.Count -eq 0) { return 0 }

  $tasksData = Get-RecurringTasksData
  $days = @($tasksData.days)
  $day = $days | Where-Object { $_.date -eq $DateStr } | Select-Object -First 1
  if (-not $day) {
    $day = [pscustomobject]@{ date = $DateStr; tasks = @() }
    $days += $day
    $tasksData.days = $days
  }
  $dayTasks = @($day.tasks)
  $created = 0
  $rulesChanged = $false
  $mat = Ensure-RecurringMaterialized $rules
  $genWeekly = @($mat.weekly)
  $matChanged = $false

  foreach ($r in $enabled) {
    $ruleId = [string]$r.id
    $ruleDays = @($r.weekdays | ForEach-Object { [int]$_ })
    if ($ruleDays.Count -eq 0) { continue }

    $key = $ruleId + '|' + $DateStr
    $inReg = ($genWeekly -contains $key)

    if ($Automatic) {
      if ($ruleDays -notcontains $wd) { continue }
      if ([string]$r.lastCreatedDate -eq $DateStr) { continue }
    }

    # 幂等去重：同一规则同一天只生成一次（即使 lastCreatedDate 被手工清掉、或当天任务已被清空/删除）
    $dup = $inReg -or (@($dayTasks | Where-Object {
      ([string]$_.sourceId -eq $ruleId) -and ([string]$_.sourceDate -eq $DateStr)
    }).Count -gt 0)
    if ($dup) {
      if (-not $inReg) { $genWeekly += $key; $matChanged = $true }
      if ($Automatic -and [string]$r.lastCreatedDate -ne $DateStr) {
        $r.lastCreatedDate = $DateStr; $rulesChanged = $true
      }
      continue
    }

    $dayTasks += [pscustomobject]@{
      content    = [string]$r.content
      start      = [string]$r.start
      end        = [string]$r.end
      done       = $false
      sourceId   = $ruleId
      sourceDate = $DateStr
      sourceType = 'weekly'
    }
    $created++
    $genWeekly += $key; $matChanged = $true
    if ($Automatic) { $r.lastCreatedDate = $DateStr; $rulesChanged = $true }
  }

  if ($matChanged) { $mat.weekly = @($genWeekly); $rulesChanged = $true }
  if ($created -gt 0) {
    $day.tasks = @($dayTasks)
    $tasksData.days = $days
    Save-RecurringTasksData $tasksData
  }
  if ($rulesChanged) { Save-RecurringData $rules }

  return $created
}

# 自动创建（常驻进程每 15 秒轮询调用）：
# 遍历「本周今天 -> 本周日」的全部未结束日期，对每一天按星期命中规则生成任务。
# 与单日版 Invoke-WeeklyMaterialize 的区别：
#   - 单日版 -Automatic $true 仅处理传入的那一天；-Automatic $false 供手动"生成到选中日期"。
#   - 本函数一次读取规则与任务数据、一次保存，遍历整周；幂等只依赖 sourceId+sourceDate，
#     不因 lastCreatedDate 单值在多日期间跳变而反复写盘。
function Invoke-WeeklyMaterializeWeek {
  param([string]$DateStr)

  if ($DateStr -notmatch '^\d{4}-\d{2}-\d{2}$') { return 0 }
  $start = [datetime]::ParseExact($DateStr, 'yyyy-MM-dd', $null)
  $end   = $start.AddDays(7 - (Get-IsoWeekday $start))   # 本周日（含）

  $rules = Get-RecurringData
  $enabled = @($rules.weekly | Where-Object { $_.enabled })
  if ($enabled.Count -eq 0) { return 0 }

  $tasksData = Get-RecurringTasksData
  $days = @($tasksData.days)
  $created = 0
  $rulesChanged = $false
  $mat = Ensure-RecurringMaterialized $rules
  $genWeekly = @($mat.weekly)
  $matChanged = $false
  $cur = $start
  while ($cur -le $end) {
    $dstr = $cur.ToString('yyyy-MM-dd')
    $curWd = Get-IsoWeekday $cur
    $day = $days | Where-Object { $_.date -eq $dstr } | Select-Object -First 1
    if (-not $day) {
      $day = [pscustomobject]@{ date = $dstr; tasks = @() }
      $days += $day
      $tasksData.days = $days
    }
    $dayTasks = @($day.tasks)
    foreach ($r in $enabled) {
      $ruleId = [string]$r.id
      $ruleDays = @($r.weekdays | ForEach-Object { [int]$_ })
      if ($ruleDays.Count -eq 0) { continue }
      if ($ruleDays -notcontains $curWd) { continue }
      # 幂等去重：同一规则同一日期只生成一次（含已清空/删除的历史生成记录）
      $key = $ruleId + '|' + $dstr
      $inReg = ($genWeekly -contains $key)
      $inDay = @($dayTasks | Where-Object {
        ([string]$_.sourceId -eq $ruleId) -and ([string]$_.sourceDate -eq $dstr)
      }).Count -gt 0
      if ($inReg -or $inDay) {
        if (-not $inReg) { $genWeekly += $key; $matChanged = $true }
        continue
      }
      $dayTasks += [pscustomobject]@{
        content    = [string]$r.content
        start      = [string]$r.start
        end        = [string]$r.end
        done       = $false
        sourceId   = $ruleId
        sourceDate = $dstr
        sourceType = 'weekly'
      }
      $created++
      $genWeekly += $key; $matChanged = $true
      $r.lastCreatedDate = $dstr; $rulesChanged = $true
    }
    if ($dayTasks.Count -gt 0) { $day.tasks = @($dayTasks) }
    $cur = $cur.AddDays(1)
  }

  if ($matChanged) { $mat.weekly = @($genWeekly); $rulesChanged = $true }
  if ($created -gt 0) { Save-RecurringTasksData $tasksData }
  if ($rulesChanged) { Save-RecurringData $rules }
  return $created
}

# ---------- 长期任务排期 ----------
# I = N*a + Σ(T_i*c_i)；逐条任务选忙碌度最小的可用日期，分配后重新计算忙碌度。
# 生成任务为「全天」并标记 sourceType=longTerm，排序时固定在列表末尾。
# 幂等：scheduleKey = 规则id:第几条，已存在则不重复排期。
function Invoke-LongTermSchedule {
  param([double]$A = 0.2)

  $rules = Get-RecurringData
  $longRules = @($rules.longTerm | Where-Object { $_.enabled })
  if ($longRules.Count -eq 0) { return 0 }

  $tasksData = Get-RecurringTasksData
  $days = @($tasksData.days)
  $created = 0
  $rulesChanged = $false
  $mat = Ensure-RecurringMaterialized $rules
  $genLong = @($mat.longTerm)
  $matChanged = $false

  foreach ($r in $longRules) {
    $startDate = [string]$r.start
    $endDate   = [string]$r.end
    if ($startDate -notmatch '^\d{4}-\d{2}-\d{2}$' -or $endDate -notmatch '^\d{4}-\d{2}-\d{2}$') { continue }
    $from = [datetime]::ParseExact($startDate, 'yyyy-MM-dd', $null)
    $to   = [datetime]::ParseExact($endDate, 'yyyy-MM-dd', $null)
    if ($to -lt $from) { continue }
    $count = [int]$r.count
    if ($count -lt 1) { $count = 1 }
    $allowed = @(Get-AllowedWeekdays ([string]$r.dayMode) $r.weekdays)
    if ($allowed.Count -eq 0) { continue }

    # 候选日期：起止日期范围内、星期允许的全部日期
    $candidates = @()
    $cur = $from
    $guard = 0
    while ($cur -le $to -and $guard -lt 3660) {
      if ($allowed -contains (Get-IsoWeekday $cur)) { $candidates += $cur.ToString('yyyy-MM-dd') }
      $cur = $cur.AddDays(1)
      $guard++
    }
    if ($candidates.Count -eq 0) { continue }

    $label = Get-ImportanceLabel $r.importance
    $coef  = Get-ImportanceCoefficient $label
    $ruleId = [string]$r.id

    for ($k = 0; $k -lt $count; $k++) {
      $scheduleKey = $ruleId + ':' + $k
      $inReg = ($genLong -contains $scheduleKey)
      $exists = $inReg
      if (-not $exists) {
        foreach ($d in $days) {
          if (@($d.tasks | Where-Object { [string]$_.scheduleKey -eq $scheduleKey }).Count -gt 0) { $exists = $true; break }
        }
      }
      if ($exists) {
        # 回填历史排期记录，后续临时任务被清空/删除也不会重复排期
        if (-not $inReg) { $genLong += $scheduleKey; $matChanged = $true }
        continue
      }

      # 每次分配前重新计算所有候选日期忙碌度，分配后动态更新
      $best = $candidates[0]
      $bestLoad = [double]::MaxValue
      foreach ($d in $candidates) {
        $load = Get-DateBusy $d $tasksData $A
        if ($load -lt $bestLoad) { $bestLoad = $load; $best = $d }
      }

      $day = $days | Where-Object { $_.date -eq $best } | Select-Object -First 1
      if (-not $day) {
        $day = [pscustomobject]@{ date = $best; tasks = @() }
        $days += $day
        $tasksData.days = $days
      }
      $dayTasks = @($day.tasks)
      $dayTasks += [pscustomobject]@{
        content      = [string]$r.content
        start        = ''
        end          = ''
        allDay       = $true
        done         = $false
        importance   = $label
        c            = $coef
        sourceId     = $ruleId
        sourceDate   = $best
        sourceType   = 'longTerm'
        scheduleKey  = $scheduleKey
        assignedIndex = $k
      }
      $day.tasks = @($dayTasks)
      $tasksData.days = $days
      $r.lastScheduledDate = $best
      $rulesChanged = $true
      $genLong += $scheduleKey; $matChanged = $true
      $created++
    }
  }

  if ($matChanged) { $mat.longTerm = @($genLong); $rulesChanged = $true }
  if ($created -gt 0) { Save-RecurringTasksData $tasksData }
  if ($rulesChanged) { Save-RecurringData $rules }
  return $created
}
