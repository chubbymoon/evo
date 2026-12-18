param(
  [string]$Target = "",
  [string]$Name = "",
  [switch]$Check,
  [switch]$RefreshSpec,
  [switch]$Force
)

# 在目标项目里建 过程\记忆\ 目录与基础文件，并从模板初始化 MEMORY.md / 索引.md。
# 幂等：已存在的文件不动（除非 -Force，会覆盖内容、不可恢复）。
# 只读本脚本所在目录的 模板\，不碰项目里的任何其它文件。
#
# -Check       只检查闸门与规范版本，不建、不改任何文件
# -RefreshSpec 只把 规范.md 刷新成套件最新版（不碰 MEMORY.md / 索引.md）

$ErrorActionPreference = 'Stop'

$LIMIT_LINES = 80
$LIMIT_BYTES = 6144

if (-not $Target) { $Target = (Get-Location).Path }
if (-not (Test-Path -LiteralPath $Target)) { Write-Output "ERR target not found: $Target"; exit 1 }
if (-not $Name) { $Name = Split-Path $Target -Leaf }

$tplDir  = Join-Path $PSScriptRoot "模板"
$specSrc = Join-Path $PSScriptRoot "规范.md"
$memDir  = Join-Path $Target "过程\记忆"
$memFile = Join-Path $memDir "MEMORY.md"
$idxFile = Join-Path $memDir "索引.md"
$specDst = Join-Path $memDir "规范.md"

# ---------- 只刷新规范 ----------
if ($RefreshSpec) {
  if (-not (Test-Path -LiteralPath $specSrc)) { Write-Output "ERR 套件缺 规范.md: $specSrc"; exit 1 }
  if (-not (Test-Path -LiteralPath $memDir))  { Write-Output "ERR 记忆库不存在，先跑一次初始化: $memDir"; exit 2 }
  Copy-Item -LiteralPath $specSrc -Destination $specDst -Force
  Write-Output "REFRESH $specDst"
  exit 0
}

# ---------- 只检查 ----------
if ($Check) {
  Write-Output "=== 闸门检查 ==="
  Write-Output "记忆库 : $memDir"
  if (-not (Test-Path -LiteralPath $memDir)) { Write-Output "ERR 记忆库不存在（先跑一次初始化）"; exit 2 }

  $bad = 0
  $drift = 0

  if (-not (Test-Path -LiteralPath $memFile)) {
    Write-Output "ERR 缺 MEMORY.md"
    exit 1
  }
  $all   = [System.IO.File]::ReadAllLines($memFile, [System.Text.Encoding]::UTF8)
  $lines = $all.Length
  $bytes = (Get-Item -LiteralPath $memFile).Length

  $ls = if ($lines -le $LIMIT_LINES) { 'OK' } else { '超限' }
  $bs = if ($bytes -le $LIMIT_BYTES) { 'OK' } else { '超限' }
  Write-Output ("MEMORY.md : {0} 行 / {1} 字节（上限 {2} 行 / {3} 字节）行={4} 字节={5}" -f $lines, $bytes, $LIMIT_LINES, $LIMIT_BYTES, $ls, $bs)

  if ($lines -gt $LIMIT_LINES) {
    Write-Output ("  超出 {0} 行 → 细节下沉到 条目\, MEMORY.md 只留一行摘要 + 指针" -f ($lines - $LIMIT_LINES))
    $bad = 1
  }
  if ($bytes -gt $LIMIT_BYTES) {
    Write-Output ("  超出 {0} 字节 → 同上" -f ($bytes - $LIMIT_BYTES))
    $bad = 1
  }

  # 最长小节（超限时指出该动哪一节）
  $sections = @()
  $curName = $null
  $curLines = 0
  foreach ($ln in $all) {
    if ($ln -match '^##\s+(.+?)\s*$') {
      if ($curName) { $sections += [pscustomobject]@{ Name = $curName; Lines = $curLines } }
      $curName = $Matches[1]
      $curLines = 0
    }
    elseif ($curName) { $curLines++ }
  }
  if ($curName) { $sections += [pscustomobject]@{ Name = $curName; Lines = $curLines } }
  if ($sections.Count -gt 0) {
    $top = $sections | Sort-Object Lines -Descending | Select-Object -First 1
    Write-Output ("最大一节 : {0}（{1} 行）" -f $top.Name, $top.Lines)
  }

  # 索引
  if (Test-Path -LiteralPath $idxFile) { Write-Output "索引.md   : 存在" }
  else { Write-Output "WARN 缺 索引.md" }

  # 规范漂移
  if (-not (Test-Path -LiteralPath $specDst)) {
    Write-Output "WARN 缺 规范.md → 跑 -RefreshSpec"
    $drift = 1
  }
  elseif (-not (Test-Path -LiteralPath $specSrc)) {
    Write-Output "WARN 套件缺 规范.md，无法比对版本"
  }
  else {
    $h1 = (Get-FileHash -LiteralPath $specSrc -Algorithm SHA256).Hash
    $h2 = (Get-FileHash -LiteralPath $specDst -Algorithm SHA256).Hash
    if ($h1 -eq $h2) { Write-Output "规范.md   : 与套件一致" }
    else {
      Write-Output "WARN 规范.md 与套件不一致（已过期）→ 跑 -RefreshSpec"
      $drift = 1
    }
  }

  Write-Output ""
  if ($bad -or $drift) {
    Write-Output "结论：有问题（闸门超限=$(if ($bad) {'是'} else {'否'}) / 规范漂移=$(if ($drift) {'是'} else {'否'})）"
    exit 1
  }
  Write-Output "结论：通过"
  exit 0
}

