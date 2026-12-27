param(
  [int]$Port = 8765,
  [int]$IdleTimeoutSeconds = 90,
  [switch]$Check,
  [switch]$NoAutoDaemon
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
  # 用带短超时的异步连接探测端口：对未监听端口立即返回，避免阻塞式 Connect 在 Windows 上等待 1-2 秒拖慢启动
  return (Test-LocalPort $p 150)
}

if ($Check) { "running=$(Test-HtmlServer $Port)"; exit }
if (Test-HtmlServer $Port) { "already_running=True"; exit }

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
$listener.Start()

# 网页版被唤醒时同步拉起后台提醒常驻进程（闹钟与早/晚提醒依赖它轮询；单实例互斥不会重复启动）
if (-not $NoAutoDaemon) { try { [void](Start-ReminderDaemonIfNeeded) } catch { } }

# 安全基线：仅同源访问 + 每次启动随机生成的会话令牌（经首页 <meta name="app-token"> 下发给页面脚本）。
# 说明：不向任何响应写 Access-Control-Allow-Origin，跨站页面既无法读取响应，也无法携带令牌调用接口。
$script:SessionToken = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N'))
$script:AllowedHosts = @("127.0.0.1:$Port", "localhost:$Port")
$script:AllowedOrigins = @("http://127.0.0.1:$Port", "http://localhost:$Port")
if ($Port -eq 80) {
  $script:AllowedHosts += @('127.0.0.1', 'localhost')
  $script:AllowedOrigins += @('http://127.0.0.1', 'http://localhost')
}

# 空闲自动退出：任何请求刷新该时间戳；页面关闭后心跳停止，超时即退出进程。
$script:LastActivity = Get-Date

function Write-RespBytes($ctx, [int]$code, [byte[]]$bytes, [string]$ctype = 'application/json; charset=utf-8', [string]$cacheControl = 'no-store', [string]$etag = '') {
  $r = $ctx.Response
  $r.StatusCode = $code
  $r.ContentType = $ctype
  # 不设置 Access-Control-Allow-Origin：默认即为同源策略，禁止跨站读取响应
  try { $r.Headers.Set('Cache-Control', $cacheControl) } catch { }
  if ($etag) { try { $r.Headers.Set('ETag', $etag) } catch { } }
  try { $r.Headers.Set('X-Content-Type-Options', 'nosniff') } catch { }
  try { $r.Headers.Set('X-Frame-Options', 'DENY') } catch { }
  try { $r.Headers.Set('Referrer-Policy', 'no-referrer') } catch { }
  if ($code -eq 304) { try { $r.Close() } catch { }; return }
  $r.ContentLength64 = $bytes.Length
  try { $r.OutputStream.Write($bytes, 0, $bytes.Length) } finally { $r.Close() }
}

