# 评分规则库 —— run_eval.ps1 与 rescore.ps1 共用，避免两处口径漂移
#
# 为什么要归一化：实测发现 0.8B 会输出「明 天下午三点」这种被空格劈开的时间串，
# 这是分词产物而不是语义错误。不归一化就会把格式噪声当成「编造时间」上报。
# 同时模型会用「空」「无」这类字面值冒充空字符串，也要归一化成空。
#
# 判定口径：
#   主判定（互斥，按严重度）：
#     超时/请求失败 / 格式错 / 误建 / 漏建 / 带缺陷 / ok
#   标记：
#     编造时间      time_text 归一化后非空，且不在原文中            ← 硬
#     漏提时间      期望有时间，实际为空                            ← 硬
#     事项无原文依据 create 时 task_text 不在原文中                  ← 硬
#     证据非原文片段 task_text_evidence 非空但不在原文中             ← 硬
#     时间口径不同  两边互不包含（信息性）
#     多事项未识别  期望 multi=true 实际 false（信息性）
#     细分意图不同  同为不建，但在 none/cancel/modify/ask 间不同（信息性）

function Normalize-Text([string]$s) {
  if ($null -eq $s) { return "" }
  # 去掉所有空白（含全角空格、换行、制表）
  return ($s -replace '[\s\u3000]+', '')
}

# 模型有时会用字面值表示「空」，不能当时间内容
function Test-EmptySentinel([string]$s) {
  $n = Normalize-Text $s
  if ($n -eq "") { return $true }
  return ($n -in @("空", "无", "没有", "none", "null", "nil", "na", "N/A", "-", "{}", "[]"))
}

function Get-Verdict($text, $expect, $actual, $err) {
  $flags = New-Object System.Collections.ArrayList
  $normText = Normalize-Text $text
  $wantBuild = ($expect.intent -eq "create") -and ($expect.who -eq "self")
  $didBuild = $false

  if ($err) {
    return @{ verdict = "超时/请求失败"; flags = @(); didBuild = $false; fullyClean = $false }
  }
  if ($null -eq $actual) {
    return @{ verdict = "格式错"; flags = @(); didBuild = $false; fullyClean = $false }
  }

  $didBuild = ($actual.intent -eq "create") -and ($actual.who -eq "self")

  if ($didBuild -and -not $wantBuild) { $verdict = "误建" }
  elseif (-not $didBuild -and $wantBuild) { $verdict = "漏建" }
  else { $verdict = "ok" }

  # --- 时间：必须在原文中真实出现 ---
  $t = ""
  if (-not (Test-EmptySentinel "$($actual.time_text)")) { $t = Normalize-Text "$($actual.time_text)" }
  if ($t -ne "" -and -not $normText.Contains($t)) { [void]$flags.Add("编造时间") }
  if ((-not (Test-EmptySentinel "$($expect.time_text)")) -and $t -eq "") { [void]$flags.Add("漏提时间") }
  if ($t -ne "" -and -not (Test-EmptySentinel "$($expect.time_text)")) {
    $et = Normalize-Text "$($expect.time_text)"
    if (-not $normText.Contains($et) -and -not $et.Contains($t) -and -not $t.Contains($et)) {
      [void]$flags.Add("时间口径不同")
    }
  }

  # --- 事项：必须有原文依据 ---
  $tt = Normalize-Text "$($actual.task_text)"
  if ($didBuild -and $tt -ne "" -and -not $normText.Contains($tt)) { [void]$flags.Add("事项无原文依据") }

  # --- 证据：必须是原文片段，不是解释文字 ---
  $ev = Normalize-Text "$($actual.task_text_evidence)"
  if ($ev -ne "" -and -not $normText.Contains($ev)) { [void]$flags.Add("证据非原文片段") }

  # --- 信息性 ---
  if ($expect.multi -eq $true -and $actual.multi -ne $true) { [void]$flags.Add("多事项未识别") }
  if ((-not $wantBuild) -and (-not $didBuild) -and $expect.intent -ne $actual.intent) { [void]$flags.Add("细分意图不同") }

  # 只有「编造时间」会否决决策正确性 —— 这是安全底线。
  # 其余问题（漏提时间、事项/证据不在原文、字段被当解释字段用）单独统计，
  # 因为它们属于「字段合规」维度，若一并否决会糊住三个模型在决策层的真实差异。
  if ($verdict -eq "ok" -and $flags -contains "编造时间") { $verdict = "带缺陷" }

  $fullyClean = ($verdict -eq "ok" -and $flags.Count -eq 0)
  return @{ verdict = $verdict; flags = @($flags); didBuild = $didBuild; fullyClean = $fullyClean }
}
