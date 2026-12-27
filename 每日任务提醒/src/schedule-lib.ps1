# 课表截图 AI 识别库：默认 DeepSeek API + DeepSeek V4.1 Flash（deepseek-flash）单一视觉模型，直接将截图解析为结构化课表 → 规范化/格式化/导出/导入任务。
# 依赖 common.ps1（路径与 JSON）、ai-client.ps1（OpenAI 兼容接口）。
# 配置文件：%USERPROFILE%\taskreminder\ai-config.json（vision + schedule；兼容读取旧版 ocr/llm 配置，密钥不返回给前端明文）。

if (-not (Get-Command Get-DataFile -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'common.ps1') }
if (-not (Get-Command Invoke-AiChatCompletion -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'ai-client.ps1') }

# ==================== 默认配置 ====================

function Get-DefaultPeriodTimes {
  # 常见高校作息（第 1-12 节），仅用于截图中只有节次、没有具体时间时补齐；可在 ai-config.json 中按本校修改
  $raw = @(
    @('08:00','08:45'), @('08:55','09:40'), @('10:00','10:45'), @('10:55','11:40'),
    @('14:00','14:45'), @('14:55','15:40'), @('16:00','16:45'), @('16:55','17:40'),
    @('19:00','19:45'), @('19:55','20:40'), @('20:50','21:35'), @('21:45','22:30')
  )
  $out = @()
  for ($i = 0; $i -lt $raw.Count; $i++) {
    $out += [pscustomobject]@{ index = $i + 1; start = $raw[$i][0]; end = $raw[$i][1] }
  }
  return $out
}

function Get-DefaultAiConfig {
  return [pscustomobject]@{
    vision = [pscustomobject]@{
      provider = 'openai-compatible'
      baseUrl = 'https://api.deepseek.com'
      model = 'deepseek-flash'
      apiKey = ''
      apiKeyEnv = 'DEEPSEEK_API_KEY'
      prompt = ''
      temperature = 0.1
      timeoutSeconds = 180
      jsonMode = $true
    }
    schedule = [pscustomobject]@{
      termStartDate = ''
      periodTimes = @(Get-DefaultPeriodTimes)
    }
  }
}

# ==================== 基础字符串/日期/时间工具 ====================

function ConvertTo-NormalizedDigits([string]$text) {
  if ($null -eq $text) { return '' }
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $text.ToCharArray()) {
    $code = [int]$ch
    if ($code -ge 0xFF10 -and $code -le 0xFF19) { [void]$sb.Append([char]($code - 0xFF10 + 48)) }
    else { [void]$sb.Append($ch) }
  }
  return $sb.ToString()
}

function ConvertTo-HHmm([string]$value) {
  if ($null -eq $value) { return '' }
  $s = ConvertTo-NormalizedDigits ([string]$value).Trim()
  if (-not $s) { return '' }
  $s = $s -replace '[：∶]', ':' -replace '\s+', ''
  if ($s -match '^(\d{1,2}):(\d{1,2})(?::\d{1,2})?$') {
    $h = [int]$Matches[1]; $m = [int]$Matches[2]
    if ($h -le 23 -and $m -le 59) { return ('{0:00}:{1:00}' -f $h, $m) }
    return ''
  }
  if ($s -match '^(\d{1,2})[点时](半|\d{1,2}分?)?$') {
    $h = [int]$Matches[1]; $mm = $Matches[2]
    if ($mm -eq '半') { $m = 30 }
    elseif ($mm) { $m = [int](($mm -replace '\D', '')) }
    else { $m = 0 }
    if ($h -le 23 -and $m -le 59) { return ('{0:00}:{1:00}' -f $h, $m) }
  }
  return ''
}

function ConvertTo-DateStringOrEmpty([string]$value) {
  if ($null -eq $value) { return '' }
  $s = ConvertTo-NormalizedDigits ([string]$value).Trim()
  if (-not $s) { return '' }
  $y = 0; $m = 0; $d = 0
  if ($s -match '(20\d{2})\s*[年\-/\.]\s*(\d{1,2})\s*[月\-/\.]\s*(\d{1,2})\s*日?') {
    $y = [int]$Matches[1]; $m = [int]$Matches[2]; $d = [int]$Matches[3]
  } else { return '' }
  try {
    $dt = New-Object System.DateTime($y, $m, $d)
    return $dt.ToString('yyyy-MM-dd')
  } catch { return '' }
}

function ConvertTo-DateTimeOrNull([string]$value) {
  $ds = ConvertTo-DateStringOrEmpty $value
  if (-not $ds) { return $null }
  try { return [datetime]::ParseExact($ds, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture) } catch { return $null }
}

function Get-MondayOfDate([datetime]$dt) {
  $dow = [int]$dt.DayOfWeek
  if ($dow -eq 0) { $dow = 7 }
  return $dt.Date.AddDays(-($dow - 1))
}

# 任意日期 → 所在周的周一（yyyy-MM-dd）；无法解析时取本周一
function Get-WeekMonday([string]$dateStr = '') {
  $dt = ConvertTo-DateTimeOrNull $dateStr
  if ($null -eq $dt) { $dt = (Get-Date).Date }
  return (Get-MondayOfDate $dt).ToString('yyyy-MM-dd')
}

function Get-ScheduleDayName([int]$dayOfWeek) {
  $names = @('', '周一', '周二', '周三', '周四', '周五', '周六', '周日')
  if ($dayOfWeek -ge 1 -and $dayOfWeek -le 7) { return $names[$dayOfWeek] }
  return ''
}

function ConvertTo-DayOfWeek($value) {
  if ($null -eq $value) { return 0 }
  if ($value -is [int] -or $value -is [long] -or $value -is [double] -or $value -is [decimal]) {
    $n = [int]$value
    if ($n -eq 0) { return 7 }
    if ($n -ge 1 -and $n -le 7) { return $n }
    return 0
  }
  $s = ([string]$value).Trim().ToLower()
  if (-not $s) { return 0 }
  $map = @{
    '1' = 1; '2' = 2; '3' = 3; '4' = 4; '5' = 5; '6' = 6; '7' = 7; '0' = 7
    '一' = 1; '二' = 2; '三' = 3; '四' = 4; '五' = 5; '六' = 6; '日' = 7; '天' = 7
    'mon' = 1; 'monday' = 1; 'tue' = 2; 'tuesday' = 2; 'wed' = 3; 'wednesday' = 3
    'thu' = 4; 'thursday' = 4; 'fri' = 5; 'friday' = 5; 'sat' = 6; 'saturday' = 6; 'sun' = 7; 'sunday' = 7
  }
  if ($map.ContainsKey($s)) { return [int]$map[$s] }
  if ($s -match '^(?:周|星期|礼拜)\s*([一二三四五六日天1-7])$') {
    $c = $Matches[1]
    if ($map.ContainsKey($c)) { return [int]$map[$c] }
  }
  if ($s -match '^(mon|tue|wed|thu|fri|sat|sun)[a-z]*') {
    $k = $Matches[1]
    if ($map.ContainsKey($k)) { return [int]$map[$k] }
  }
  return 0
}

