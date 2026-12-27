param(
  [string]$Image,
  [string]$Text,
  [string]$TextFile,
  [string]$ImportWeek,
  [switch]$OcrOnly,
  [switch]$NoSave,
  [switch]$Json,
  [switch]$CheckConfig
)

# 课表截图 AI 识别命令行（默认 DeepSeek API + DeepSeek V4.1 Flash，截图直接解析为结构化课表）：
#   识别截图：powershell -File src\ai-schedule.ps1 -Image 课表.png
#   解析文字：powershell -File src\ai-schedule.ps1 -TextFile ocr.txt
#   只识别文字：powershell -File src\ai-schedule.ps1 -Image 课表.png -OcrOnly
#   导入任务：powershell -File src\ai-schedule.ps1 -Image 课表.png -ImportWeek 2026-12-21
#   查看配置：powershell -File src\ai-schedule.ps1 -CheckConfig
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

. (Join-Path $PSScriptRoot 'common.ps1')
. (Join-Path $PSScriptRoot 'schedule-lib.ps1')

function Write-Err([string]$msg) {
  try { [Console]::Error.WriteLine("[错误] $msg") } catch { Write-Host "[错误] $msg" }
}

try {
  if ($CheckConfig) {
    $pub = Get-AiConfigPublic
    $sec = $pub.vision
    Write-Output ('AI 课表识别配置：' + (Get-DataFile 'ai-config.json'))
    $keyState = if ($sec.hasKey) { "已配置（来源：$($sec.keySource)，$($sec.apiKeyMasked)）" } elseif ($sec.isLocal) { '本地接口，无需 Key' } else { "未配置（可填写 apiKey 或设置环境变量 $($sec.apiKeyEnv)）" }
    Write-Output '识别模型（默认 DeepSeek API + DeepSeek V4.1 Flash / deepseek-flash，需具备 OCR/视觉能力，截图直接解析为课表 JSON）：'
    Write-Output "  baseUrl : $($sec.baseUrl)"
    Write-Output "  model   : $($sec.model)"
    Write-Output "  apiKey  : $keyState"
    Write-Output '课表设置：'
    Write-Output "  学期第1周周一：$(if ($pub.schedule.termStartDate) { $pub.schedule.termStartDate } else { '（未设置）' })"
    Write-Output "  节次时间表  ：$($pub.schedule.periodTimes.Count) 节"
    exit 0
  }

  if (-not $Image -and -not $Text -and -not $TextFile) {
    Write-Output '用法：'
    Write-Output '  powershell -File src\ai-schedule.ps1 -Image <课表截图路径> [-ImportWeek yyyy-MM-dd] [-OcrOnly] [-NoSave] [-Json]'
    Write-Output '  powershell -File src\ai-schedule.ps1 -TextFile <课表文字文件> | -Text <文字>'
    Write-Output '  powershell -File src\ai-schedule.ps1 -CheckConfig'
    exit 1
  }

  $rawText = ''
  $ocrText = ''
  $schedule = $null
  $formatted = ''
  $usedFallback = $false

  if ($Text -or $TextFile) {
    if ($Text) { $ocrText = [string]$Text }
    else {
      if (-not (Test-Path -LiteralPath $TextFile -PathType Leaf)) { throw "找不到文字文件：$TextFile" }
      $ocrText = Read-TextFileSafe $TextFile ''
      if (-not $ocrText.Trim()) { throw "文字文件为空：$TextFile" }
    }
    $rawText = $ocrText
    if (-not $Json) { Write-Host '正在调用识别模型解析课表结构…' }
    $schedule = Invoke-ScheduleParse -Text $ocrText
    $formatted = Format-ScheduleText $schedule
  }
  elseif ($Image) {
    if ($OcrOnly) {
      if (-not $Json) { Write-Host '正在调用识别模型识别截图文字…' }
      $ocrText = Invoke-ScheduleOcrFile -Path $Image
      if ($Json) { Write-Output (ConvertTo-Json -InputObject ([pscustomobject]@{ ok = $true; text = $ocrText }) -Depth 5) }
      else { Write-Output $ocrText }
      exit 0
    }
    if (-not $Json) { Write-Host '正在调用识别模型（OCR + 结构化解析）…' }
    $dataUrl = ConvertTo-ImageDataUrl $Image
    $res = Invoke-ScheduleRecognize -DataUrl $dataUrl -NoSave
    $schedule = $res.schedule
    $formatted = $res.formattedText
    $rawText = $res.text
    $ocrText = $res.ocrText
    $usedFallback = [bool]$res.usedTextFallback
    if ($usedFallback -and -not $Json) { Write-Host '（模型先输出文字，已由同一模型二次解析为课表结构）' }
  }

  if ($Json) {
    $out = [pscustomobject]@{
      ok = $true; text = $rawText; ocrText = $ocrText; usedTextFallback = $usedFallback
      schedule = $schedule; formattedText = $formatted
    }
    Write-Output (ConvertTo-Json -InputObject $out -Depth 20)
  } else {
    Write-Host ''
    Write-Output $formatted
  }

  if (-not $NoSave) {
    $saved = Save-ScheduleArtifacts -Schedule $schedule -OcrText $rawText -FormattedText $formatted
    if (-not $Json) {
      Write-Host ''
      Write-Output "已保存：$($saved.json)"
      Write-Output "        $($saved.md)"
      Write-Output "        $($saved.ics)"
    }
  }

  if ($ImportWeek) {
    $res = Import-ScheduleToTasks -Schedule $schedule -WeekStart $ImportWeek
    if (-not $Json) {
      Write-Host ''
      $weekInfo = if ($res.weekNo -gt 0) { "（学期第 $($res.weekNo) 周）" } elseif ($res.termStartDate) { '（目标周早于学期起始周，已跳过）' } else { '（未设置学期起始日期，按全部周次导入）' }
      Write-Output "已导入任务：新增 $($res.created) 条，已存在跳过 $($res.skippedExisting) 条，周次不符过滤 $($res.filteredByWeek) 条；目标周：$($res.weekStart) $weekInfo"
    }
  }
  exit 0
} catch {
  Write-Err $_.Exception.Message
  exit 1
}