# ---------- 建库 ----------
if (-not (Test-Path -LiteralPath $tplDir)) { Write-Output "ERR template dir not found: $tplDir"; exit 1 }
if ($Force) { Write-Output "WARN -Force 会覆盖 MEMORY.md / 索引.md 的现有内容，不可恢复" }

$itemDir = Join-Path $memDir "条目"
$archDir = Join-Path $memDir "归档"
$today   = (Get-Date).ToString("yyyy-MM-dd")
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

foreach ($d in @($memDir, $itemDir, $archDir)) {
  if (-not (Test-Path -LiteralPath $d)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    Write-Output "MKDIR $d"
  }
}

# 规范.md：从套件根拷一份
if ((Test-Path -LiteralPath $specSrc) -and (-not (Test-Path -LiteralPath $specDst) -or $Force)) {
  Copy-Item -LiteralPath $specSrc -Destination $specDst -Force
  Write-Output "WRITE $specDst"
}

$pairs = @(
  @{ Tpl = "MEMORY.md"; Dst = $memFile },
  @{ Tpl = "索引.md";   Dst = $idxFile }
)

foreach ($p in $pairs) {
  $src = Join-Path $tplDir $p.Tpl
  if (-not (Test-Path -LiteralPath $src)) { Write-Output "ERR missing template: $src"; exit 1 }
  if ((Test-Path -LiteralPath $p.Dst) -and -not $Force) {
    Write-Output "SKIP  $($p.Dst) (exists)"
    continue
  }
  $t = [System.IO.File]::ReadAllText($src, [System.Text.Encoding]::UTF8)
  $t = $t.Replace('{{项目名}}', $Name).Replace('{{日期}}', $today)
  # 删掉未填的示例行（任何还带双花括号的行）
  $t = ($t -split "`r?`n" | Where-Object { $_ -notmatch '\{\{' }) -join "`r`n"
  [System.IO.File]::WriteAllText($p.Dst, $t, $utf8NoBom)
  Write-Output "WRITE $($p.Dst)"
}

Write-Output ""
Write-Output "DONE 记忆库就绪：$memDir"
Write-Output "     下一步：填 MEMORY.md 的红线/习惯/坑，索引按需补行。"
Write-Output "     自检：.\初始化.ps1 -Target `"$Target`" -Check"
exit 0
