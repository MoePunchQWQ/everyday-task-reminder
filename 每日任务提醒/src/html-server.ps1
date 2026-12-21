param(
  [int]$Port = 8765,
  [int]$IdleTimeoutSeconds = 90,
  [switch]$Check
)

# 本地 HTTP 服务：为 static/ 前端页面提供静态资源与数据读写 API（含 AI 课表识别接口）。
# 数据统一位于用户数据目录 %USERPROFILE%\taskreminder\（common.ps1 统一管理），前端资源位于 static/；仅监听 127.0.0.1。
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
$TasksFile     = Get-DataFile 'tasks.json'
$SettingsFile  = Get-DataFile 'settings.json'
$LogFile       = Get-DataFile 'task-log.json'
$RecurringFile = Get-DataFile 'recurring.json'
$StaticRoot    = [System.IO.Path]::GetFullPath($script:StaticDir)

$RecurringLib = Join-Path $PSScriptRoot 'recurring-lib.ps1'
if (Test-Path $RecurringLib) { . $RecurringLib }
$AiLib = Join-Path $PSScriptRoot 'ai-lib.ps1'
if (Test-Path $AiLib) { . $AiLib }
$ScheduleLib = Join-Path $PSScriptRoot 'schedule-lib.ps1'
if (Test-Path $ScheduleLib) { . $ScheduleLib }

$enc = New-Object System.Text.UTF8Encoding($false)
$script:MaxBodyBytes = 16MB

function Test-HtmlServer([int]$p) {
  $c = New-Object System.Net.Sockets.TcpClient
  try { $c.Connect('127.0.0.1', $p); return $true } catch { return $false } finally { $c.Dispose() }
}

if ($Check) { "running=$(Test-HtmlServer $Port)"; exit }
if (Test-HtmlServer $Port) { "already_running=True"; exit }

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
$listener.Start()

# 空闲自动退出：任何请求刷新该时间戳；页面关闭后心跳停止，超时即退出进程。
$script:LastActivity = Get-Date

function Write-RespBytes($ctx, [int]$code, [byte[]]$bytes, [string]$ctype = 'application/json; charset=utf-8') {
  $r = $ctx.Response
  $r.StatusCode = $code
  $r.ContentType = $ctype
  try { $r.Headers.Set('Access-Control-Allow-Origin', '*') } catch { }
  try { $r.Headers.Set('Cache-Control', 'no-store') } catch { }
  $r.ContentLength64 = $bytes.Length
  try { $r.OutputStream.Write($bytes, 0, $bytes.Length) } finally { $r.Close() }
}

function Write-Resp($ctx, [int]$code, [string]$body, [string]$ctype = 'application/json; charset=utf-8') {
  Write-RespBytes $ctx $code ($enc.GetBytes($body)) $ctype
}

function Write-JsonResp($ctx, [int]$code, $obj, [int]$Depth = 12) {
  Write-Resp $ctx $code (ConvertTo-Json -InputObject $obj -Depth $Depth -Compress)
}

function Read-Body($req, [long]$MaxBytes = $script:MaxBodyBytes) {
  $len = $req.ContentLength64
  if ($len -gt $MaxBytes) { throw (New-Object System.IO.InvalidDataException("请求体过大（上限 $([int]($MaxBytes / 1MB)) MB），请压缩图片后重试")) }
  $sr = New-Object System.IO.StreamReader($req.InputStream, $enc)
  try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
}

function Read-JsonBody($req) {
  $body = Read-Body $req
  if ([string]::IsNullOrWhiteSpace($body)) { throw '请求体为空' }
  try { return ($body | ConvertFrom-Json) } catch { throw '请求体不是合法 JSON' }
}

function Write-ValidatedJsonFile([string]$path, [string]$text) {
  if ([string]::IsNullOrWhiteSpace($text)) { throw '写入内容为空' }
  try { $null = $text | ConvertFrom-Json } catch { throw '提交的数据不是合法 JSON' }
  Write-TextFileUtf8 $path $text.Trim()
}

