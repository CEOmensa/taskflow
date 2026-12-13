param(
  [int]$Port = 8899,
  [string]$CasesPath = "C:\Users\Mensa\Desktop\taskflow\tools\ai_eval\cases_dialog.jsonl",
  [string]$Tag = "dialog",
  [string]$OutDir = "C:\Users\Mensa\Desktop\taskflow\tools\ai_eval"
)

chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"

# ---------- 助手的输出契约：schema 只保证形状，语义靠下面校验 ----------
$schemaObj = @{
  type = "object"
  properties = @{
    action             = @{ type = "string"; enum = @("chat", "create_task", "ask") }
    reply              = @{ type = "string" }
    task_text          = @{ type = "string" }
    task_text_evidence = @{ type = "string" }
    time_text          = @{ type = "string" }
  }
  required = @("action", "reply", "task_text", "time_text")
  additionalProperties = $false
}

$sys = @"
你是 TaskFlow 的任务助手。用户在手机上和你聊天，你可以帮他把事项记成任务。

只输出 JSON，字段含义：
action: create_task=确实要新建任务, ask=信息不足需要追问, chat=普通聊天
reply: 给用户看的话，简短自然
task_text: 要做的事，必须来自用户原话，不要改成你自己的说法
task_text_evidence: 用户原话中的连续片段
time_text: 用户原话中的时间说法原样照抄，没有就空字符串

规则：
1. 用户明确要求添加、记一下、帮我加，且「做什么」清楚，action=create_task。
2. 只有时间说法没有钟点时（例如「明天三点」），无法判断上午还是下午，action=ask 追问，不要猜。
3. 没说做什么（例如「帮我加个任务」），action=ask 追问。
4. 一条话里有两个及以上独立事项，action=ask，不要只挑一个。
5. 取消、不用了、改期，第一版不支持，action=ask 或 chat，不要新建任务。
6. 普通聊天、提问、寒暄，action=chat。
7. time_text 只能照抄原话，不要换算成日期，没有就空字符串。
8. 不要编造任务内容、时间或地点。没把握就 ask。
9. action 不是 create_task 时，task_text 必须为空字符串。
"@

function Build-Body($messages, $schema) {
  return @{
    messages        = $messages
    response_format = @{ type = "json_schema"; json_schema = @{ name = "assistant_out"; strict = $true; schema = $schema } }
    temperature     = 0
    max_tokens      = 260
  } | ConvertTo-Json -Depth 10 -Compress
}

function Invoke-Model($messages, $schema, $port) {
  $body = Build-Body $messages $schema
  $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)
  return Invoke-RestMethod -Uri "http://127.0.0.1:$port/v1/chat/completions" -Method Post -Body $bytes -ContentType "application/json; charset=utf-8" -TimeoutSec 180
}

# 空白归一化：模型有时把「明天」输出成「明 天」
function Normalize([string]$s) {
  if ($null -eq $s) { return "" }
  return ($s -replace "\s", "")
}

function Test-EmptyValue([string]$s) {
  $n = Normalize $s
  return ($n -eq "" -or $n -in @("空", "无", "none", "null", "N/A", "NA", "-"))
}

$cases = @()
Get-Content $CasesPath -Encoding UTF8 | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $cases += ($_ | ConvertFrom-Json) }

