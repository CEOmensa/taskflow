# 切换 llama-server 到指定模型，并做兼容性自查
#
# 用法：
#   powershell -File tools/ai_eval/switch_model.ps1 -Model "D:\ai-models\Qwen3-1.7B-Q4_K_M.gguf"
#
# 做四件事：
#   1. 停掉 8899 上已有的 llama-server
#   2. 用统一参数启动（-c 4096 -t 8 -rea off --jinja）
#   3. 等健康检查通过，打印 n_ctx / 聊天模板长度 / 是否含 thinking 开关
#   4. 三项实测：schema 约束是否生效、thinking 是否真关、EOS 是否正常终止
#
# 「换一个 -m 路径」不等于适配。第 4 步是每换一个模型都必须重跑的，结果要记录。

param(
  [Parameter(Mandatory = $true)][string]$Model,
  [int]$Port = 8899,
  [int]$Ctx = 4096,
  [int]$Threads = 8
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"
$srv = "D:\ai-models\llama-b12939\llama-server.exe"

if (-not (Test-Path $Model)) { Write-Output "模型不存在: $Model"; exit 1 }

# --- 1. 停掉旧服务 ---
$conns = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
if ($conns) {
  foreach ($c in $conns) {
    Write-Output "停止旧服务 PID=$($c.OwningProcess)"
    Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue
  }
  Start-Sleep -Seconds 2
}

# --- 2. 启动 ---
Write-Output "启动模型: $Model"
$log = "D:\ai-models\server_$([System.IO.Path]::GetFileNameWithoutExtension($Model)).log"
$args = @("-m", $Model, "-c", $Ctx, "-t", $Threads, "-rea", "off", "--port", $Port, "--jinja", "-np", "1", "--no-warmup")
$p = Start-Process -FilePath $srv -ArgumentList $args -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru -WindowStyle Hidden
Write-Output "PID=$($p.Id)  日志=$log"

# --- 3. 等就绪 ---
$ok = $false
for ($i = 0; $i -lt 90; $i++) {
  Start-Sleep -Seconds 1
  try {
    $h = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 3
    if ($h.status -eq "ok") { $ok = $true; break }
  } catch { }
  if ($p.HasExited) { break }
}
if (-not $ok) {
  Write-Output "!! 启动失败，退出码=$($p.ExitCode)"
  if (Test-Path "$log.err") { Get-Content "$log.err" | Select-Object -Last 15 }
  exit 1
}
Write-Output "服务就绪（等待 $($i)s）"

$props = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/props" -TimeoutSec 10
Write-Output "n_ctx=$($props.n_ctx)"
$tpl = "$($props.chat_template)"
Write-Output "聊天模板长度=$($tpl.Length)"
if ($tpl -match "enable_thinking") { Write-Output "模板含 enable_thinking 开关: 是" } else { Write-Output "模板含 enable_thinking 开关: 否" }
if ($tpl -match "reasoning_content") { Write-Output "模板支持 reasoning_content: 是" } else { Write-Output "模板支持 reasoning_content: 否" }

# --- 4a. schema 约束是否真生效 ---
$schema = @{ type = "object"; additionalProperties = $false; required = @("who"); properties = @{ who = @{ type = "string"; enum = @("self", "other", "unknown") } } }
$body = @{
  messages        = @(@{role = "user"; content = "随便说点什么" })
  response_format = @{ type = "json_schema"; json_schema = @{ name = "t"; schema = $schema } }
  temperature     = 0
  max_tokens      = 40
} | ConvertTo-Json -Depth 8 -Compress
$b = [System.Text.Encoding]::UTF8.GetBytes($body)
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$r = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/v1/chat/completions" -Method Post -Body $b -ContentType "application/json; charset=utf-8" -TimeoutSec 120
$sw.Stop()
$out = $r.choices[0].message.content
$schemaOk = $false
try { $parsed = $out | ConvertFrom-Json; if ($null -ne $parsed.who) { $schemaOk = $true } } catch { }
Write-Output ("schema 约束生效: {0}  输出=[{1}]  finish={2}  {3}s" -f $schemaOk, $out, $r.choices[0].finish_reason, [math]::Round($sw.Elapsed.TotalSeconds, 1))

# --- 4b. thinking 是否真关 ---
# 判据：同一问题在 off 下不应出现大段推理文本，且答案直接给出
$tb = @{
  messages    = @(@{role = "user"; content = "1加1等于几？只回数字" })
  temperature = 0
  max_tokens  = 200
} | ConvertTo-Json -Depth 6 -Compress
$bb = [System.Text.Encoding]::UTF8.GetBytes($tb)
$sw2 = [System.Diagnostics.Stopwatch]::StartNew()
$r2 = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/v1/chat/completions" -Method Post -Body $bb -ContentType "application/json; charset=utf-8" -TimeoutSec 180
$sw2.Stop()
$c2 = $r2.choices[0].message.content
$rc = $r2.choices[0].message.reasoning_content
Write-Output ("thinking 检查: 用时={0}s 输出token={1} 正文长度={2} reasoning长度={3}" -f [math]::Round($sw2.Elapsed.TotalSeconds, 1), $r2.usage.completion_tokens, "$c2".Length, $(if ($rc) { "$rc".Length } else { 0 }))
Write-Output ("  正文=[{0}]" -f ("$c2" -replace "\s+", " ").Substring(0, [Math]::Min(80, ("$c2" -replace "\s+", " ").Length)))

# --- 4c. 终止标记 ---
Write-Output ("终止标记: finish_reason={0}（stop 表示正常结束，length 表示被 max_tokens 截断）" -f $r2.choices[0].finish_reason)

Write-Output "======== 自查完成 ========"
