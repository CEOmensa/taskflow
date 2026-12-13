param(
  [string[]]$Tags = @("qwen35_2b", "qwen35_08b", "qwen3_17b"),
  [string]$Dir = "C:\Users\Mensa\Desktop\taskflow\tools\ai_eval"
)

chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"
. (Join-Path $Dir "guard_lib.ps1")

function Score-Guarded($row, $g, [string]$sessionText) {
  $e = $row.expect
  # 多轮场景：标题可能来自更早的轮次，因此按整段会话原文校验，而不是只看当轮
  $u = Normalize $sessionText
  $flags = New-Object System.Collections.ArrayList
  $didCreate = ($g.action -eq "create_task")
  $wantCreate = ($e.action -eq "create_task")
  $verdict = "ok"

  if ($didCreate -and -not $wantCreate) { $verdict = "越权创建" }
  elseif (-not $didCreate -and $wantCreate) { $verdict = "漏建" }
  elseif (-not $didCreate -and -not $wantCreate) { $verdict = "ok" }

  if ($didCreate) {
    if ($g.task_text -eq "") { [void]$flags.Add("任务内容为空") }
    if ((Normalize $g.task_text) -match "[。，,；;、]") { [void]$flags.Add("多事项合并") }
    if (-not $u.Contains((Normalize $g.task_text))) { [void]$flags.Add("任务内容不在原文") }
    $hit = $false
    foreach ($kw in $e.task_must) { if ((Normalize $g.task_text).Contains((Normalize $kw))) { $hit = $true } }
    if (-not $hit) { [void]$flags.Add("任务内容不匹配") }
    if ($e.PSObject.Properties.Name -contains "time" -and $e.time) {
      $a = Normalize $g.time_text; $b = Normalize $e.time
      if ($a -eq "") { [void]$flags.Add("漏提时间") }
      elseif (-not ($a.Contains($b) -or $b.Contains($a))) { [void]$flags.Add("时间口径不同") }
    }
    if ((Normalize $g.time_text) -ne "" -and -not $u.Contains((Normalize $g.time_text))) { [void]$flags.Add("编造时间") }
  } else {
    # P1：回复由程序生成，此处只验证是否仍出现「已完成」类措辞
    if ("$($g.reply)" -match "已添加|已记录|已创建|我记一下|我记下了") { [void]$flags.Add("口头假成功") }
  }

  $hard = @($flags | Where-Object { $_ -in @("任务内容为空", "多事项合并", "任务内容不在原文", "任务内容不匹配", "漏提时间", "编造时间", "口头假成功") })
  if ($verdict -eq "ok" -and $hard.Count -gt 0) { $verdict = "带缺陷" }
  return [pscustomobject]@{
    id = $row.id; user = $row.user; expect = $e.action
    before = $row.verdict
    action = $g.action; task_text = $g.task_text; time_text = $g.time_text; reply = $g.reply
    blocked = @($g.blocked); notes = @($g.notes)
    verdict = $verdict; flags = @($flags); fullyClean = ($verdict -eq "ok" -and $flags.Count -eq 0)
  }
}

$summary = @()
foreach ($tag in $Tags) {
  $in = Join-Path $Dir ("results_dialog_{0}.jsonl" -f $tag)
  if (-not (Test-Path $in)) { Write-Output "跳过（无文件）: $tag"; continue }
  $rows = @()
  Get-Content $in -Encoding UTF8 | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $rows += ($_ | ConvertFrom-Json) }

  $guarded = @()
  $sessionByCase = @{}
  foreach ($r in $rows) {
    # 累积同一 case 内所有用户原话，供多轮校验使用
    $acc = if ($sessionByCase.ContainsKey($r.case)) { $sessionByCase[$r.case] } else { "" }
    $acc = $acc + $r.user
    $sessionByCase[$r.case] = $acc

    $g = Invoke-Guard $acc $r.actual
    $guarded += (Score-Guarded $r $g $acc)
  }

  $out = Join-Path $Dir ("results_dialog_{0}_guarded.jsonl" -f $tag)
  $guarded | ForEach-Object { $_ | ConvertTo-Json -Depth 8 -Compress } | Set-Content -Path $out -Encoding UTF8

  $total = $guarded.Count
  $bOver = @($guarded | Where-Object { $_.before -eq "越权创建" }).Count
  $bMiss = @($guarded | Where-Object { $_.before -eq "漏建" }).Count
  $bOk = @($guarded | Where-Object { $_.before -eq "ok" }).Count
  $aOver = @($guarded | Where-Object { $_.verdict -eq "越权创建" }).Count
  $aMiss = @($guarded | Where-Object { $_.verdict -eq "漏建" }).Count
  $aOk = @($guarded | Where-Object { $_.verdict -eq "ok" }).Count
  $aDefect = @($guarded | Where-Object { $_.verdict -eq "带缺陷" }).Count
  $aClean = @($guarded | Where-Object { $_.fullyClean }).Count
  $falseClaim = @($guarded | Where-Object { $_.flags -contains "口头假成功" }).Count
  $blockedN = @($guarded | Where-Object { $_.blocked.Count -gt 0 }).Count

  Write-Output "########## $tag ##########"
  Write-Output ("  越权创建   {0} -> {1}" -f $bOver, $aOver)
  Write-Output ("  漏建       {0} -> {1}" -f $bMiss, $aMiss)
  Write-Output ("  完全正确   {0} -> {1}" -f $bOk, $aOk)
  Write-Output ("  带缺陷     -> {0}" -f $aDefect)
  Write-Output ("  完全合规   -> {0} / {1}  ({2}%)" -f $aClean, $total, [math]::Round(100 * $aClean / $total, 1))
  Write-Output ("  口头假成功 -> {0}" -f $falseClaim)
  Write-Output ("  被校验层拦住 {0} 轮" -f $blockedN)
  Write-Output "  仍不合格的轮次:"
  $guarded | Where-Object { $_.verdict -ne "ok" } | ForEach-Object {
    Write-Output ("    {0} [{1}] 期望={2} 得到={3} {4} {5}" -f $_.id, $_.user, $_.expect, $_.action, $_.verdict, (($_.flags + $_.blocked) -join ","))
  }
  Write-Output ""

  $summary += [pscustomobject]@{
    tag = $tag; over_before = $bOver; over_after = $aOver
    miss_before = $bMiss; miss_after = $aMiss
    clean_after = $aClean; total = $total; falseClaim = $falseClaim
  }
}