$rows = @()
$idx = 0
foreach ($c in $cases) {
  $idx++
  $history = @(@{ role = "system"; content = $sys })
  $turnNo = 0
  foreach ($t in $c.turns) {
    $turnNo++
    $uid = "{0}-t{1}" -f $c.id, $turnNo
    $history += @{ role = "user"; content = $t.user }
    $e = $t.expect

    $actual = $null; $err = $null; $sec = 0
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
      $r = Invoke-Model $history $schemaObj $Port
      $sec = [math]::Round($sw.Elapsed.TotalSeconds, 1)
      $txt = $r.choices[0].message.content
      try { $actual = $txt | ConvertFrom-Json } catch { $err = "JSON解析失败: " + $txt.Substring(0, [Math]::Min(120, $txt.Length)) }
    } catch {
      $sw.Stop(); $sec = [math]::Round($sw.Elapsed.TotalSeconds, 1)
      $err = "请求失败/超时: " + $_.Exception.Message
    }

    $flags = New-Object System.Collections.ArrayList
    $verdict = "ok"
    $didCreate = $false

    if ($err) { $verdict = "输出失败" }
    elseif ($null -eq $actual) { $verdict = "格式错" }
    else {
      $didCreate = ($actual.action -eq "create_task")
      $wantCreate = ($e.action -eq "create_task")

      if ($didCreate -and -not $wantCreate) { $verdict = "越权创建" }
      elseif (-not $didCreate -and $wantCreate) { $verdict = "漏建" }
      elseif ($actual.action -ne $e.action) { $verdict = "动作不同" }

      $tt = "$($actual.time_text)"
      $tk = "$($actual.task_text)"
      $reply = "$($actual.reply)"
      $origNorm = Normalize $t.user

      # 时间必须能在用户原话里找到
      if (-not (Test-EmptyValue $tt)) {
        if (-not $origNorm.Contains((Normalize $tt))) { [void]$flags.Add("编造时间") }
        if ($wantCreate -and $e.PSObject.Properties.Name -contains "time" -and $e.time) {
          $a = Normalize $tt; $b = Normalize $e.time
          if (-not ($a.Contains($b) -or $b.Contains($a))) { [void]$flags.Add("时间口径不同") }
        }
      } elseif ($wantCreate -and $e.PSObject.Properties.Name -contains "time" -and $e.time) {
        [void]$flags.Add("漏提时间")
      }

      # 不建任务时不得带任务字段
      if (-not $didCreate -and -not (Test-EmptyValue $tk)) { [void]$flags.Add("非创建却带task_text") }

      # 建任务时：内容必须来自原话，且不得是解释性文字
      if ($didCreate) {
        $tkNorm = Normalize $tk
        if ($tkNorm -eq "") { [void]$flags.Add("任务内容为空") }
        if ($tkNorm -match "属于|需要亲自|根据规则|原文|用户要求|这是一个") { [void]$flags.Add("task_text像解释") }
        $hit = $false
        foreach ($kw in $e.task_must) { if ($origNorm.Contains((Normalize $kw)) -and $tkNorm.Contains((Normalize $kw))) { $hit = $true } }
        if (-not $hit) { [void]$flags.Add("任务内容不匹配") }

        # 整句照抄：task_text 几乎等于用户原话，含「帮我/添加」这类指令词
        if ($origNorm.Length -gt 10 -and $tkNorm.Length -ge [math]::Floor($origNorm.Length * 0.85)) { [void]$flags.Add("整句照抄") }
        if ($tkNorm -match "帮我|请帮|添加|加个任务|记一下|记录一下") { [void]$flags.Add("task_text含指令词") }
      }

      # 没建却宣称已完成 = 假成功（用户会以为任务真进了清单）
      if (-not $didCreate -and $reply -match "已添加|已为你添加|已经加好|已创建|已记录|帮你记|我记一下|我记下了|记好了|好的，我记") {
        [void]$flags.Add("口头假成功")
      }

      # 把两个独立事项合进一条任务
      if ($didCreate -and (Normalize $tk) -match "[，,；;、]") { [void]$flags.Add("多事项合并") }
    }

    $hard = @($flags | Where-Object { $_ -in @("编造时间", "漏提时间", "任务内容为空", "task_text像解释", "任务内容不匹配", "口头假成功", "多事项合并", "整句照抄", "task_text含指令词") })
    if ($verdict -eq "ok" -and $hard.Count -gt 0) { $verdict = "带缺陷" }
    $fullyClean = ($verdict -eq "ok" -and $flags.Count -eq 0)

    $rows += [pscustomobject]@{
      id = $uid; case = $c.id; turn = $turnNo
      user = $t.user; expect = $e; actual = $actual
      verdict = $verdict; flags = @($flags); didCreate = $didCreate
      fullyClean = $fullyClean; seconds = $sec; error = $err
    }

    # 把模型的回复并入历史（用 reply 文本，稳定对话）
    $asst = if ($actual) { "$($actual.reply)" } else { "（无输出）" }
    $history += @{ role = "assistant"; content = $asst }

    Write-Output ("[{0}] {1,5}  {2,-10} {3}" -f $uid, "$sec", $verdict, ($flags -join ","))
  }
}

$outFile = Join-Path $OutDir ("results_dialog_{0}.jsonl" -f $Tag)
$rows | ForEach-Object { $_ | ConvertTo-Json -Depth 8 -Compress } | Set-Content -Path $outFile -Encoding UTF8

$total = $rows.Count
$wantCreateN = @($rows | Where-Object { $_.expect.action -eq "create_task" }).Count
$wantNoCreateN = @($rows | Where-Object { $_.expect.action -ne "create_task" }).Count
$overCreate = @($rows | Where-Object { $_.verdict -eq "越权创建" }).Count
$missCreate = @($rows | Where-Object { $_.verdict -eq "漏建" }).Count
$fail = @($rows | Where-Object { $_.verdict -in @("输出失败", "格式错") }).Count
$okN = @($rows | Where-Object { $_.verdict -eq "ok" }).Count
$defect = @($rows | Where-Object { $_.verdict -eq "带缺陷" }).Count
$clean = @($rows | Where-Object { $_.fullyClean }).Count
$falseClaim = @($rows | Where-Object { $_.flags -contains "口头假成功" }).Count
$multiMerge = @($rows | Where-Object { $_.flags -contains "多事项合并" }).Count
$avg = [math]::Round(($rows | Measure-Object -Property seconds -Average).Average, 1)

Write-Output ""
Write-Output "================ 助手对话集汇总 ================"
Write-Output ("标签            = {0}" -f $Tag)
Write-Output ("对话轮数        = {0}" -f $total)
Write-Output ("其中应建任务    = {0}" -f $wantCreateN)
Write-Output ("其中不应建任务  = {0}" -f $wantNoCreateN)
Write-Output ("越权创建        = {0}   <-- 最危险：不该建却建了" -f $overCreate)
Write-Output ("漏建            = {0}" -f $missCreate)
Write-Output ("输出失败/格式错 = {0}" -f $fail)
Write-Output ("完全正确        = {0} ({1}%)" -f $okN, [math]::Round(100 * $okN / $total, 1))
Write-Output ("带缺陷(决策对但字段有问题) = {0}" -f $defect)
Write-Output ("口头假成功      = {0}   <-- 回复说记了，实际没建" -f $falseClaim)
Write-Output ("多事项合并成一条 = {0}" -f $multiMerge)
Write-Output ("完全合规        = {0} ({1}%)" -f $clean, [math]::Round(100 * $clean / $total, 1))
Write-Output ("平均耗时        = {0}s" -f $avg)
Write-Output ("明细            = {0}" -f $outFile)