# 把 [1,2,3,5] 压缩成 "1-3,5"
function Format-IntRanges($numbers) {
  $nums = @($numbers | ForEach-Object { [int]$_ } | Sort-Object -Unique)
  if ($nums.Count -eq 0) { return '' }
  $parts = @()
  $start = $nums[0]; $prev = $nums[0]
  for ($i = 1; $i -lt $nums.Count; $i++) {
    if ($nums[$i] -eq $prev + 1) { $prev = $nums[$i]; continue }
    if ($prev -gt $start) { $parts += ('{0}-{1}' -f $start, $prev) } else { $parts += [string]$start }
    $start = $nums[$i]; $prev = $nums[$i]
  }
  if ($prev -gt $start) { $parts += ('{0}-{1}' -f $start, $prev) } else { $parts += [string]$start }
  return ($parts -join ',')
}

function Format-WeekList($weeks) {
  $r = Format-IntRanges $weeks
  if (-not $r) { return '' }
  return ($r + '周')
}

function Format-SectionList($sections) {
  $r = Format-IntRanges $sections
  if (-not $r) { return '' }
  return ($r + '节')
}

function ConvertTo-IntList($value, [int]$Min = 1, [int]$Max = 30) {
  $out = New-Object System.Collections.Generic.List[int]
  if ($null -eq $value) { return @() }
  foreach ($it in @($value)) {
    if ($null -eq $it) { continue }
    $s = ConvertTo-NormalizedDigits ([string]$it).Trim()
    if (-not $s) { continue }
    foreach ($tok in ($s -split '[,，、/\s]+')) {
      $t = ($tok.Trim() -replace '^第', '' -replace '[节次周]$', '').Trim()
      if (-not $t) { continue }
      if ($t -match '^(\d+)\s*[-~～至到]\s*(\d+)$') {
        $a = [int]$Matches[1]; $b = [int]$Matches[2]
        if ($a -gt $b) { $tmp = $a; $a = $b; $b = $tmp }
        for ($n = $a; $n -le $b -and $n -le $Max; $n++) { if ($n -ge $Min) { [void]$out.Add($n) } }
      } elseif ($t -match '^\d+$') {
        $n = [int]$t
        if ($n -ge $Min -and $n -le $Max) { [void]$out.Add($n) }
      }
    }
  }
  return @($out | Sort-Object -Unique)
}

# 解析周次描述："1-16周" / "1-8,10-16周" / "1-15周(单)" / "2-16双周" / "第3-5周"
function Parse-WeekSpec([string]$text) {
  if (-not $text) { return @() }
  $raw = ConvertTo-NormalizedDigits ([string]$text)
  $s = $raw -replace '（', '(' -replace '）', ')' -replace '，', ',' -replace '、', ',' -replace '；', ','
  $odd = ($s -match '单')
  $even = ($s -match '双')
  $body = $s -replace '第', '' -replace '周', '' -replace '\([^)]*\)', '' -replace '[~～至到]', '-'
  $body = $body -replace '[^\d,\-]', ','
  $out = New-Object System.Collections.Generic.List[int]
  foreach ($tok in ($body -split '[,]+')) {
    $t = $tok.Trim('-')
    if (-not $t) { continue }
    if ($t -match '^(\d+)\s*-\s*(\d+)$') {
      $a = [int]$Matches[1]; $b = [int]$Matches[2]
      if ($a -gt $b) { $tmp = $a; $a = $b; $b = $tmp }
      for ($w = $a; $w -le $b -and $w -le 30; $w++) { if ($w -ge 1) { [void]$out.Add($w) } }
    } elseif ($t -match '^\d+$') {
      $w = [int]$t
      if ($w -ge 1 -and $w -le 30) { [void]$out.Add($w) }
    }
  }
  $arr = @($out | Sort-Object -Unique)
  if ($odd -and -not $even) { $arr = @($arr | Where-Object { $_ % 2 -eq 1 }) }
  elseif ($even -and -not $odd) { $arr = @($arr | Where-Object { $_ % 2 -eq 0 }) }
  return $arr
}

function Get-ScheduleProp($obj, [string[]]$names) {
  if ($null -eq $obj) { return $null }
  foreach ($n in $names) {
    $p = $obj.PSObject.Properties[$n]
    if ($null -ne $p -and $null -ne $p.Value) { return $p.Value }
  }
  return $null
}

# ==================== 配置读取 / 保存 / 脱敏 ====================

function Normalize-PeriodTimes($raw) {
  $defaults = @(Get-DefaultPeriodTimes)
  $items = @($raw)
  $out = @()
  for ($i = 0; $i -lt $defaults.Count; $i++) {
    $d = $defaults[$i]
    $st = [string]$d.start; $en = [string]$d.end
    if ($i -lt $items.Count -and $null -ne $items[$i]) {
      $item = $items[$i]
      $s = ConvertTo-HHmm ([string](Get-ScheduleProp $item @('start', 'startTime', 'from')))
      $e = ConvertTo-HHmm ([string](Get-ScheduleProp $item @('end', 'endTime', 'to')))
      if ($s) { $st = $s }
      if ($e) { $en = $e }
    }
    $out += [pscustomobject]@{ index = $i + 1; start = $st; end = $en }
  }
  return $out
}

function Get-AiConfig {
  $cfg = Get-DefaultAiConfig
  $saved = Read-JsonObject (Get-DataFile 'ai-config.json') $null
  if ($null -ne $saved) {
    # 新格式 vision；旧格式（ocr + llm）自动迁移：取具备视觉能力的 ocr 段，缺失时退回 llm 段
    $src = $null
    foreach ($key in @('vision', 'ocr', 'llm')) {
      $p = $saved.PSObject.Properties[$key]
      if ($p -and $p.Value) { $src = $p.Value; break }
    }
    if ($null -ne $src) {
      $sec = $cfg.vision
      foreach ($field in @('provider', 'baseUrl', 'model', 'apiKey', 'apiKeyEnv', 'prompt', 'timeoutSeconds', 'temperature', 'jsonMode')) {
        $fp = $src.PSObject.Properties[$field]
        if ($fp -and $null -ne $fp.Value) {
          $val = $fp.Value
          if ($field -eq 'timeoutSeconds') { $val = [int]$val }
          elseif ($field -eq 'temperature') { $val = [double]$val }
          elseif ($field -eq 'jsonMode') { $val = [bool]$val }
          else { $val = [string]$val }
          $sec.$field = $val
        }
      }
    }
    $sp = $saved.PSObject.Properties['schedule']
    if ($sp -and $sp.Value) {
      $sv = $sp.Value
      $tp = $sv.PSObject.Properties['termStartDate']
      if ($tp -and $tp.Value) { $cfg.schedule.termStartDate = ConvertTo-DateStringOrEmpty ([string]$tp.Value) }
      $pp = $sv.PSObject.Properties['periodTimes']
      if ($pp -and $pp.Value) { $cfg.schedule.periodTimes = @(Normalize-PeriodTimes @($pp.Value)) }
    }
  }
  return $cfg
}

function Get-MaskedKey([string]$key) {
  if (-not $key) { return '' }
  if ($key.Length -le 8) { return ('*' * $key.Length) }
  return ($key.Substring(0, 3) + '••••' + $key.Substring($key.Length - 4))
}

