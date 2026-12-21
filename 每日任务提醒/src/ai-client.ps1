# OpenAI 兼容接口客户端（Chat Completions）
# 支持纯文本对话与带 image_url 的视觉/OCR 对话，供课表识别的单一视觉模型复用。
# 约定：baseUrl 可为 https://host/v1 或完整 .../chat/completions；鉴权使用 Authorization: Bearer <key>。

$script:AiTlsInitialized = $false
function Initialize-AiTls {
  if ($script:AiTlsInitialized) { return }
  try {
    # PowerShell 5.1 默认可能未启用 TLS 1.2，统一补上
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
  } catch { }
  $script:AiTlsInitialized = $true
}

function Get-AiChatEndpoint([string]$baseUrl) {
  $u = ([string]$baseUrl).Trim().TrimEnd('/')
  if (-not $u) { return '' }
  if ($u -match '/chat/completions$') { return $u }
  return ($u + '/chat/completions')
}

# 是否为本地接口（localhost / 127.x / ::1 / 0.0.0.0），本地模型服务通常不需要 API Key
function Test-AiLocalBaseUrl([string]$baseUrl) {
  $u = ([string]$baseUrl).Trim()
  if (-not $u) { return $false }
  try {
    $uri = [Uri]$u
    $h = ([string]$uri.Host).Trim('[', ']').ToLowerInvariant()
    if ($h -in @('localhost', '::1', '0.0.0.0')) { return $true }
    if ($h -match '^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$') { return $true }
  } catch { }
  return $false
}

function Get-AiErrorDetail($ErrorRecord) {
  $detail = ''
  try {
    if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) {
      $detail = [string]$ErrorRecord.ErrorDetails.Message
    }
  } catch { }
  if (-not $detail) {
    try {
      $resp = $ErrorRecord.Exception.Response
      if ($resp) {
        $stream = $resp.GetResponseStream()
        if ($stream) {
          $sr = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
          try { $detail = $sr.ReadToEnd() } finally { $sr.Dispose() }
        }
      }
    } catch { }
  }
  $status = ''
  try {
    if ($ErrorRecord.Exception.Response -and $ErrorRecord.Exception.Response.StatusCode) {
      $status = [string]([int]$ErrorRecord.Exception.Response.StatusCode)
    }
  } catch { }
  if ($detail) {
    # 优先提取常见错误结构里的 message 字段，便于界面展示
    try {
      $parsed = $detail | ConvertFrom-Json
      $msg = $null
      if ($parsed.error -and $parsed.error.message) { $msg = [string]$parsed.error.message }
      elseif ($parsed.message) { $msg = [string]$parsed.message }
      elseif ($parsed.error_description) { $msg = [string]$parsed.error_description }
      if ($msg) { $detail = $msg }
    } catch { }
  }
  if (-not $detail) { $detail = [string]$ErrorRecord.Exception.Message }
  $detail = ($detail -replace '\s+', ' ').Trim()
  if ($detail.Length -gt 400) { $detail = $detail.Substring(0, 400) + '…' }
  if ($status) { return "HTTP $status：$detail" }
  return $detail
}

function ConvertTo-AiMessageText($content) {
  if ($null -eq $content) { return '' }
  if ($content -is [string]) { return $content }
  if ($content -is [System.Collections.IEnumerable] -and -not ($content -is [System.Collections.IDictionary])) {
    $parts = @()
    foreach ($p in @($content)) {
      if ($null -eq $p) { continue }
      if ($p -is [string]) { $parts += $p; continue }
      $t = $null
      if ($p.PSObject.Properties['text']) { $t = $p.text }
      elseif ($p.PSObject.Properties['content']) { $t = $p.content }
      if ($null -ne $t) { $parts += [string]$t }
    }
    return ($parts -join "`n")
  }
  return [string]$content
}

# 发送 JSON POST 并按 UTF-8 读取原始响应文本。
# 不用 Invoke-RestMethod：PowerShell 5.1 在响应头缺少 charset 时会按 ISO-8859-1 解码，中文会变成乱码。
# 非 2xx 时抛出 WebException，由调用方通过 Get-AiErrorDetail 提取错误信息。
function Invoke-AiPostJsonRaw {
  param(
    [Parameter(Mandatory = $true)][string]$Endpoint,
    [hashtable]$Headers = @{},
    [Parameter(Mandatory = $true)][byte[]]$Body,
    [int]$TimeoutSeconds = 120
  )
  $req = [System.Net.HttpWebRequest]::Create($Endpoint)
  $req.Method = 'POST'
  $req.ContentType = 'application/json; charset=utf-8'
  $req.Accept = 'application/json'
  $req.Timeout = [Math]::Max(5, $TimeoutSeconds) * 1000
  $req.ReadWriteTimeout = [Math]::Max(5, $TimeoutSeconds) * 1000
  $req.UserAgent = 'DailyTaskReminder/1.0'
  foreach ($k in $Headers.Keys) { $req.Headers.Add([string]$k, [string]$Headers[$k]) }
  $req.ContentLength = $Body.Length
  $rs = $req.GetRequestStream()
  try { $rs.Write($Body, 0, $Body.Length) } finally { $rs.Close() }
  $resp = $req.GetResponse()
  try {
    $stream = $resp.GetResponseStream()
    $ms = New-Object System.IO.MemoryStream
    try { $stream.CopyTo($ms) } finally { $stream.Dispose() }
    return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
  } finally {
    $resp.Close()
  }
}

