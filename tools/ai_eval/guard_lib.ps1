# 校验层（P1–P9）原型：只读「用户原话 + 模型输出」，不看标准答案。
# 目的：验证「程序清洗 + 否决」能把误建和假成功压到什么程度。
# 注意：这些规则是从本轮失败案例反推的，在同一套集合上评估必然偏乐观。

function Normalize([string]$s) {
  if ($null -eq $s) { return "" }
  return ($s -replace "\s", "")
}

function Test-EmptyValue([string]$s) {
  $n = Normalize $s
  return ($n -eq "" -or $n -in @("空", "无", "none", "null", "N/A", "NA", "-"))
}

# P5：剥离「帮我添加一个…」这类指令前缀，得到干净的任务标题
function Clean-TaskText([string]$taskText, [string]$userText) {
  $t = Normalize $taskText
  $u = Normalize $userText

  # 情形 1：整句照抄，且首个分句是指令（含 帮我/添加/记…）→ 丢掉该分句
  if ($t -eq $u -or $u.Contains($t)) {
    if ($t -match "^(帮我|请帮|麻烦|给我|再帮|添加|加个|记一下|记录)") {
      $sepIdx = $t.IndexOfAny([char[]]"；;，,。")
      if ($sepIdx -gt 0) {
        $head = $t.Substring(0, $sepIdx)
        if ($head -match "添加|加个|记|记录|任务") {
          $t = $t.Substring($sepIdx + 1)
        }
      }
    }
  }

  # 情形 2：反复剥掉开头的指令词与量词
  $guard = 0
  while ($guard -lt 8) {
    $before = $t
    $t = [regex]::Replace($t, "^(请|帮我|请帮|麻烦|给我|再帮|添加|加一个|加个任务|加个|记一下|记录一下|记录|任务)", "")
    $t = [regex]::Replace($t, "^(一个|的|：|:)", "")
    if ($t -eq $before) { break }
    $guard++
  }
  return $t.Trim()
}

# P3：只有钟点、没有时段词 → 上午还是下午不明确
function Test-TimeAmbiguous([string]$timeText) {
  $t = Normalize $timeText
  if ($t -eq "") { return $false }
  $hasClock = ($t -match "\d+\s*点" -or $t -match "[一二三四五六七八九十]点")
  $hasPeriod = ($t -match "上午|下午|中午|正午|晚上|晚|早上|早|凌晨|清晨|清早|傍晚|夜里|半夜")
  return ($hasClock -and -not $hasPeriod)
}

# P8b：DueParser 实测不认的说法（依据 test/ai_time_parse_test.dart 的真实输出）
# 生产实现必须直接调用 DueParser，这里只是原型里的近似替代。
function Test-UnparseableTime([string]$timeText) {
  $t = Normalize $timeText
  if ($t -eq "") { return $false }
  return ($t -match "本周|这周|下周(?![一二三四五六日天])|过几天|这两天|这几天|最近|尽快|有空|改天|回头")
}

# 主校验：输入用户原话 + 模型输出，输出「最终动作 + 干净标题 + 程序回复」
function Invoke-Guard($userText, $actual) {
  $blockReasons = New-Object System.Collections.ArrayList
  $noteFlags = New-Object System.Collections.ArrayList

  $u = Normalize $userText
  $action = "$($actual.action)"
  $rawTask = "$($actual.task_text)"
  $rawTime = "$($actual.time_text)"

  # P2：模型没要求创建 → 一律不建
  if ($action -ne "create_task") {
    return [pscustomobject]@{
      action = "no_create"; task_text = ""; time_text = ""
      reply = "我先没有创建任务。你可以补充「做什么」和「什么时候」，再让我加。"
      blocked = @(); notes = @("模型动作=$action")
    }
  }

  # P4：修改 / 取消语义 → 第一版不支持，不新建
  if ($u -match "改到|改成|改期|推迟|延期|推后|推到|延到|挪到|延后|换到|换时间|取消|不用了|不去了|调换|算了") {
    [void]$blockReasons.Add("P4 修改或取消语义")
  }

  # P5/P7：清洗标题，并校验必须来自原话
  $task = Clean-TaskText $rawTask $u
  if ($task -eq "") {
    [void]$blockReasons.Add("P5 清洗后标题为空")
  } elseif (-not $u.Contains($task)) {
    # 允许"去掉一个的我"后仍不匹配则否决
    $loose = $task -replace "^(请|帮我|添加|记一下)", ""
    if (-not $u.Contains($loose)) { [void]$blockReasons.Add("P7 标题不是原文片段（task=$task）") }
    else { $task = $loose }
  } else {
    [void]$noteFlags.Add("P5 已剥离指令前缀")
  }
  if ($task -match "[。，,；;、]") { [void]$blockReasons.Add("P6 标题含多个分句") }

  # P8：时间必须来自原话；P3：时段不明则否决
  $time = Normalize $rawTime
  if ($time -ne "" -and -not (Test-EmptyValue $time)) {
    if (-not $u.Contains($time)) {
      [void]$blockReasons.Add("P8 时间不是原文片段（time=$time）")
      $time = ""
    } elseif (Test-UnparseableTime $time) {
      # P8b：DueParser 实测不认这些说法（见 test/ai_time_parse_test.dart）
      [void]$noteFlags.Add("P8b 解析器不认「$time」，按无时间保存")
      $time = ""
    } elseif (Test-TimeAmbiguous $time) {
      [void]$blockReasons.Add("P3 时段不明确（time=$time）")
    }
  } else {
    $time = ""
  }

  if ($blockReasons.Count -gt 0) {
    $why = ""
    if (@($blockReasons) -contains "P4 修改或取消语义") { $why = "修改或取消已有安排暂时还不支持自动处理，我没有新建任务。" }
    elseif (@($blockReasons) -contains "P3 时段不明确（time=$time）" -or ($blockReasons -join ";") -match "P3") { $why = "时间只说了「$time」，我不确定是上午还是下午，请补充一下。" }
    elseif (($blockReasons -join ";") -match "P6") { $why = "这句里像是包含不止一件事，我先没有创建。请一次说一件事，我分开记。" }
    else { $why = "我没能可靠地取出「做什么」，先没有创建。请再说具体一点。" }
    return [pscustomobject]@{
      action = "no_create"; task_text = ""; time_text = ""
      reply = $why; blocked = @($blockReasons); notes = @($noteFlags)
    }
  }

  # 通过全部校验 → 由程序拼装回复，不使用模型文案（P1）
  $reply = if ($time -ne "") { "已添加：「$task」（$time）" } else { "已添加：「$task」" }
  return [pscustomobject]@{
    action = "create_task"; task_text = $task; time_text = $time
    reply = $reply; blocked = @(); notes = @($noteFlags)
  }
}