# 运行期识别模型配置：解析 apiKey（配置优先，其次 apiKeyEnv 环境变量）；含明文密钥，禁止直接返回前端/日志
function Get-AiEngineRuntimeConfig([string]$Engine = 'vision') {
  $cfg = Get-AiConfig
  $sec = $cfg.vision
  $key = [string]$sec.apiKey
  if (-not $key -and $sec.apiKeyEnv) {
    try {
      $ev = [Environment]::GetEnvironmentVariable([string]$sec.apiKeyEnv)
      if ($ev) { $key = [string]$ev }
    } catch { }
  }
  $timeout = 180
  if ($null -ne $sec.timeoutSeconds -and [int]$sec.timeoutSeconds -gt 0) { $timeout = [int]$sec.timeoutSeconds }
  $temp = 0.1
  if ($null -ne $sec.temperature) { $temp = [double]$sec.temperature }
  return [pscustomobject]@{
    engine = 'vision'
    provider = [string]$sec.provider
    baseUrl = [string]$sec.baseUrl
    model = [string]$sec.model
    apiKey = $key
    apiKeyEnv = [string]$sec.apiKeyEnv
    prompt = [string]$sec.prompt
    timeoutSeconds = $timeout
    temperature = $temp
    jsonMode = [bool]$sec.jsonMode
  }
}

# 返回给前端/CLI 的配置：密钥脱敏，仅告知是否已配置与来源
function Get-AiConfigPublic {
  $cfg = Get-AiConfig
  $sec = $cfg.vision
  $key = ''; $source = ''
  if ($sec.apiKey) { $key = [string]$sec.apiKey; $source = 'config' }
  elseif ($sec.apiKeyEnv) {
    try {
      $ev = [Environment]::GetEnvironmentVariable([string]$sec.apiKeyEnv)
      if ($ev) { $key = [string]$ev; $source = 'env' }
    } catch { }
  }
  $isLocal = [bool](Test-AiLocalBaseUrl ([string]$sec.baseUrl))
  $vision = [pscustomobject]@{
    provider = [string]$sec.provider
    baseUrl = [string]$sec.baseUrl
    model = [string]$sec.model
    apiKeyEnv = [string]$sec.apiKeyEnv
    hasKey = [bool]($key -ne '')
    keySource = $source
    apiKeyMasked = (Get-MaskedKey $key)
    isLocal = $isLocal
    ready = [bool](($key -ne '') -or $isLocal)
    timeoutSeconds = [int]$sec.timeoutSeconds
    temperature = [double]$sec.temperature
    jsonMode = [bool]$sec.jsonMode
    prompt = [string]$sec.prompt
  }
  return [pscustomobject]@{
    vision = $vision
    schedule = [pscustomobject]@{
      termStartDate = [string]$cfg.schedule.termStartDate
      periodTimes = @($cfg.schedule.periodTimes)
    }
    configPath = (Join-Path $script:DataDir 'ai-config.json')
    ready = [bool]$vision.ready
  }
}

function Save-AiConfigFromPayload {
  param($Payload)
  if ($null -eq $Payload) { throw '配置内容为空' }
  $cfg = Get-AiConfig
  # 新格式 vision；兼容旧请求体里的 ocr / llm 段名
  $vIn = $null
  foreach ($key in @('vision', 'ocr', 'llm')) {
    $p = $Payload.PSObject.Properties[$key]
    if ($p -and $p.Value) { $vIn = $p.Value; break }
  }
  if ($null -ne $vIn) {
    $sec = $cfg.vision
    $oldBaseUrl = ([string]$sec.baseUrl).Trim()
    $newKeyProvided = $false
    $keyCleared = $false
    foreach ($field in @('provider', 'baseUrl', 'model', 'apiKeyEnv', 'prompt')) {
      $fp = $vIn.PSObject.Properties[$field]
      if ($fp -and $null -ne $fp.Value) { $sec.$field = ([string]$fp.Value).Trim() }
    }
    $fp = $vIn.PSObject.Properties['timeoutSeconds']
    if ($fp -and $null -ne $fp.Value -and [string]$fp.Value -ne '') {
      $sec.timeoutSeconds = [Math]::Max(5, [Math]::Min(600, [int]$fp.Value))
    }
    $fp = $vIn.PSObject.Properties['temperature']
    if ($fp -and $null -ne $fp.Value -and [string]$fp.Value -ne '') {
      $sec.temperature = [Math]::Max(0, [Math]::Min(2, [double]$fp.Value))
    }
    $fp = $vIn.PSObject.Properties['jsonMode']
    if ($fp -and $null -ne $fp.Value) { $sec.jsonMode = [bool]$fp.Value }
    # API Key：留空或脱敏占位（含 • 或 *）视为保持原值；clearApiKey=true 才清空
    $clear = $vIn.PSObject.Properties['clearApiKey']
    $kp = $vIn.PSObject.Properties['apiKey']
    if ($clear -and $clear.Value -eq $true) { $sec.apiKey = ''; $keyCleared = $true }
    elseif ($kp -and $null -ne $kp.Value) {
      $rawKey = ([string]$kp.Value).Trim()
      if ($rawKey -and $rawKey -notmatch '[•*]') { $sec.apiKey = $rawKey; $newKeyProvided = $true }
    }
    if ($sec.baseUrl -and $sec.baseUrl -notmatch '^https?://') { throw '识别模型的接口地址需以 http:// 或 https:// 开头' }
    # 接口地址变化且未重新填写 Key：清空旧 Key，避免把已保存的 Key 发往新接口地址
    if (-not $newKeyProvided -and -not $keyCleared -and ([string]$sec.baseUrl).Trim() -ne $oldBaseUrl) {
      $sec.apiKey = ''
    }
  }
  $sp = $Payload.PSObject.Properties['schedule']
  if ($sp -and $sp.Value) {
    $sv = $sp.Value
    $tp = $sv.PSObject.Properties['termStartDate']
    if ($tp) {
      $rawDate = ([string]$tp.Value).Trim()
      if (-not $rawDate) { $cfg.schedule.termStartDate = '' }
      else {
        $nd = ConvertTo-DateStringOrEmpty $rawDate
        if (-not $nd) { throw '学期第 1 周周一日期格式应为 yyyy-MM-dd' }
        $cfg.schedule.termStartDate = $nd
      }
    }
    $pp = $sv.PSObject.Properties['periodTimes']
    if ($pp -and $null -ne $pp.Value) { $cfg.schedule.periodTimes = @(Normalize-PeriodTimes @($pp.Value)) }
  }
  $cfg.schedule.termStartDate = ConvertTo-DateStringOrEmpty ([string]$cfg.schedule.termStartDate)
  Write-JsonFileUtf8 (Get-DataFile 'ai-config.json') $cfg 12
  return (Get-AiConfigPublic)
}

# ==================== 图片与 OCR ====================

function ConvertTo-ImageDataUrl([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "找不到图片文件：$Path" }
  $ext = [System.IO.Path]::GetExtension($Path).ToLower()
  $mime = ''
  switch ($ext) {
    '.png' { $mime = 'image/png' }
    '.jpg' { $mime = 'image/jpeg' }
    '.jpeg' { $mime = 'image/jpeg' }
    '.webp' { $mime = 'image/webp' }
    '.bmp' { $mime = 'image/bmp' }
    '.gif' { $mime = 'image/gif' }
    default { throw "不支持的图片格式：$ext（支持 png / jpg / jpeg / webp / bmp / gif）" }
  }
  $bytes = [System.IO.File]::ReadAllBytes($Path)
  if ($bytes.Length -gt 12MB) { throw "图片过大（$([Math]::Round($bytes.Length / 1MB, 1)) MB），请压缩到 12 MB 以内" }
  return ('data:' + $mime + ';base64,' + [Convert]::ToBase64String($bytes))
}

