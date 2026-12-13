# 对已启动的 llama-server 做兼容性自查（不负责启动/停止）
#
# 用法： powershell -File tools/ai_eval/check_compat.ps1 -Port 8899 -Label "Qwen3.5-2B"
#
# 「换一个 -m 路径」不等于适配。每次换模型都必须重跑本脚本，四件事都要有实测结果：
#   1. 服务是否就绪、n_ctx、聊天模板是否含 thinking 开关
#   2. response_format.json_schema 是否真的约束住了输出
#   3. -rea off 是否真的压住了推理过程（对比 reasoning_content 与正文长度）
#   4. finish_reason 是否为 stop（终止标记正常）

param(
  [int]$Port = 8899,
  [string]$Label = "model",
  [string]$Model = ""
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"

Write-Output "======== 兼容性自查: $Label ========"
if ($Model -ne "") {
  $fi = Get-Item $Model
  Write-Output ("文件: {0}" -f $fi.Name)
  Write-Output ("大小: {0} 字节 ({1} MB)" -f $fi.Length, [math]::Round($fi.Length / 1MB, 1))
  $h = Get-FileHash -Path $Model -Algorithm SHA256
  Write-Output ("SHA-256: {0}" -f $h.Hash)
}

# --- 1. 就绪与模板 ---
$tries = 0
do {
  Start-Sleep -Seconds 2
  $tries++
  try { $h2 = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 3 } catch { $h2 = $null }
} while (-not $h2 -and $tries -lt 60)

if (-not $h2) { Write-Output "!! 服务未就绪"; exit 1 }
Write-Output "健康检查: $($h2.status)"

$props = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/props" -TimeoutSec 10
$tpl = "$($props.chat_template)"
Write-Output ("n_ctx={0}  聊天模板长度={1}" -f $props.n_ctx, $tpl.Length)
Write-Output ("模板含 enable_thinking: {0}" -f $(if ($tpl -match "enable_thinking") { "是" } else { "否" }))
Write-Output ("模板含 reasoning_content: {0}" -f $(if ($tpl -match "reasoning_content") { "是" } else { "否" }))
Write-Output ("模板含 think 标签: {0}" -f $(if ($tpl -match "/think") { "是" } else { "否" }))

# --- 2. schema 约束 ---
$schema = @{
  type                 = "object"
  additionalProperties = $false
  required             = @("who", "n")
  properties           = @{
    who = @{ type = "string"; enum = @("self", "other", "unknown") }
    n   = @{ type = "integer" }
  }
}
$body = @{
  messages        = @(@{role = "user"; content = "随便说一句话" })
  response_format = @{ type = "json_schema"; json_schema = @{ name = "compat"; schema = $schema } }
  temperature     = 0
  max_tokens      = 60
} | ConvertTo-Json -Depth 8 -Compress
$b = [System.Text.Encoding]::UTF8.GetBytes($body)
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$r = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/v1/chat/completions" -Method Post -Body $b -ContentType "application/json; charset=utf-8" -TimeoutSec 180
$sw.Stop()
$out = "$($r.choices[0].message.content)"
$schemaOk = $false
$shape = ""
try {
  $parsed = $out | ConvertFrom-Json
  $keys = @($parsed.PSObject.Properties.Name)
  $schemaOk = (($keys -contains "who") -and ($keys -contains "n") -and ($keys.Count -eq 2))
  $shape = $keys -join ","
} catch { }
Write-Output ("schema 约束生效: {0}  字段=[{1}]  输出=[{2}]  finish={3}  {4}s" -f $schemaOk, $shape, $out, $r.choices[0].finish_reason, [math]::Round($sw.Elapsed.TotalSeconds, 1))

# --- 3. thinking 是否真关 ---
$tb = @{
  messages    = @(@{role = "user"; content = "1加1等于几？只回数字，不要解释" })
  temperature = 0
  max_tokens  = 256
} | ConvertTo-Json -Depth 6 -Compress
$bb = [System.Text.Encoding]::UTF8.GetBytes($tb)
$sw2 = [System.Diagnostics.Stopwatch]::StartNew()
$r2 = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/v1/chat/completions" -Method Post -Body $bb -ContentType "application/json; charset=utf-8" -TimeoutSec 240
$sw2.Stop()
$c2 = "$($r2.choices[0].message.content)"
$rc = "$($r2.choices[0].message.reasoning_content)"
$body2 = ($c2 -replace "\s+", " ").Trim()
Write-Output ("thinking 实测: 用时={0}s  输出token={1}  正文长度={2}  推理字段长度={3}" -f [math]::Round($sw2.Elapsed.TotalSeconds, 1), $r2.usage.completion_tokens, $body2.Length, $rc.Length)
Write-Output ("  正文=[{0}]" -f $body2.Substring(0, [Math]::Min(100, $body2.Length)))
if ($r2.usage.completion_tokens -gt 120) { Write-Output "  !! 输出 token 偏多，thinking 可能未真正关闭" }
if ($rc -ne "") { Write-Output "  !! 出现了 reasoning_content，说明推理过程未被关掉" }

# --- 4. 终止标记 ---
Write-Output ("终止标记: finish_reason={0}  ({1})" -f $r2.choices[0].finish_reason, $(if ($r2.choices[0].finish_reason -eq "stop") { "正常结束" } else { "被截断" }))
Write-Output "======== 自查结束 ========"
