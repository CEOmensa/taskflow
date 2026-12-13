# TaskFlow 本地模型评测：对 JSONL 测试集逐条推理并统计
#
# 用法：
#   powershell -File tools/ai_eval/run_eval.ps1 -Port 8899
#   powershell -File tools/ai_eval/run_eval.ps1 -Port 8899 -Tag qwen17b -CasesPath ...cases_holdout.jsonl
#
# 前置：llama-server 已启动（-rea off --jinja），模型已加载。
#
# 判定口径（写在这里，避免事后解释）：
#   主判定（互斥，按严重度）：
#     超时/请求失败 = 请求异常
#     格式错        = 输出无法解析为 JSON / 缺字段
#     误建          = 期望不建，实际 create 且 who=self        ← 最严重，会真的写库
#     漏建          = 期望建，实际没建或 who≠self
#     带缺陷        = 建/不建判断正确，但时间或内容有问题
#     ok            = 判断正确且无缺陷
#   附加标记（可共存）：
#     编造时间      = time_text 非空，但该字符串在原文中不存在      ← 硬错误
#     漏提时间      = 期望有时间，实际 time_text 为空                ← 硬错误
#     内容无依据    = task_text_evidence 非空但不在原文中            ← 硬错误
#     时间口径不同  = 期望与实际的时间片段互不包含（信息性，不算错）
#     多事项未识别  = 期望 multi=true，实际 false（信息性，结果都是不建）
#     细分意图不同  = 同为「不建」但在 none/cancel/modify/ask 之间不同（信息性）

param(
  [int]$Port = 8899,
  [int]$Limit = 0,
  [string]$Tag = "run",
  [string]$CasesPath = "C:\Users\Mensa\Desktop\taskflow\tools\ai_eval\cases.jsonl",
  [string]$GrammarPath = "C:\Users\Mensa\Desktop\taskflow\tools\ai_eval\grammar.gbnf",
  [string]$OutPath = ""
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"
# 评分规则统一放在 score_lib.ps1，与 rescore.ps1 共用，避免两处口径漂移
. "$PSScriptRoot\score_lib.ps1"

if ($OutPath -eq "") {
  $OutPath = "C:\Users\Mensa\Desktop\taskflow\tools\ai_eval\results_$Tag.jsonl"
}

$sys = "你是 TaskFlow 的信息抽取器。只输出 JSON，不解释。"

# 输出的结构约束。用 response_format.json_schema —— 实测说明：
# /v1/chat/completions 的顶级 grammar 字段会被静默忽略，必须走 response_format。
# 约束只保证「形状合法」，不保证语义正确，语义仍由程序校验层负责。
$schemaObj = @{
  type                 = "object"
  additionalProperties = $false
  required             = @("intent", "task_text", "task_text_evidence", "who", "time_text", "done", "canceled", "multi", "reason")
  properties           = @{
    intent             = @{ type = "string"; enum = @("create", "none", "modify", "cancel", "ask") }
    task_text          = @{ type = "string" }
    task_text_evidence = @{ type = "string" }
    who                = @{ type = "string"; enum = @("self", "other", "unknown") }
    time_text          = @{ type = "string" }
    done               = @{ type = "boolean" }
    canceled           = @{ type = "boolean" }
    multi              = @{ type = "boolean" }
    reason             = @{ type = "string" }
  }
}
$responseFormat = @{ type = "json_schema"; json_schema = @{ name = "taskflow_extract"; schema = $schemaObj } }

function Build-User([string]$text, $sender, $group) {
  $s = if ($null -eq $sender -or $sender -eq "") { "（无）" } else { $sender }
  $g = if ($null -eq $group -or $group -eq "") { "（无，可能是单聊）" } else { $group }
  # 刻意不提供「收到时间」：给了时间戳，模型会把它抄进 time_text 冒充任务时间。
  # 本项目也不需要模型换算日期——它只负责抄原文，日期由 DueParser 算。
  return @"
判断下面这条手机通知，是否包含「手机主人需要亲自完成的待办」。

严格规则：
1. who 默认 unknown。只有消息明确要求收信人去做某事，才是 self。
2. 以下一律 none：公告、通知、广告、物流取件、支付结果、系统提醒、寒暄、提问。
3. task_text 必须能从原文直接读出「做什么」。只要原文说清了做什么就是有效待办，「交表」「开会」这种短句也算，不要因为字数少就判 none。只有确实说不出做什么才判 none，例如「有空处理一下」「那个东西弄一下」。
4. 已经做完 → done=true，intent=none。
5. 取消、不用了 → canceled=true，intent=cancel，不建任务。
6. 改期、改地点 → intent=modify，不建任务。
7. 一条消息有两个及以上独立事项 → multi=true，intent=none。
8. time_text 只能抄原文里出现的时间说法，原文没有就填空字符串。不要写具体日期或时间戳。

示例：
「明天下午三点开研讨会」→ intent=create, task_text=开研讨会, who=self, time_text=明天下午三点
「有空处理一下」→ intent=none
「您的快递已放至菜鸟驿站」→ intent=none
「小王负责提交材料」→ intent=none, who=other
「交表」→ intent=create, task_text=交表, who=self

发送人：$s
群名：$g
消息：$text
"@
}

$cases = Get-Content $CasesPath -Encoding UTF8 | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $_ | ConvertFrom-Json }
if ($Limit -gt 0) { $cases = $cases | Select-Object -First $Limit }