function Clear-OcrText([string]$Text) {
  if ($null -eq $Text) { return '' }
  $t = $Text.Trim()
  $t = $t -replace '(?s)^```[a-zA-Z]*\s*', '' -replace '(?s)```\s*$', ''
  $t = $t -replace "`r`n", "`n" -replace "`r", "`n"
  $t = $t -replace "`n{3,}", "`n`n"
  return $t.Trim()
}

# OCR：把课表截图交给视觉/OCR 模型，返回识别到的纯文字
function Invoke-ScheduleOcrDataUrl {
  param([string]$DataUrl, $RuntimeConfig = $null)
  if (-not $DataUrl -or $DataUrl -notmatch '^data:image/[a-zA-Z0-9.+-]+;base64,.+') {
    throw '图片数据格式无效：需要 data:image/...;base64,... 形式'
  }
  $comma = $DataUrl.IndexOf(',')
  $b64 = $DataUrl.Substring($comma + 1)
  if ($b64.Length -gt 16MB) { throw '图片数据过大，请压缩后重试（建议不超过 8 MB）' }
  $rt = if ($null -ne $RuntimeConfig) { $RuntimeConfig } else { Get-AiEngineRuntimeConfig 'vision' }
  $note = if ($rt.prompt) { $rt.prompt } else { '请识别这张课表截图中的全部文字。尽量保持表格的行列结构：每行一条，单元格之间用空格或制表符分隔；不要总结、不要遗漏、不要添加图中不存在的内容。' }
  $content = @(
    [ordered]@{ type = 'text'; text = $note },
    [ordered]@{ type = 'image_url'; image_url = [ordered]@{ url = $DataUrl } }
  )
  $messages = @(
    [ordered]@{ role = 'system'; content = '你是专业的课表截图 OCR 引擎，只负责准确输出图片中的文字，不解释、不总结。' },
    [ordered]@{ role = 'user'; content = $content }
  )
  $text = Invoke-AiChatCompletion -Config $rt -Messages $messages -EngineName '识别模型' -Temperature 0 -TimeoutSeconds $rt.timeoutSeconds
  $clean = Clear-OcrText $text
  if (-not $clean) { throw '识别模型没有返回任何文字，请检查图片是否清晰' }
  return $clean
}

function Invoke-ScheduleOcrFile {
  param([string]$Path)
  $dataUrl = ConvertTo-ImageDataUrl $Path
  return (Invoke-ScheduleOcrDataUrl -DataUrl $dataUrl)
}

# 生成一张带文字的测试小图，用于「测试连接」验证 OCR 链路是否真正可用
function New-OcrTestImageDataUrl {
  try {
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    $bmp = New-Object System.Drawing.Bitmap(460, 130)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::White)
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $f1 = New-Object System.Drawing.Font('Microsoft YaHei', 18, [System.Drawing.FontStyle]::Bold)
    $f2 = New-Object System.Drawing.Font('Microsoft YaHei', 13)
    $g.DrawString('课表测试', $f1, [System.Drawing.Brushes]::Black, 16, 14)
    $g.DrawString('周一 08:00-09:40 高等数学 教101', $f2, [System.Drawing.Brushes]::Black, 16, 70)
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bytes = $ms.ToArray()
    $g.Dispose(); $bmp.Dispose(); $ms.Dispose(); $f1.Dispose(); $f2.Dispose()
    return ('data:image/png;base64,' + [Convert]::ToBase64String($bytes))
  } catch { return '' }
}

# ==================== LLM 解析课表 ====================

$script:ScheduleJsonSpec = @'
JSON 结构如下：
{
  "title": "课表标题（如 2025-2026学年第一学期课表，没有则空字符串）",
  "termStartDate": "第1周周一的日期 yyyy-MM-dd，图中没有明确信息则留空字符串",
  "courses": [
    {
      "name": "课程名称",
      "teacher": "教师姓名，没有则空字符串",
      "location": "上课地点/教室，没有则空字符串",
      "dayOfWeek": 1,
      "sections": [1, 2],
      "startTime": "08:00",
      "endTime": "09:40",
      "weeks": [1, 2, 3],
      "weekText": "1-16周",
      "raw": "该课程对应的原始文字片段"
    }
  ],
  "warnings": ["无法确定的信息说明"]
}
规则：
1. dayOfWeek 用 1-7 表示周一到周日。
2. 时间使用 24 小时制 HH:mm。仅当图片/文字中明确写出上课时间（或给出节次-时间对照表）时才填写 startTime/endTime；如果只有节次没有具体时间，startTime 和 endTime 必须留空字符串，由程序按配置补齐。
3. sections 是节次序号数组，如第 1-2 节写 [1,2]；没有节次信息写 []。
4. weeks 是周次整数数组：如“1-16周”写 1 到 16 的全部整数；“1-8,10-16周(单)”只保留单周；“2-16周(双)”只保留双周。解析不出周次写 []。
5. 同一门课若在不同星期、不同节次或不同周次分开显示，应拆成多条记录；同一单元格不要重复输出。
6. 忠实于截图/原始文字，不要编造课程、教师或地点；无法辨识的字段留空，并在 warnings 中说明。
7. 输出必须是合法 JSON，不要出现尾随逗号或注释。
'@

$script:ScheduleSystemPrompt = "你是一个课表结构化解析助手。用户会给出课表文字（可能包含 OCR 噪声、错位、重复），请把它解析为严格的 JSON。`n只输出一个 JSON 对象，不要输出 Markdown 代码块、解释或多余文字。`n" + $script:ScheduleJsonSpec
$script:ScheduleVisionSystemPrompt = "你是一个具备 OCR/视觉能力的课表识别助手。用户会给出课表截图，请直接识别图中的全部文字并解析为严格的 JSON，不需要单独输出 OCR 文字。`n只输出一个 JSON 对象，不要输出 Markdown 代码块、解释或多余文字。`n" + $script:ScheduleJsonSpec

function ConvertFrom-ScheduleJson([string]$raw) {
  if ([string]::IsNullOrWhiteSpace($raw)) { throw '模型输出为空' }
  $t = $raw.Trim()
  if ($t.Length -gt 0 -and $t[0] -eq [char]0xFEFF) { $t = $t.Substring(1) }
  # 去掉 Markdown 代码块围栏
  $fence = [regex]::Match($t, '(?s)```(?:json)?\s*(.*?)```')
  if ($fence.Success -and $fence.Groups[1].Value.Trim()) { $t = $fence.Groups[1].Value.Trim() }
  $first = $t.IndexOf('{'); $last = $t.LastIndexOf('}')
  if ($first -lt 0 -or $last -le $first) { throw '模型输出中没有找到 JSON 对象' }
  $json = $t.Substring($first, $last - $first + 1)
  $json = $json -replace ',\s*([}\]])', '$1'
  try { $obj = $json | ConvertFrom-Json } catch { throw "JSON 语法错误：$($_.Exception.Message)" }
  if ($obj -is [array]) { $obj = $obj[0] }
  if ($null -eq $obj) { throw 'JSON 解析结果为空' }
  return $obj
}