# 调用 Chat Completions 并返回助手文本。失败时抛出带中文说明的异常。
function Invoke-AiChatCompletion {
  param(
    [Parameter(Mandatory = $true)]$Config,
    [Parameter(Mandatory = $true)]$Messages,
    [string]$EngineName = 'AI 模型',
    [double]$Temperature = 0.1,
    [int]$TimeoutSeconds = 120,
    [int]$MaxTokens = 0,
    [switch]$JsonMode
  )
  Initialize-AiTls
  $baseUrl = ([string]$Config.baseUrl).Trim()
  $model   = ([string]$Config.model).Trim()
  $apiKey  = [string]$Config.apiKey
  if (-not $baseUrl) { throw "$EngineName 未配置接口地址（baseUrl）" }
  if ($baseUrl -notmatch '^https?://') { throw "$EngineName 接口地址需以 http:// 或 https:// 开头：$baseUrl" }
  if (-not $model) { throw "$EngineName 未配置模型名称（model）" }
  $isLocal = Test-AiLocalBaseUrl $baseUrl
  if (-not $apiKey -and -not $isLocal) {
    $envHint = if ($Config.apiKeyEnv) { "，或设置环境变量 $($Config.apiKeyEnv)" } else { '' }
    throw "$EngineName 的 API Key 未配置：请在「AI 识别 → 识别引擎配置」中填写$envHint"
  }
  if ($TimeoutSeconds -le 0) { $TimeoutSeconds = 120 }
  $endpoint = Get-AiChatEndpoint $baseUrl

  $useJson = [bool]$JsonMode
  for ($attempt = 0; $attempt -lt 2; $attempt++) {
    $payload = [ordered]@{
      model       = $model
      messages    = $Messages
      temperature = $Temperature
      stream      = $false
    }
    if ($MaxTokens -gt 0) { $payload.max_tokens = $MaxTokens }
    if ($useJson) { $payload.response_format = [ordered]@{ type = 'json_object' } }
    try {
      $json = ConvertTo-Json -InputObject $payload -Depth 20 -Compress
      $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
      $headers = @{}
      if ($apiKey) { $headers.Authorization = ('Bearer ' + $apiKey) }
      $resp = Invoke-AiPostJsonRaw -Endpoint $endpoint -Headers $headers -Body $bytes -TimeoutSeconds $TimeoutSeconds
    } catch {
      $detail = Get-AiErrorDetail $_
      # 个别兼容接口不支持 response_format，去掉后重试一次
      if ($useJson -and ($detail -match 'response_format|json_object|json mode|unsupported')) {
        $useJson = $false
        continue
      }
      if ($detail -match '无法连接|未能连接|Unable to connect|actively refused|Connection refused|No connection could be made') {
        throw "$EngineName 接口无法连接：$endpoint（$detail，请检查接口地址以及本地服务是否已启动）"
      }
      throw "$EngineName 接口调用失败：$detail"
    }
    if ($null -eq $resp) { throw "$EngineName 返回为空" }
    if ($resp -is [string]) {
      try { $resp = $resp | ConvertFrom-Json } catch { throw "$EngineName 返回内容不是有效 JSON：$($resp.Substring(0, [Math]::Min(120, $resp.Length)))" }
    }
    if ($resp.PSObject.Properties['error'] -and $resp.error) {
      $em = if ($resp.error.message) { [string]$resp.error.message } else { [string]$resp.error }
      throw "$EngineName 返回错误：$em"
    }
    $choices = @($resp.choices)
    if ($choices.Count -eq 0 -or $null -eq $choices[0]) { throw "$EngineName 返回缺少 choices 字段" }
    $msg = $choices[0].message
    if ($null -eq $msg) {
      if ($choices[0].text) { return ([string]$choices[0].text).Trim() }
      throw "$EngineName 返回缺少 message 字段"
    }
    $text = ConvertTo-AiMessageText $msg.content
    if ([string]::IsNullOrWhiteSpace($text)) {
      # 推理模型（如 deepseek-reasoner / deepseek-flash）可能只输出了思考过程
      $rc = $null
      if ($msg.PSObject.Properties['reasoning_content']) { $rc = $msg.reasoning_content }
      elseif ($msg.PSObject.Properties['reasoning']) { $rc = $msg.reasoning }
      if ($null -ne $rc) { $text = ConvertTo-AiMessageText $rc }
    }
    if ([string]::IsNullOrWhiteSpace($text)) {
      $finish = [string]$choices[0].finish_reason
      $hint = if ($finish -eq 'length') { '模型把 token 用在了思考过程或输出被截断，可换用非推理模型或调大 max_tokens' } else { '请检查模型名称是否可用' }
      throw "$EngineName 返回了空内容$(if ($finish) { "（finish_reason=$finish）" })：$hint"
    }
    return $text.Trim()
  }
  throw "$EngineName 接口调用失败：未知错误"
}