function New-HttpException([int]$Status, [string]$Message) {
  $ex = New-Object System.Exception($Message)
  $ex.Data['HttpStatus'] = $Status
  return $ex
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
    $req    = $ctx.Request
    $path   = $req.Url.AbsolutePath
    $method = $req.HttpMethod.ToUpper()

    # ---------- 安全校验（先于任何业务处理） ----------
    # 1) Host 只允许 127.0.0.1 / localhost：阻止 DNS rebinding 把恶意域名解析到本机
    $hostHeader = ([string]$req.Headers['Host']).Trim()
    if ($script:AllowedHosts -notcontains $hostHeader) {
      throw (New-HttpException 403 '非法的 Host 请求头')
    }
    if ($path.StartsWith('/api/')) {
      # 2) Origin：浏览器跨站请求一定带 Origin（或为空/为 null），只接受本服务同源来源
      $origin = ([string]$req.Headers['Origin']).Trim()
      if ($origin -and ($script:AllowedOrigins -notcontains $origin)) {
        throw (New-HttpException 403 '跨站请求已被拒绝')
      }
      # 3) 仅允许 GET/POST；跨站预检 OPTIONS 直接拒绝（响应也不含 CORS 头）
      if ($method -ne 'GET' -and $method -ne 'POST') {
        throw (New-HttpException 403 '不支持的请求方法')
      }
      # 4) 写请求强制 application/json，杜绝 text/plain 等“简单请求”绕过预检
      if ($method -eq 'POST') {
        $ctype = ([string]$req.Headers['Content-Type']).Trim()
        if ($ctype -notmatch '^application/json(?:\s*;|$)') {
          throw (New-HttpException 415 'Content-Type 必须为 application/json')
        }
      }
      # 5) 会话令牌：每次启动随机生成，仅同源首页可读取；无令牌或令牌不匹配一律拒绝
      $token = [string]$req.Headers['X-App-Token']
      if (-not $token -or $token -cne $script:SessionToken) {
        throw (New-HttpException 403 '访问令牌无效或缺失（本地服务可能已重启），请刷新页面后重试')
      }
    }

    # ---------- 静态资源：/、/index.html、/reminder.html、/static/* ----------
    $staticFile = Resolve-StaticFile $path
    if ($staticFile) {
      $ctype = Get-ContentType $staticFile
      if ([System.IO.Path]::GetFileName($staticFile) -eq 'index.html') {
        # 首页注入本次启动的会话令牌（同源页面脚本读取，跨站无法读取）；不缓存以保证令牌最新
        $html = [System.IO.File]::ReadAllText($staticFile, $enc)
        if ($html.IndexOf('name="app-token"', [System.StringComparison]::Ordinal) -lt 0) {
          $metaTag = '<meta name="app-token" content="' + $script:SessionToken + '">'
          if ($html -match '<head[^>]*>') {
            $html = ([regex]'<head[^>]*>').Replace($html, ('$&' + "`r`n" + $metaTag), 1)
          } else {
            $html = $metaTag + "`r`n" + $html
          }
        }
        $bytes = $enc.GetBytes($html)
        Write-RespBytes $ctx 200 $bytes $ctype 'no-store'
      } else {
        # 静态资源使用 ETag 协商缓存：避免每次打开页面都重新下载脚本/样式/背景图
        $fi = [System.IO.FileInfo]::new($staticFile)
        $etag = '"' + $fi.Length.ToString('x') + '-' + $fi.LastWriteTimeUtc.Ticks.ToString('x') + '"'
        $inm = [string]$ctx.Request.Headers['If-None-Match']
        if ($inm -and $inm.Trim() -eq $etag) {
          Write-RespBytes $ctx 304 ([byte[]]@()) $ctype 'public, max-age=0, must-revalidate' $etag
        } else {
          $bytes = [System.IO.File]::ReadAllBytes($staticFile)
          Write-RespBytes $ctx 200 $bytes $ctype 'public, max-age=0, must-revalidate' $etag
        }
      }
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
      # 统一返回补全默认字段后的设置（theme / paperTexture / importancePalette / navItems 等），避免旧 settings.json 缺字段
      Write-JsonResp $ctx 200 (Get-Settings) 12
    }
    elseif ($path -eq '/api/settings' -and $method -eq 'POST') {
      $text = Read-Body $ctx.Request
      try { $null = $text | ConvertFrom-Json } catch { throw '提交的数据不是合法 JSON' }
      # 设置页不编辑闹钟：写回整份 settings 时始终保留服务端当前 alarms，避免常驻进程/闹钟页的触发状态被旧快照回滚
      [void](Invoke-SettingsLocked {
        $incoming = $text | ConvertFrom-Json
        $cur = Get-Settings
        if ($incoming.PSObject.Properties['alarms']) { $incoming.alarms = @($cur.alarms) }
        else { $incoming | Add-Member -NotePropertyName alarms -NotePropertyValue @($cur.alarms) -Force }
        Save-Settings $incoming
        return $true
      })
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/alarms' -and $method -eq 'GET') {
      $payload = Get-AlarmsFromSettings
      $payload | Add-Member -NotePropertyName daemonRunning -NotePropertyValue (Test-TaskReminderProcess 'desktop-reminder\.ps1') -Force
      Write-JsonResp $ctx 200 $payload 12
    }
    elseif ($path -eq '/api/alarms' -and $method -eq 'POST') {
      $req = Read-JsonBody $ctx.Request
      $list = if ($req -and $null -ne $req.alarms) { $req.alarms } elseif ($req -is [array]) { $req } else { throw '缺少 alarms 数据' }
      $status = 200
      try { $res = Set-AlarmsInSettings $list -PreserveFiredRuntime }
      catch { $status = 400; $res = [pscustomobject]@{ ok = $false; error = $_.Exception.Message } }
      if ($res.ok -and -not $NoAutoDaemon) {
        # 保存后立即确认常驻进程在运行，避免闹钟写进去却没人触发
        try { [void](Start-ReminderDaemonIfNeeded) } catch { }
      }
      Write-JsonResp $ctx $status $res 12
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
    try {
      if ($_.Exception.Data -and $_.Exception.Data.Contains('HttpStatus')) { $status = [int]$_.Exception.Data['HttpStatus'] }
      elseif ($_.Exception -is [System.IO.InvalidDataException]) { $status = 413 }
    } catch { }
    $msg = $_.Exception.Message
    try { Write-Resp $ctx $status (ConvertTo-JsonError $msg) } catch { }
  }
  $script:LastActivity = Get-Date
  $pending = $listener.GetContextAsync()
}
$listener.Stop()
$listener.Close()