function Invoke-ScheduleParse {
  param([string]$Text, $RuntimeConfig = $null)
  if ([string]::IsNullOrWhiteSpace($Text)) { throw '课表文字为空，无法解析；请先识别图片或填写文字' }
  $rt = if ($null -ne $RuntimeConfig) { $RuntimeConfig } else { Get-AiEngineRuntimeConfig 'vision' }
  $todayStr = (Get-Date).ToString('yyyy-MM-dd')
  $userText = "今天是 $todayStr。以下是课表文字（可能是截图 OCR 结果）：`n<ocr_text>`n$($Text.Trim())`n</ocr_text>`n请按要求只输出一个 JSON 对象。"
  $baseMessages = @(
    [ordered]@{ role = 'system'; content = $script:ScheduleSystemPrompt },
    [ordered]@{ role = 'user'; content = $userText }
  )
  $lastErr = ''
  $prevRaw = ''
  for ($attempt = 1; $attempt -le 2; $attempt++) {
    $msgs = $baseMessages
    if ($attempt -eq 2 -and $prevRaw) {
      $msgs = @($baseMessages) + @(
        [ordered]@{ role = 'assistant'; content = $prevRaw },
        [ordered]@{ role = 'user'; content = '上面的输出不是合法 JSON。请只输出一个符合要求的 JSON 对象，不要包含 Markdown 代码块、注释或解释。' }
      )
    }
    $raw = Invoke-AiChatCompletion -Config $rt -Messages $msgs -EngineName '识别模型' -Temperature $rt.temperature -TimeoutSeconds $rt.timeoutSeconds -JsonMode:$rt.jsonMode
    $prevRaw = $raw
    try {
      $obj = ConvertFrom-ScheduleJson $raw
      return (ConvertTo-NormalizedSchedule $obj)
    } catch { $lastErr = $_.Exception.Message }
  }
  throw "识别模型输出无法解析为课表 JSON：$lastErr"
}

# 单模型主路径：把课表截图直接交给具备 OCR/视觉能力的模型，一次返回结构化课表。
# 若模型只输出纯文字（不擅长直接输出 JSON），则把该文字交给同一模型做文本结构化（仍为单一模型配置）。
function Invoke-ScheduleVisionParse {
  param([string]$DataUrl, $RuntimeConfig = $null)
  if (-not $DataUrl -or $DataUrl -notmatch '^data:image/[a-zA-Z0-9.+-]+;base64,.+') {
    throw '图片数据格式无效：需要 data:image/...;base64,... 形式'
  }
  $comma = $DataUrl.IndexOf(',')
  $b64 = $DataUrl.Substring($comma + 1)
  if ($b64.Length -gt 16MB) { throw '图片数据过大，请压缩后重试（建议不超过 8 MB）' }
  $rt = if ($null -ne $RuntimeConfig) { $RuntimeConfig } else { Get-AiEngineRuntimeConfig 'vision' }
  $todayStr = (Get-Date).ToString('yyyy-MM-dd')
  $note = "今天是 $todayStr。请识别这张课表截图并按要求只输出一个 JSON 对象。"
  if ($rt.prompt) { $note += "`n补充要求：$($rt.prompt)" }
  $content = @(
    [ordered]@{ type = 'text'; text = $note },
    [ordered]@{ type = 'image_url'; image_url = [ordered]@{ url = $DataUrl } }
  )
  $baseMessages = @(
    [ordered]@{ role = 'system'; content = $script:ScheduleVisionSystemPrompt },
    [ordered]@{ role = 'user'; content = $content }
  )
  $lastErr = ''
  $prevRaw = ''
  $firstRaw = ''
  for ($attempt = 1; $attempt -le 2; $attempt++) {
    $msgs = $baseMessages
    if ($attempt -eq 2 -and $prevRaw) {
      $msgs = @($baseMessages) + @(
        [ordered]@{ role = 'assistant'; content = $prevRaw },
        [ordered]@{ role = 'user'; content = '上面的输出不是合法 JSON。请只输出一个符合要求的 JSON 对象，不要包含 Markdown 代码块、注释或解释。' }
      )
    }
    $raw = Invoke-AiChatCompletion -Config $rt -Messages $msgs -EngineName '识别模型' -Temperature $rt.temperature -TimeoutSeconds $rt.timeoutSeconds -JsonMode:$rt.jsonMode
    if (-not $firstRaw) { $firstRaw = $raw }
    $prevRaw = $raw
    try {
      $obj = ConvertFrom-ScheduleJson $raw
      return [pscustomobject]@{ schedule = (ConvertTo-NormalizedSchedule $obj); rawText = $raw; ocrText = ''; usedTextFallback = $false }
    } catch { $lastErr = $_.Exception.Message }
  }
  if ($firstRaw -match '无法查看|无法识别图片|不支持图片|看不到图片|未提供图片|no image|can''t see|cannot see|unable to view') {
    throw '识别模型未能读取图片：请确认该模型支持视觉/图片输入（默认 DeepSeek API + DeepSeek V4.1 Flash / deepseek-flash 已支持），而非纯文本模型。'
  }
  # 兜底：模型可能只输出了 OCR 文字，用同一模型再做一次文本结构化为 JSON
  $ocrText = Clear-OcrText $firstRaw
  if ($ocrText -and $ocrText -notmatch '^\s*[\{\[]') {
    try {
      $sched = Invoke-ScheduleParse -Text $ocrText -RuntimeConfig $rt
      return [pscustomobject]@{ schedule = $sched; rawText = $firstRaw; ocrText = $ocrText; usedTextFallback = $true }
    } catch { $lastErr = $_.Exception.Message }
  }
  throw "识别模型输出无法解析为课表 JSON：$lastErr（该模型可能不支持按指令输出 JSON，建议使用默认的 DeepSeek API + DeepSeek V4.1 Flash / deepseek-flash，或换用其他具备视觉与指令跟随能力的模型）"
}

