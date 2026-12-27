# AI 识别预留模块：本地规则解析（可替换为外部大模型接口），关键词重要度绑定。
# 依赖 recurring-lib.ps1 提供 Get-RecurringData / Save-RecurringData / Get-ImportanceCoefficient 等函数。
if (-not (Get-Command Get-DataFile -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'common.ps1') }
$script:AiRoot = $script:SrcDir
$script:AiLib = Join-Path $PSScriptRoot 'recurring-lib.ps1'
if (-not (Get-Command Get-RecurringData -ErrorAction SilentlyContinue)) {
  if (Test-Path $script:AiLib) { . $script:AiLib }
}

function Get-AiKeywords {
  $data = Get-RecurringData
  return @($data.aiKeywords)
}

function Save-AiKeywords($keywords) {
  $data = Get-RecurringData
  $data.aiKeywords = @($keywords)
  Save-RecurringData $data
}

function Get-AiCoefficientA {
  $path = Get-DataFile 'settings.json'
  if (Test-Path $path) {
    try {
      $s = Get-Content -Raw -Encoding UTF8 $path | ConvertFrom-Json
      if ($null -ne $s.busyFactorA) { return [double]$s.busyFactorA }
    } catch { }
  }
  return 0.2
}

# 本地解析：提取摘要、关键词、时间信息；命中配置关键词则绑定其重要度，否则默认「一般」。
# 预留扩展点：如需接入真实 AI，替换本函数内部实现，保持返回字段结构不变即可。
function Invoke-AiParseText {
  param([string]$Text, [string]$FallbackDate = '')

  $raw = ''
  if ($null -ne $Text) { $raw = ([string]$Text).Trim() }
  $keywords = @(Get-AiKeywords)
  $hits = @()
  $bestCoef = -1.0
  $bestLabel = '一般'
  foreach ($k in $keywords) {
    $kw = [string]$k.keyword
    if ($kw -and $raw.Contains($kw)) {
      $hits += $kw
      $label = Get-ImportanceLabel $k.importance
      $coef = Get-ImportanceCoefficient $label
      if ($coef -gt $bestCoef) { $bestCoef = $coef; $bestLabel = $label }
    }
  }
  if ($bestCoef -lt 0) { $bestLabel = '一般'; $bestCoef = Get-ImportanceCoefficient '一般' }

  # 摘要：优先取第一句；过长时截取前 60 个字符
  $summary = $raw -replace '[\r\n]+', ' '
  if ($summary -match '^(.{1,60}?)[。！？!?]') { $summary = $Matches[1] }
  elseif ($summary.Length -gt 60) { $summary = $summary.Substring(0, 60) + '…' }

  # 日期：yyyy-MM-dd / yyyy年M月d日 / M月d日 / M-d / M/d / M.d / 今天 / 明天 / 后天
  # 注意排除时间/节次范围（如「下午3-4点」「第1-2节」），避免被误判成 3月4日 / 1月2日
  $date = ''
  $norm = $raw -replace '\s+', ''
  if ($norm -match '(20\d{2})[年\-/\.](\d{1,2})[月\-/\.](\d{1,2})日?') {
    $date = ConvertTo-DateString ($Matches[1] + '-' + $Matches[2] + '-' + $Matches[3])
  }
  if (-not $date) {
    foreach ($m in [regex]::Matches($norm, '(?<![\d第周])(\d{1,2})(?:月(\d{1,2})[日号]?|[-/\.](\d{1,2})(?![点时节分\d]|[-~至到]))')) {
      $mm = [int]$m.Groups[1].Value
      $dd = if ($m.Groups[2].Success) { $m.Groups[2].Value } else { $m.Groups[3].Value }
      if ($mm -lt 1 -or $mm -gt 12) { continue }
      $cand = ConvertTo-DateString ($mm.ToString() + '-' + $dd)
      if ($cand) { $date = $cand; break }
    }
  }
  if (-not $date) {
    if ($norm -match '今天|今日') {
      $date = (Get-Date).ToString('yyyy-MM-dd')
    } elseif ($norm -match '明天|明日') {
      $date = (Get-Date).AddDays(1).ToString('yyyy-MM-dd')
    } elseif ($norm -match '后天') {
      $date = (Get-Date).AddDays(2).ToString('yyyy-MM-dd')
    }
  }
  if (-not $date) { $date = [string]$FallbackDate }

  # 时间：与任务页 normTime() 对齐，支持 9:05 / 9点 / 9点半 / 9点30分 / 9时30分 写法。
  # 注意：helper 内不得使用 -match，否则会覆盖 $Matches；调用前先把捕获组存入局部变量。
  function ConvertTo-AiMinute([string]$part) {
    if (-not $part) { return 0 }
    if ($part -eq '半') { return 30 }
    $digits = $part -replace '\D', ''
    if (-not $digits) { return 0 }
    return [int]$digits
  }
  $start = ''; $end = ''
  $timeNorm = $raw.Replace('：', ':').Replace('；', ':').Replace(';', ':').Replace('－', '-').Replace('—', '-').Replace('~', '-').Replace('至', '-').Replace('到', '-')
  $timeNorm = $timeNorm -replace '点整', '点' -replace '时整', '时'
  if ($timeNorm -match '(\d{1,2}):(\d{1,2})\s*[-~]\s*(\d{1,2}):(\d{1,2})') {
    $start = ('{0:00}:{1:00}' -f [int]$Matches[1], [int]$Matches[2])
    $end   = ('{0:00}:{1:00}' -f [int]$Matches[3], [int]$Matches[4])
  } elseif ($timeNorm -match '(\d{1,2})[点时](半|\d{1,2}分?)?\s*[-~]\s*(\d{1,2})[点时](半|\d{1,2}分?)?') {
    $c1 = $Matches[1]; $c2 = $Matches[2]; $c3 = $Matches[3]; $c4 = $Matches[4]
    $start = ('{0:00}:{1:00}' -f [int]$c1, (ConvertTo-AiMinute $c2))
    $end   = ('{0:00}:{1:00}' -f [int]$c3, (ConvertTo-AiMinute $c4))
  } elseif ($timeNorm -match '(\d{1,2}):(\d{1,2})') {
    $start = ('{0:00}:{1:00}' -f [int]$Matches[1], [int]$Matches[2])
  } elseif ($timeNorm -match '(\d{1,2})[点时](半|\d{1,2}分?)?') {
    $c1 = $Matches[1]; $c2 = $Matches[2]
    $start = ('{0:00}:{1:00}' -f [int]$c1, (ConvertTo-AiMinute $c2))
  }

  # 中文时段词修正：下午/晚上3点 → 15点；早上12点 → 0点；中午12点不变
  $period = ''
  foreach ($p in @('凌晨','早上','早晨','上午','中午','下午','傍晚','晚上','夜里')) {
    if ($raw.Contains($p)) { $period = $p; break }
  }
  function Fix-AiHour([string]$value) {
    if (-not $value) { return '' }
    $parts = $value.Split(':')
    $h = [int]$parts[0]
    if ($period -in @('下午','傍晚','晚上','夜里') -and $h -lt 12) { $h += 12 }
    elseif ($period -in @('凌晨','早上','早晨','上午') -and $h -eq 12) { $h = 0 }
    elseif ($period -eq '中午' -and $h -ge 1 -and $h -le 5) { $h += 12 }
    # 晚上/夜里 12 点按次日 00:00；中午 11 点保持 11:00
    if ($period -in @('晚上','夜里') -and $h -eq 12) { $h = 0 }
    return ('{0:00}:{1}' -f $h, $parts[1])
  }
  $start = Fix-AiHour $start
  $end   = Fix-AiHour $end

  return [pscustomobject]@{
    summary    = $summary
    keywords   = @($hits)
    date       = $date
    start      = $start
    end        = $end
    importance = $bestLabel
    c          = $bestCoef
  }
}
