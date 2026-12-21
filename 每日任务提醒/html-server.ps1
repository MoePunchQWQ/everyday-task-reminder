param(
  [int]$Port = 8765,
  [int]$IdleTimeoutSeconds = 90,
  [switch]$Check
)

# 本地 HTTP 服务：为 HTML 版提醒页面提供静态页面与数据读写 API
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Parent = Split-Path -Parent $Root
$TasksFile    = Join-Path $Root 'tasks.json'
$SettingsFile = Join-Path $Root 'settings.json'
$LogFile      = Join-Path $Root 'task-log.json'
$RecurringFile= Join-Path $Root 'recurring.json'
# HTML 页面位于外层目录（压缩包结构）；若同目录存在则优先本地，兼容旧布局
$HtmlFile     = Join-Path $Parent '任务提醒.html'
if (-not (Test-Path $HtmlFile)) { $HtmlFile = Join-Path $Root '任务提醒.html' }
$RecurringLib = Join-Path $Root 'recurring-lib.ps1'
if (Test-Path $RecurringLib) { . $RecurringLib }
$AiLib = Join-Path $Root 'ai-lib.ps1'
if (Test-Path $AiLib) { . $AiLib }
$enc = New-Object System.Text.UTF8Encoding($false)
$bom = New-Object System.Text.UTF8Encoding($true)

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

function Write-Resp($ctx, [int]$code, [string]$body, [string]$ctype = 'application/json; charset=utf-8') {
  $r = $ctx.Response
  $r.StatusCode = $code
  $r.ContentType = $ctype
  $r.Headers.Set('Access-Control-Allow-Origin', '*')
  $r.Headers.Set('Cache-Control', 'no-store')
  $bytes = $enc.GetBytes($body)
  $r.ContentLength64 = $bytes.Length
  $r.OutputStream.Write($bytes, 0, $bytes.Length)
  $r.Close()
}

function Read-JsonFile([string]$path, [string]$fallback) {
  if (Test-Path $path) {
    try {
      $text = [System.IO.File]::ReadAllText($path, $enc)
      if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
      if ([string]::IsNullOrWhiteSpace($text)) { return $fallback }
      return $text
    } catch { return $fallback }
  }
  return $fallback
}

function Write-JsonFile([string]$path, [string]$text) {
  $null = $text | ConvertFrom-Json
  [System.IO.File]::WriteAllText($path, $text, $bom)
}

function Read-Body($req) {
  $sr = New-Object System.IO.StreamReader($req.InputStream, $enc)
  try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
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
    if ($path -eq '/api/ping') {
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/' -or $path -eq '/index.html' -or $path -eq '/reminder.html') {
      $html = if (Test-Path $HtmlFile) { [System.IO.File]::ReadAllText($HtmlFile, $enc) } else { '<h1>页面文件缺失：任务提醒.html</h1>' }
      Write-Resp $ctx 200 $html 'text/html; charset=utf-8'
    }
    elseif ($path -eq '/api/tasks' -and $method -eq 'GET') {
      Write-Resp $ctx 200 (Read-JsonFile $TasksFile '{"schemaVersion":2,"lastUpdated":"","days":[]}')
    }
    elseif ($path -eq '/api/tasks' -and $method -eq 'POST') {
      $body = Read-Body $ctx.Request
      Write-JsonFile $TasksFile $body
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/settings' -and $method -eq 'GET') {
      Write-Resp $ctx 200 (Read-JsonFile $SettingsFile '{"displayMode":"html","busyFactorA":0.2,"colorByImportance":true,"reminderEnabled":true,"alarms":[]}')
    }
    elseif ($path -eq '/api/settings' -and $method -eq 'POST') {
      $body = Read-Body $ctx.Request
      Write-JsonFile $SettingsFile $body
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/log' -and $method -eq 'GET') {
      Write-Resp $ctx 200 (Read-JsonFile $LogFile '{"schemaVersion":1,"entries":[]}')
    }
    elseif ($path -eq '/api/log' -and $method -eq 'POST') {
      $body = Read-Body $ctx.Request
      Write-JsonFile $LogFile $body
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/recurring' -and $method -eq 'GET') {
      Write-Resp $ctx 200 (Read-JsonFile $RecurringFile '{"schemaVersion":1,"weekly":[],"longTerm":[]}')
    }
    elseif ($path -eq '/api/recurring' -and $method -eq 'POST') {
      $body = Read-Body $ctx.Request
      Write-JsonFile $RecurringFile $body
      Write-Resp $ctx 200 '{"ok":true}'
    }
    elseif ($path -eq '/api/recurring/apply' -and $method -eq 'POST') {
      $body = Read-Body $ctx.Request
      $req = $null
      try { $req = $body | ConvertFrom-Json } catch { }
      $dateArg = if ($req -and $req.date) { [string]$req.date } else { (Get-Date).ToString('yyyy-MM-dd') }
      $auto = if ($req -and $req.automatic -ne $null) { [bool]$req.automatic } else { $false }
      $created = if ($auto) { Invoke-WeeklyMaterializeWeek -DateStr $dateArg } else { Invoke-WeeklyMaterialize -DateStr $dateArg -Automatic $false }
      Write-Resp $ctx 200 ('{"ok":true,"created":' + [int]$created + ',"date":"' + $dateArg + '"}')
    }
    elseif ($path -eq '/api/recurring/schedule' -and $method -eq 'POST') {
      $body = Read-Body $ctx.Request
      $req = $null
      try { $req = $body | ConvertFrom-Json } catch { }
      $a = 0.2
      if ($req -and $null -ne $req.a) { $a = [double]$req.a }
      $created = Invoke-LongTermSchedule -A $a
      Write-Resp $ctx 200 ('{"ok":true,"created":' + [int]$created + '}')
    }
    elseif ($path -eq '/api/ai/parse' -and $method -eq 'POST') {
      $body = Read-Body $ctx.Request
      $req = $null
      try { $req = $body | ConvertFrom-Json } catch { }
      $text = if ($req -and $req.text) { [string]$req.text } else { '' }
      $fallback = if ($req -and $req.date) { [string]$req.date } else { (Get-Date).ToString('yyyy-MM-dd') }
      $result = Invoke-AiParseText -Text $text -FallbackDate $fallback
      Write-Resp $ctx 200 ($result | ConvertTo-Json -Compress -Depth 5)
    }
    else { Write-Resp $ctx 404 '{"error":"not found"}' }
  } catch {
    $msg = $_.Exception.Message.Replace('"', "'").Replace("`r", ' ').Replace("`n", ' ')
    try { Write-Resp $ctx 500 ('{"error":"' + $msg + '"}') } catch { }
  }
  $pending = $listener.GetContextAsync()
}
$listener.Stop()
$listener.Close()