# 把模型返回的任意结构规范化为统一课表对象，并补齐节次对应的时间
function ConvertTo-NormalizedSchedule {
  param($Raw)
  $cfg = Get-AiConfig
  $periods = @($cfg.schedule.periodTimes)
  if ($periods.Count -eq 0) { $periods = @(Get-DefaultPeriodTimes) }
  $warnings = New-Object System.Collections.ArrayList
  $title = ([string](Get-ScheduleProp $Raw @('title', 'name', 'tableName'))).Trim()
  $termStart = ConvertTo-DateStringOrEmpty ([string](Get-ScheduleProp $Raw @('termStartDate', 'startDate', 'termStart')))
  $rawWarnings = Get-ScheduleProp $Raw @('warnings', 'notes')
  if ($rawWarnings) {
    foreach ($w in @($rawWarnings)) {
      $ws = ([string]$w).Trim()
      if ($ws) { [void]$warnings.Add($ws) }
    }
  }
  $rawCourses = Get-ScheduleProp $Raw @('courses', 'items', 'lessons', 'classes', 'schedule')
  if ($null -eq $rawCourses) { $rawCourses = @() }
  $map = [ordered]@{}
  $idx = 0
  foreach ($rc in @($rawCourses)) {
    $idx++
    if ($null -eq $rc) { continue }
    $name = ([string](Get-ScheduleProp $rc @('name', 'course', 'courseName', 'title'))).Trim()
    if (-not $name) { [void]$warnings.Add("第 $idx 条记录缺少课程名称，已跳过"); continue }
    $teacher = ([string](Get-ScheduleProp $rc @('teacher', 'instructor', 'professor'))).Trim()
    $location = ([string](Get-ScheduleProp $rc @('location', 'room', 'classroom', 'place', 'address'))).Trim()
    $day = ConvertTo-DayOfWeek (Get-ScheduleProp $rc @('dayOfWeek', 'day', 'weekday'))
    if ($day -lt 1) { [void]$warnings.Add("课程「$name」缺少有效的星期信息，已跳过"); continue }
    $sections = @(ConvertTo-IntList (Get-ScheduleProp $rc @('sections', 'section', 'periods', 'period')) 1 20)
    $weekTextRaw = ([string](Get-ScheduleProp $rc @('weekText', 'weeksText', 'week', 'weeksDesc'))).Trim()
    $weeks = @(ConvertTo-IntList (Get-ScheduleProp $rc @('weeks')) 1 30)
    if ($weeks.Count -eq 0 -and $weekTextRaw) { $weeks = @(Parse-WeekSpec $weekTextRaw) }
    if (-not $weekTextRaw) { $weekTextRaw = Format-WeekList $weeks }
    $startRaw = [string](Get-ScheduleProp $rc @('startTime', 'start', 'beginTime', 'timeStart'))
    $endRaw = [string](Get-ScheduleProp $rc @('endTime', 'end', 'finishTime', 'timeEnd'))
    $start = ConvertTo-HHmm $startRaw
    $end = ConvertTo-HHmm $endRaw
    if ((-not $start -or -not $end) -and $startRaw -and $startRaw -match '[-~～至到]') {
      $parts = $startRaw -split '[-~～至到]'
      if (-not $start) { $start = ConvertTo-HHmm ([string]$parts[0]) }
      if (-not $end -and $parts.Count -ge 2) { $end = ConvertTo-HHmm ([string]$parts[-1]) }
    }
    if ((-not $start -or -not $end) -and $sections.Count -gt 0) {
      $minS = [int](($sections | Measure-Object -Minimum).Minimum)
      $maxS = [int](($sections | Measure-Object -Maximum).Maximum)
      if ($minS -ge 1 -and $minS -le $periods.Count -and $maxS -ge 1 -and $maxS -le $periods.Count) {
        if (-not $start) { $start = [string]$periods[$minS - 1].start }
        if (-not $end) { $end = [string]$periods[$maxS - 1].end }
      }
    }
    if (-not $start -or -not $end) {
      [void]$warnings.Add("课程「$name」（$(Get-ScheduleDayName $day)）缺少上课时间，且无法由节次补齐，已保留空时间")
    }
    $rawText = ([string](Get-ScheduleProp $rc @('raw', 'rawText', 'source', 'text'))).Trim()
    $key = (@($name.ToLower(), $teacher.ToLower(), $location.ToLower(), $day, ($sections -join ','), $start, $end) -join '|')
    if ($map.Contains($key)) {
      $ex = $map[$key]
      $merged = @(@($ex.weeks) + @($weeks) | Sort-Object -Unique)
      $ex.weeks = @($merged)
      $ex.weekText = Format-WeekList $merged
      continue
    }
    $map[$key] = [pscustomobject]@{
      name = $name
      teacher = $teacher
      location = $location
      dayOfWeek = $day
      sections = @($sections)
      startTime = $start
      endTime = $end
      weeks = @($weeks)
      weekText = $weekTextRaw
      raw = $rawText
    }
  }
  $courses = @($map.Values)
  $courses = @($courses | Sort-Object @{ Expression = { $_.dayOfWeek } }, @{ Expression = { if ($_.startTime) { $_.startTime } else { '99:99' } } }, @{ Expression = { $_.name } })
  if ($courses.Count -eq 0) { [void]$warnings.Add('未从文字中识别到任何课程，请检查截图清晰度，或手动修正 OCR 文字后重新解析') }
  $warnArr = @($warnings | Select-Object -Unique)
  return [pscustomobject]@{
    schemaVersion = 1
    title = $title
    termStartDate = $termStart
    generatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    courses = $courses
    warnings = $warnArr
  }
}

# ==================== 格式化输出 ====================

function Format-ScheduleText {
  param($Schedule)
  $lines = New-Object System.Collections.ArrayList
  $title = [string]$Schedule.title
  if (-not $title) { $title = '课程表' }
  [void]$lines.Add("课表：$title")
  $meta = "共 $($Schedule.courses.Count) 条上课安排"
  if ($Schedule.termStartDate) { $meta += " · 学期第 1 周周一：$($Schedule.termStartDate)" }
  [void]$lines.Add($meta)
  [void]$lines.Add(('─' * 38))
  if (@($Schedule.courses).Count -eq 0) {
    [void]$lines.Add('（未识别到课程）')
  } else {
    for ($d = 1; $d -le 7; $d++) {
      $list = @($Schedule.courses | Where-Object { $_.dayOfWeek -eq $d })
      if ($list.Count -eq 0) { continue }
      [void]$lines.Add("【$(Get-ScheduleDayName $d)】")
      foreach ($c in $list) {
        $time = if ($c.startTime -or $c.endTime) { "$($c.startTime)-$($c.endTime)" } else { '时间未知' }
        $line = "  {0,-12} {1}" -f $time, $c.name
        if ($c.location) { $line += "  @$($c.location)" }
        if ($c.teacher) { $line += "  $($c.teacher)" }
        if ($c.weekText) { $line += "  $($c.weekText)" }
        if (@($c.sections).Count -gt 0) { $line += "  [$(Format-SectionList $c.sections)]" }
        [void]$lines.Add($line)
      }
    }
  }
  $warns = @($Schedule.warnings)
  if ($warns.Count -gt 0) {
    [void]$lines.Add(('─' * 38))
    [void]$lines.Add('提示：')
    foreach ($w in $warns) { [void]$lines.Add("  · $w") }
  }
  return ($lines -join "`r`n")
}

function ConvertTo-ScheduleMarkdown {
  param($Schedule)
  $sb = New-Object System.Text.StringBuilder
  $title = ([string]$Schedule.title)
  if (-not $title) { $title = '课程表' }
  [void]$sb.AppendLine("# $title")
  [void]$sb.AppendLine()
  $meta = "- 上课安排：$($Schedule.courses.Count) 条"
  if ($Schedule.termStartDate) { $meta += "`n- 学期第 1 周周一：$($Schedule.termStartDate)" }
  $meta += "`n- 生成时间：$($Schedule.generatedAt)"
  [void]$sb.AppendLine($meta)
  [void]$sb.AppendLine()
  [void]$sb.AppendLine('| 星期 | 节次 | 时间 | 课程 | 教师 | 地点 | 周次 |')
  [void]$sb.AppendLine('| --- | --- | --- | --- | --- | --- | --- |')
  foreach ($c in @($Schedule.courses)) {
    $cells = @(
      (Get-ScheduleDayName $c.dayOfWeek),
      (Format-SectionList $c.sections),
      ("$($c.startTime)-$($c.endTime)"),
      $c.name, $c.teacher, $c.location, $c.weekText
    )
    $escaped = @($cells | ForEach-Object { (([string]$_).Replace('|', '\|')) -replace "`r?`n", ' ' })
    [void]$sb.AppendLine('| ' + ($escaped -join ' | ') + ' |')
  }
  if (@($Schedule.warnings).Count -gt 0) {
    [void]$sb.AppendLine()
    [void]$sb.AppendLine('> 提示：')
    foreach ($w in @($Schedule.warnings)) { [void]$sb.AppendLine("> - $w") }
  }
  return $sb.ToString().TrimEnd() + "`r`n"
}

function ConvertTo-CsvField([string]$value) {
  if ($null -eq $value) { return '' }
  $s = [string]$value
  if ($s -match '[",\r\n]') { return '"' + ($s.Replace('"', '""')) + '"' }
  return $s
}

