# 用统一的评分规则重新计算已有结果，不重新推理
#
# 用法：
#   powershell -File tools/ai_eval/rescore.ps1 -In results_qwen35_08b_dev.jsonl
#
# 为什么要有这个：判定口径修正后（空白归一化、字面空值归一化），
# 原始模型输出没变，重跑推理只会浪费时间且拿不到可比数据。
# 从落盘的 actual 结果重算，既能修正口径，也保证三个模型用完全相同的规则。

param(
  [Parameter(Mandatory = $true)][string]$In,
  [string]$OutFile = ""
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"
. "$PSScriptRoot\score_lib.ps1"

if ($OutFile -eq "") { $OutFile = $In -replace "\.jsonl$", "_rescored.jsonl" }

$rows = Get-Content $In -Encoding UTF8 | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $_ | ConvertFrom-Json }

$scored = @()
foreach ($r in $rows) {
  $v = Get-Verdict $r.text $r.expect $r.actual $r.error
  $o = [ordered]@{
    id         = $r.id
    text       = $r.text
    expect     = $r.expect
    actual     = $r.actual
    verdict    = $v.verdict
    flags      = $v.flags
    fullyClean = $v.fullyClean
    seconds    = $r.seconds
    tokens_out = $r.tokens_out
    error      = $r.error
  }
  $scored += [pscustomobject]$o
}

$scored | ForEach-Object { $_ | ConvertTo-Json -Depth 8 -Compress } | Set-Content -Path $OutFile -Encoding UTF8

$name = [System.IO.Path]::GetFileNameWithoutExtension($In)
Write-Output "======== $name ========"
$total = $scored.Count
$shouldBuild = @($scored | Where-Object { $_.expect.intent -eq "create" -and $_.expect.who -eq "self" }).Count
$shouldNot = $total - $shouldBuild
$didBuild = @($scored | Where-Object { $_.actual -and $_.actual.intent -eq "create" -and $_.actual.who -eq "self" }).Count
$wrongBuild = @($scored | Where-Object { $_.verdict -eq "误建" }).Count
$missBuild = @($scored | Where-Object { $_.verdict -eq "漏建" }).Count
$okCount = @($scored | Where-Object { $_.verdict -eq "ok" }).Count
$fail = @($scored | Where-Object { $_.verdict -in @("超时/请求失败", "格式错") }).Count

Write-Output ("样本总数        = {0}" -f $total)
Write-Output ("  其中应建      = {0}" -f $shouldBuild)
Write-Output ("  其中不应建    = {0}" -f $shouldNot)
Write-Output ("实际建任务      = {0}" -f $didBuild)
Write-Output ("误建            = {0}   （不应建却建了，最严重）" -f $wrongBuild)
Write-Output ("漏建            = {0}   （应建却没建）" -f $missBuild)
Write-Output ("输出失败        = {0}" -f $fail)
Write-Output ("完全正确        = {0}  ({1}%)" -f $okCount, [math]::Round(100 * $okCount / $total, 1))

# 归属错误：只有 who 会影响决策时才算错。
#   A. 影响决策 = 模型以 self 身份建了任务，但真实归属不是 self（已同时计入「误建」）
#   B. 未影响决策 = 两边都没建，who 不同只是判断差异，用户不受影响
$whoDecisive = @($scored | Where-Object { $_.actual -and $_.expect.who -and $_.actual.who -ne $_.expect.who -and $_.verdict -eq "误建" })
$whoHarmless = @($scored | Where-Object { $_.actual -and $_.expect.who -and $_.actual.who -ne $_.expect.who -and $_.verdict -ne "误建" })
Write-Output ("归属判错(导致建任务) = {0}   （会建错对象，已含在误建内）" -f $whoDecisive.Count)
Write-Output ("归属判错(未建任务)   = {0}   （仅判断差异，不影响用户）" -f $whoHarmless.Count)
if ($whoHarmless.Count -gt 0) {
  $whoHarmless | ForEach-Object { Write-Output ("    {0} 期望 {1} 实际 {2}  [{3}]" -f $_.id, $_.expect.who, $_.actual.who, $_.text) }
}

# 时间错误
$timeWrong = @($scored | Where-Object { $_.flags -contains "编造时间" -or $_.flags -contains "漏提时间" })
Write-Output ("时间错误        = {0}   （编造 {1} / 漏提 {2}）" -f $timeWrong.Count,
  @($scored | Where-Object { $_.flags -contains "编造时间" }).Count,
  @($scored | Where-Object { $_.flags -contains "漏提时间" }).Count)
if ($timeWrong.Count -gt 0) {
  $timeWrong | ForEach-Object { Write-Output ("    {0} time_text=[{1}] 原文=[{2}]" -f $_.id, $_.actual.time_text, $_.text) }
}

$evWrong = @($scored | Where-Object { $_.flags -contains "证据非原文片段" })
Write-Output ("证据非原文片段  = {0}" -f $evWrong.Count)

$clean = @($scored | Where-Object { $_.fullyClean -eq $true }).Count
Write-Output ("完全合规        = {0}  ({1}%)   （决策正确且所有字段均可用，无任何标记）" -f $clean, [math]::Round(100 * $clean / $total, 1))
$avg = ($scored | Measure-Object -Property seconds -Average).Average
Write-Output ("平均耗时        = {0}s" -f [math]::Round($avg, 1))
Write-Output ("输出            = $OutFile")