function Resolve-StaticFile([string]$urlPath) {
  $rel = ''
  if ($urlPath -eq '/' -or $urlPath -eq '/index.html' -or $urlPath -eq '/reminder.html') { $rel = 'index.html' }
  elseif ($urlPath.StartsWith('/static/')) { $rel = $urlPath.Substring('/static/'.Length) }
  else { return $null }
  try { $rel = [Uri]::UnescapeDataString($rel) } catch { return $null }
  if (-not $rel -or $rel.Contains('..')) { return $null }
  $full = ''
  try { $full = [System.IO.Path]::GetFullPath((Join-Path $StaticRoot ($rel -replace '/', '\'))) } catch { return $null }
  $prefix = $StaticRoot.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
  if (-not $full.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
  if (Test-Path -LiteralPath $full -PathType Leaf) { return $full }
  return $null
}

function Get-ContentType([string]$file) {
  switch ([System.IO.Path]::GetExtension($file).ToLower()) {
    '.html' { return 'text/html; charset=utf-8' }
    '.htm'  { return 'text/html; charset=utf-8' }
    '.css'  { return 'text/css; charset=utf-8' }
    '.js'   { return 'application/javascript; charset=utf-8' }
    '.json' { return 'application/json; charset=utf-8' }
    '.svg'  { return 'image/svg+xml' }
    '.png'  { return 'image/png' }
    '.jpg'  { return 'image/jpeg' }
    '.jpeg' { return 'image/jpeg' }
    '.ico'  { return 'image/x-icon' }
    '.woff2'{ return 'font/woff2' }
    default { return 'application/octet-stream' }
  }
}

$pending = $listener.GetContextAsync()
while ($true) {
  $ctx = $null
  try {
    if (-not $pending.Wait(1000)) {
      if (((Get-Date) - $script:LastActivity).TotalSeconds -ge $IdleTimeoutSeconds) { break }
      continue
    }
    $ctx = $pending.Result
  } catch { break }
  $script:LastActivity = Get-Date
  try {
    $path   = $ctx.Request.Url.AbsolutePath
    $method = $ctx.Request.HttpMethod.ToUpper()

    # ---------- 静态资源：/、/index.html、/reminder.html、/static/* ----------
    $staticFile = Resolve-StaticFile $path
    if ($staticFile) {
      $bytes = [System.IO.File]::ReadAllBytes($staticFile)
      Write-RespBytes $ctx 200 $bytes (Get-ContentType $staticFile)
    }
    elseif ($path -eq '/favicon.ico') {
      Write-RespBytes $ctx 204 ([byte[]]@()) 'image/x-icon'
    }
    elseif ($path -eq '/api/ping') {
      Write-Resp $ctx 200 '{"ok":true}'
    }
    # ---------- 任务 / 设置 / 日志 / 循环规则 ----------
    elseif ($path -eq '/api/tasks' -and $method -eq 'GET') {
      Write-Resp $ctx 200 (Read-TextFileSafe $TasksFile '{"schemaVersion":2,"lastUpdated":"","days":[]}')
    }
    elseif ($path -eq '/api/tasks' -and $method -eq 'POST') {
      Write-ValidatedJsonFile $TasksFile (Read-Body $ctx.Request)
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/settings' -and $method -eq 'GET') {
      Write-Resp $ctx 200 (Read-TextFileSafe $SettingsFile '{"displayMode":"html","busyFactorA":0.2,"colorByImportance":true,"reminderEnabled":true,"alarms":[]}')
    }
    elseif ($path -eq '/api/settings' -and $method -eq 'POST') {
      Write-ValidatedJsonFile $SettingsFile (Read-Body $ctx.Request)
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/log' -and $method -eq 'GET') {
      Write-Resp $ctx 200 (Read-TextFileSafe $LogFile '{"schemaVersion":1,"entries":[]}')
    }
    elseif ($path -eq '/api/log' -and $method -eq 'POST') {
      Write-ValidatedJsonFile $LogFile (Read-Body $ctx.Request)
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/recurring' -and $method -eq 'GET') {
      Write-Resp $ctx 200 (Read-TextFileSafe $RecurringFile '{"schemaVersion":2,"weekly":[],"longTerm":[],"aiKeywords":[]}')
    }
    elseif ($path -eq '/api/recurring' -and $method -eq 'POST') {
      Write-ValidatedJsonFile $RecurringFile (Read-Body $ctx.Request)
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/recurring/apply' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      $dateArg = if ($req -and $req.date) { [string]$req.date } else { (Get-Date).ToString('yyyy-MM-dd') }
      $auto = if ($req -and $null -ne $req.automatic) { [bool]$req.automatic } else { $false }
      $created = if ($auto) { Invoke-WeeklyMaterializeWeek -DateStr $dateArg } else { Invoke-WeeklyMaterialize -DateStr $dateArg -Automatic $false }
      Write-JsonResp $ctx 200 ([pscustomobject]@{ ok = $true; created = [int]$created; date = $dateArg })
    }
    elseif ($path -eq '/api/recurring/schedule' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      $a = 0.2
      if ($req -and $null -ne $req.a) { $a = [double]$req.a }
      $created = Invoke-LongTermSchedule -A $a
      Write-JsonResp $ctx 200 ([pscustomobject]@{ ok = $true; created = [int]$created })
    }
    # ---------- AI：文段解析（本地规则） ----------
    elseif ($path -eq '/api/ai/parse' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      $text = if ($req -and $req.text) { [string]$req.text } else { '' }
      $fallback = if ($req -and $req.date) { [string]$req.date } else { (Get-Date).ToString('yyyy-MM-dd') }
      $result = Invoke-AiParseText -Text $text -FallbackDate $fallback
      Write-JsonResp $ctx 200 $result 6
    }
    # ---------- AI：课表识别引擎配置 ----------
    elseif ($path -eq '/api/ai/config' -and $method -eq 'GET') {
      Write-JsonResp $ctx 200 (Get-AiConfigPublic) 10
    }
    elseif ($path -eq '/api/ai/config' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      $pub = Save-AiConfigFromPayload $req
      Write-JsonResp $ctx 200 ([pscustomobject]@{ ok = $true; config = $pub }) 10
    }
    elseif ($path -eq '/api/ai/test' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      # 请求体可携带当前表单的 vision 字段作为临时覆盖，用于未保存时直接测试
      $res = Test-AiEngines -Overrides $req
      Write-JsonResp $ctx 200 $res 8
    }
    # ---------- AI：课表截图识别流水线 ----------
    elseif ($path -eq '/api/ai/schedule/ocr' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      $dataUrl = if ($req -and $req.imageDataUrl) { [string]$req.imageDataUrl } else { '' }
      $text = Invoke-ScheduleOcrDataUrl -DataUrl $dataUrl
      Write-JsonResp $ctx 200 ([pscustomobject]@{ ok = $true; text = $text }) 6
    }
    elseif ($path -eq '/api/ai/schedule/parse' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      $text = if ($req -and $req.text) { [string]$req.text } else { '' }
      $schedule = Invoke-ScheduleParse -Text $text
      $formatted = Format-ScheduleText $schedule
      $saved = $null
      $wantSave = ($req -and $null -ne $req.save -and [bool]$req.save)
      if ($wantSave) {
        $week1 = if ($req -and $req.week1Monday) { [string]$req.week1Monday } else { '' }
        $saved = Save-ScheduleArtifacts -Schedule $schedule -OcrText $text -FormattedText $formatted -IcsWeek1 $week1
      }
      $payload = [pscustomobject]@{ ok = $true; schedule = $schedule; formattedText = $formatted; saved = $saved }
      Write-JsonResp $ctx 200 $payload 20
    }
    elseif ($path -eq '/api/ai/schedule/recognize' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      $dataUrl = if ($req -and $req.imageDataUrl) { [string]$req.imageDataUrl } else { '' }
      $res = Invoke-ScheduleRecognize -DataUrl $dataUrl
      Write-JsonResp $ctx 200 ([pscustomobject]@{
        ok = $true; text = $res.text; ocrText = $res.ocrText; usedTextFallback = $res.usedTextFallback
        schedule = $res.schedule; formattedText = $res.formattedText; saved = $res.saved
      }) 20
    }
    elseif ($path -eq '/api/ai/schedule/import' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      if (-not $req -or -not $req.schedule) { throw '缺少课表数据（schedule）' }
      $weekStart = if ($req.weekStart) { [string]$req.weekStart } else { '' }
      $res = Import-ScheduleToTasks -Schedule $req.schedule -WeekStart $weekStart
      Write-JsonResp $ctx 200 ([pscustomobject]@{
        ok = $true; created = $res.created; skippedExisting = $res.skippedExisting; filteredByWeek = $res.filteredByWeek
        skippedInvalid = $res.skippedInvalid; weekStart = $res.weekStart; weekNo = $res.weekNo; termStartDate = $res.termStartDate
      }) 6
    }
    else {
      Write-JsonResp $ctx 404 ([pscustomobject]@{ ok = $false; error = 'not found' }) 4
    }
  } catch {
    $status = 500
    try { if ($_.Exception -is [System.IO.InvalidDataException]) { $status = 413 } } catch { }
    $msg = $_.Exception.Message
    try { Write-Resp $ctx $status (ConvertTo-JsonError $msg) } catch { }
  }
  $script:LastActivity = Get-Date
  $pending = $listener.GetContextAsync()
}
$listener.Stop()
$listener.Close()