function ConvertTo-ScheduleCsv {
  param($Schedule)
  $lines = New-Object System.Collections.ArrayList
  [void]$lines.Add('星期,节次,开始时间,结束时间,课程名称,教师,地点,周次,原始文字')
  foreach ($c in @($Schedule.courses)) {
    $cells = @(
      (Get-ScheduleDayName $c.dayOfWeek),
      (Format-SectionList $c.sections),
      $c.startTime, $c.endTime, $c.name, $c.teacher, $c.location, $c.weekText, $c.raw
    )
    [void]$lines.Add((@($cells | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ','))
  }
  return (($lines -join "`r`n") + "`r`n")
}

function Escape-IcsText([string]$text) {
  if ($null -eq $text) { return '' }
  return ([string]$text).Replace('\', '\\').Replace(';', '\;').Replace(',', '\,').Replace("`r`n", '\n').Replace("`n", '\n')
}

function ConvertTo-ScheduleIcs {
  param($Schedule, [string]$Week1Monday = '')
  $cfg = Get-AiConfig
  $candidate = ''
  if ($Week1Monday) { $candidate = $Week1Monday }
  elseif ($Schedule.termStartDate) { $candidate = [string]$Schedule.termStartDate }
  elseif ($cfg.schedule.termStartDate) { $candidate = [string]$cfg.schedule.termStartDate }
  $w1dt = ConvertTo-DateTimeOrNull (Get-WeekMonday $candidate)
  if ($null -eq $w1dt) { $w1dt = Get-MondayOfDate (Get-Date) }
  $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
  $title = ([string]$Schedule.title); if (-not $title) { $title = '课程表' }
  $lines = New-Object System.Collections.ArrayList
  [void]$lines.Add('BEGIN:VCALENDAR')
  [void]$lines.Add('VERSION:2.0')
  [void]$lines.Add('PRODID:-//Daily Task Reminder//Course Schedule//CN')
  [void]$lines.Add('CALSCALE:GREGORIAN')
  [void]$lines.Add('METHOD:PUBLISH')
  [void]$lines.Add('X-WR-CALNAME:' + (Escape-IcsText $title))
  [void]$lines.Add('X-WR-TIMEZONE:Asia/Shanghai')
  [void]$lines.Add('BEGIN:VTIMEZONE')
  [void]$lines.Add('TZID:Asia/Shanghai')
  [void]$lines.Add('BEGIN:STANDARD')
  [void]$lines.Add('DTSTART:19700101T000000')
  [void]$lines.Add('TZOFFSETFROM:+0800')
  [void]$lines.Add('TZOFFSETTO:+0800')
  [void]$lines.Add('TZNAME:CST')
  [void]$lines.Add('END:STANDARD')
  [void]$lines.Add('END:VTIMEZONE')
  $count = 0
  foreach ($c in @($Schedule.courses)) {
    if (-not $c.startTime -or -not $c.endTime) { continue }
    $mStart = [regex]::Match([string]$c.startTime, '^(\d{2}):(\d{2})$')
    $mEnd = [regex]::Match([string]$c.endTime, '^(\d{2}):(\d{2})$')
    if (-not $mStart.Success -or -not $mEnd.Success) { continue }
    $sh = $mStart.Groups[1].Value; $sm = $mStart.Groups[2].Value
    $eh = $mEnd.Groups[1].Value; $em = $mEnd.Groups[2].Value
    $weeks = @($c.weeks)
    if ($weeks.Count -eq 0) { $weeks = @(1) }
    foreach ($wk in $weeks) {
      if ($count -ge 4000) { break }
      if ($wk -lt 1 -or $wk -gt 30) { continue }
      $dayOffset = [int]$c.dayOfWeek - 1
      $date = $w1dt.AddDays(($wk - 1) * 7 + $dayOffset).ToString('yyyyMMdd')
      $desc = @()
      if ($c.teacher) { $desc += ('教师：' + $c.teacher) }
      if ($c.weekText) { $desc += ('周次：' + $c.weekText) }
      if (@($c.sections).Count -gt 0) { $desc += ('节次：' + (Format-SectionList $c.sections)) }
      [void]$lines.Add('BEGIN:VEVENT')
      [void]$lines.Add('UID:' + [guid]::NewGuid().ToString('N') + '@daily-task-reminder')
      [void]$lines.Add('DTSTAMP:' + $stamp)
      [void]$lines.Add("DTSTART;TZID=Asia/Shanghai:${date}T${sh}${sm}00")
      [void]$lines.Add("DTEND;TZID=Asia/Shanghai:${date}T${eh}${em}00")
      [void]$lines.Add('SUMMARY:' + (Escape-IcsText $c.name))
      if ($c.location) { [void]$lines.Add('LOCATION:' + (Escape-IcsText $c.location)) }
      if ($desc.Count -gt 0) { [void]$lines.Add('DESCRIPTION:' + (Escape-IcsText ($desc -join "`n"))) }
      [void]$lines.Add('END:VEVENT')
      $count++
    }
  }
  [void]$lines.Add('END:VCALENDAR')
  return (($lines -join "`r`n") + "`r`n")
}

# ==================== 保存识别结果 ====================

function Save-ScheduleArtifacts {
  param($Schedule, [string]$OcrText = '', [string]$FormattedText = '', [string]$IcsWeek1 = '')
  Initialize-AppDirs
  if (-not $FormattedText) { $FormattedText = Format-ScheduleText $Schedule }
  $base = 'schedule-' + (Get-Date).ToString('yyyyMMdd-HHmmss')
  $id = $base
  $n = 2
  while (Test-Path -LiteralPath (Join-Path $script:SchedulesDir ($id + '.json'))) {
    $id = $base + '-' + $n; $n++
  }
  $jsonPath = Join-Path $script:SchedulesDir ($id + '.json')
  $mdPath = Join-Path $script:SchedulesDir ($id + '.md')
  $icsPath = Join-Path $script:SchedulesDir ($id + '.ics')
  $wrapper = [pscustomobject]@{
    schemaVersion = 1
    id = $id
    savedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    ocrText = $OcrText
    schedule = $Schedule
    formattedText = $FormattedText
  }
  Write-JsonFileUtf8 $jsonPath $wrapper 20
  Write-TextFileUtf8 $mdPath (ConvertTo-ScheduleMarkdown $Schedule)
  Write-TextFileUtf8 $icsPath (ConvertTo-ScheduleIcs $Schedule $IcsWeek1)
  return [pscustomobject]@{
    id = $id
    json = $jsonPath
    md = $mdPath
    ics = $icsPath
  }
}

# ==================== 导入任务（按周） ====================

function Import-ScheduleToTasks {
  param($Schedule, [string]$WeekStart = '', [switch]$NoSave)
  if ($null -eq $Schedule) { throw '课表数据为空，无法导入' }
  $courses = @($Schedule.courses)
  $weekMonday = Get-WeekMonday $WeekStart
  $mondayDt = ConvertTo-DateTimeOrNull $weekMonday

  # 计算目标周是学期第几周（用于按周次过滤课程）
  $termStart = ConvertTo-DateStringOrEmpty ([string]$Schedule.termStartDate)
  if (-not $termStart) {
    $cfg = Get-AiConfig
    $termStart = ConvertTo-DateStringOrEmpty ([string]$cfg.schedule.termStartDate)
  }
  $weekNo = 0
  $hasTermStart = $false
  if ($termStart) {
    $termDt = ConvertTo-DateTimeOrNull $termStart
    if ($null -ne $termDt -and $null -ne $mondayDt) {
      $hasTermStart = $true
      $termMonday = Get-MondayOfDate $termDt
      $diffDays = ($mondayDt - $termMonday).Days
      if ($diffDays -ge 0) { $weekNo = [int][Math]::Floor($diffDays / 7) + 1 }
    }
  }

  $tasksPath = Get-DataFile 'tasks.json'
  $data = Read-JsonObject $tasksPath $null
  if ($null -eq $data) { $data = [pscustomobject]@{ schemaVersion = 2; lastUpdated = ''; days = @() } }
  if (-not $data.PSObject.Properties['schemaVersion']) { $data | Add-Member -NotePropertyName schemaVersion -NotePropertyValue 2 -Force }
  if (-not $data.PSObject.Properties['days'] -or $null -eq $data.days) { $data | Add-Member -NotePropertyName days -NotePropertyValue @() -Force }

  $days = New-Object System.Collections.ArrayList
  foreach ($d in @($data.days)) { [void]$days.Add($d) }

  $created = 0; $skippedExisting = 0; $filteredByWeek = 0; $skippedInvalid = 0
  foreach ($c in $courses) {
    $dayNum = [int]$c.dayOfWeek
    if ($dayNum -lt 1 -or $dayNum -gt 7) { $skippedInvalid++; continue }
    # 已设置学期起始日但目标周早于第 1 周：视为不在学期内，跳过全部课程
    if ($hasTermStart -and $weekNo -le 0) { $filteredByWeek++; continue }
    $weeks = @($c.weeks)
    if ($hasTermStart -and $weeks.Count -gt 0 -and ($weeks -notcontains $weekNo)) { $filteredByWeek++; continue }
    $targetDate = $mondayDt.AddDays($dayNum - 1).ToString('yyyy-MM-dd')
    $dayObj = $null
    foreach ($d in $days) { if ([string]$d.date -eq $targetDate) { $dayObj = $d; break } }
    if ($null -eq $dayObj) {
      $dayObj = [pscustomobject]@{ date = $targetDate; tasks = @() }
      [void]$days.Add($dayObj)
    }
    if ($null -eq $dayObj.tasks) { $dayObj | Add-Member -NotePropertyName tasks -NotePropertyValue @() -Force }
    $existing = @($dayObj.tasks)
    $content = [string]$c.name
    if ($c.location) { $content += ' @' + [string]$c.location }
    $startTime = [string]$c.startTime
    $endTime = [string]$c.endTime
    $dup = $false
    foreach ($t in $existing) {
      if ([string]$t.sourceType -eq 'schedule' -and [string]$t.content -eq $content -and [string]$t.start -eq $startTime -and [string]$t.end -eq $endTime) { $dup = $true; break }
    }
    if ($dup) { $skippedExisting++; continue }
    $newTask = [pscustomobject]@{
      content = $content
      start = $startTime
      end = $endTime
      done = $false
      allDay = $false
      importance = '一般'
      c = 0.5
      sourceType = 'schedule'
    }
    $dayObj.tasks = @($existing + $newTask)
    $created++
  }
  $data.days = @($days)
  $data.lastUpdated = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
  if (-not $NoSave) { Write-JsonFileUtf8 $tasksPath $data 12 }
  return [pscustomobject]@{
    created = $created
    skippedExisting = $skippedExisting
    filteredByWeek = $filteredByWeek
    skippedInvalid = $skippedInvalid
    weekStart = $weekMonday
    weekNo = $weekNo
    termStartDate = $termStart
    beforeTerm = ($hasTermStart -and $weekNo -le 0)
  }
}

# ==================== 一键组合 & 连接测试 ====================

function Invoke-ScheduleRecognize {
  param([string]$DataUrl, [switch]$NoSave)
  $res = Invoke-ScheduleVisionParse -DataUrl $DataUrl
  $schedule = $res.schedule
  $formatted = Format-ScheduleText $schedule
  $saved = $null
  if (-not $NoSave) {
    $saved = Save-ScheduleArtifacts -Schedule $schedule -OcrText $res.rawText -FormattedText $formatted
  }
  return [pscustomobject]@{
    text = $res.rawText
    ocrText = $res.ocrText
    usedTextFallback = [bool]$res.usedTextFallback
    schedule = $schedule
    formattedText = $formatted
    saved = $saved
  }
}

# 测试连接用的运行期配置：已保存配置 + 表单传入的临时覆盖（不落盘）
function Get-AiEngineTestConfig([string]$Engine = 'vision', $Overrides = $null) {
  $rt = Get-AiEngineRuntimeConfig 'vision'
  if ($null -eq $Overrides) { return $rt }
  $ov = $null
  foreach ($key in @('vision', 'ocr', 'llm')) {
    $p = $Overrides.PSObject.Properties[$key]
    if ($p -and $p.Value) { $ov = $p.Value; break }
  }
  if ($null -eq $ov) { return $rt }
  $saved = Get-AiConfig
  $savedHasKey = [bool]([string]$saved.vision.apiKey)
  $savedBase = ([string]$rt.baseUrl).Trim()
  foreach ($field in @('baseUrl', 'model', 'apiKeyEnv', 'prompt')) {
    $fp = $ov.PSObject.Properties[$field]
    if ($fp -and $null -ne $fp.Value) {
      $rt.$field = ([string]$fp.Value).Trim()
    }
  }
  $baseChanged = ($rt.baseUrl.Trim() -ne $savedBase)
  # 表单里填写了新的 Key 才覆盖（留空 / 脱敏占位符保持原值）
  $typedKey = $false
  $kp = $ov.PSObject.Properties['apiKey']
  if ($kp -and $null -ne $kp.Value) {
    $raw = ([string]$kp.Value).Trim()
    if ($raw -and $raw -notmatch '[•*]') { $rt.apiKey = $raw; $typedKey = $true }
  }
  # 未手填 Key 时：已保存的 Key 只在接口地址未变时沿用（避免把已保存 Key 发给新地址）；
  # 换了接口地址或配置文件里没有明文 Key，则按 apiKeyEnv 重新解析环境变量
  if (-not $typedKey -and ($baseChanged -or -not $savedHasKey)) {
    $rt.apiKey = ''
    if ($rt.apiKeyEnv) {
      try {
        $ev = [Environment]::GetEnvironmentVariable($rt.apiKeyEnv)
        if ($ev) { $rt.apiKey = [string]$ev }
      } catch { }
    }
  }
  return $rt
}

# 测试单个识别模型：生成带字测试小图，实测视觉 OCR 读取能力（可用表单覆盖值，不落盘）
function Test-AiEngines {
  param([string]$Target = 'all', $Overrides = $null)
  try {
    $rt = Get-AiEngineTestConfig 'vision' $Overrides
    $dataUrl = New-OcrTestImageDataUrl
    if (-not $dataUrl) { throw '当前环境无法生成测试图片' }
    $t0 = Get-Date
    $reply = Invoke-ScheduleOcrDataUrl -DataUrl $dataUrl -RuntimeConfig $rt
    $ms = [int]((Get-Date) - $t0).TotalMilliseconds
    $snippet = ($reply -replace '\s+', ' ').Trim()
    if ($snippet.Length -gt 80) { $snippet = $snippet.Substring(0, 80) + '…' }
    return [pscustomobject]@{ ok = $true; message = ("连接成功（{0} ms，模型 {1}）：{2}" -f $ms, $rt.model, $snippet) }
  } catch {
    return [pscustomobject]@{ ok = $false; message = $_.Exception.Message }
  }
}