$results = @()
$idx = 0
foreach ($c in $cases) {
  $idx++
  $user = Build-User $c.text $c.sender $c.group
  $body = @{
    messages        = @(@{role = "system"; content = $sys }, @{role = "user"; content = $user })
    response_format = $responseFormat
    temperature     = 0
    max_tokens      = 220
  } | ConvertTo-Json -Depth 12 -Compress

  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  $actual = $null
  $raw = $null
  $err = $null
  $usageOut = $null
  try {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)
    $resp = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/v1/chat/completions" -Method Post `
      -Body $bytes -ContentType "application/json; charset=utf-8" -TimeoutSec 180
    $raw = $resp.choices[0].message.content
    $usageOut = $resp.usage.completion_tokens
    $actual = $raw | ConvertFrom-Json
  }
  catch { $err = $_.Exception.Message }
  $sw.Stop()

  $e = $c.expect
  $v = Get-Verdict $c.text $e $actual $err
  $verdict = $v.verdict
  $flags = $v.flags

  $row = [ordered]@{
    id         = $c.id
    text       = $c.text
    expect     = $e
    actual     = $actual
    verdict    = $verdict
    flags      = @($flags)
    seconds    = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    tokens_out = $usageOut
    error      = $err
  }
  $results += [pscustomobject]$row

  $mark = if ($verdict -eq "ok") { "  " } else { "!!" }
  $fl = if ($flags.Count -gt 0) { " {" + ($flags -join ",") + "}" } else { "" }
  Write-Output ("{0} {1} [{2}] {3}s  {4} -> {5}{6}" -f $mark, $c.id, $verdict, $row.seconds, $c.text, $(if ($actual) { "$($actual.intent)/$($actual.who)" } else { "null" }), $fl)
}

# 落盘
$results | ForEach-Object { $_ | ConvertTo-Json -Depth 8 -Compress } | Set-Content -Path $OutPath -Encoding UTF8

Write-Output ""
Write-Output "======== 汇总 [$Tag] ========"
Write-Output ("总数={0}" -f $results.Count)
$results | Group-Object verdict | Sort-Object Count -Descending | ForEach-Object {
  Write-Output ("  {0,-14} {1}" -f $_.Name, $_.Count)
}
Write-Output "--- 附加标记 ---"
$allFlags = $results | ForEach-Object { $_.flags } | Where-Object { $_ }
if ($allFlags) {
  $allFlags | Group-Object | Sort-Object Count -Descending | ForEach-Object {
    Write-Output ("  {0,-14} {1}" -f $_.Name, $_.Count)
  }
} else { Write-Output "  （无）" }
$ok = ($results | Where-Object { $_.verdict -eq "ok" }).Count
Write-Output ("完全正确={0}  正确率={1}%" -f $ok, [math]::Round(100 * $ok / $results.Count, 1))
$built = ($results | Where-Object { $_.actual -and $_.actual.intent -eq "create" -and $_.actual.who -eq "self" }).Count
$should = ($results | Where-Object { $_.expect.intent -eq "create" -and $_.expect.who -eq "self" }).Count
Write-Output ("实际会建任务={0}  应建={1}" -f $built, $should)
$avg = ($results | Measure-Object -Property seconds -Average).Average
Write-Output ("平均耗时={0}s" -f [math]::Round($avg, 1))
Write-Output ("结果文件={0}" -f $OutPath)
