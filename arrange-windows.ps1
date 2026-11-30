<#
  arrange-windows.ps1
  ------------------------------------------------------------------
  作用：把多个微信（或其他程序）的多开窗口摆到屏幕上，看着整齐、能一眼数清
  调用：通常由 wechat-multi.bat 自动调用，也可手动运行：
        powershell -ExecutionPolicy Bypass -File arrange-windows.ps1 -ProcessName Weixin -Columns 2
  注意：本文件必须保存为 UTF-8 with BOM，否则 PowerShell 5.1 读中文会出错
  ------------------------------------------------------------------
  设计说明（重要）：
    微信 4.x 的登录框尺寸固定（实测约 296x388），用 MoveWindow 缩放会被
    客户端自己还原，所以本脚本【只改位置、不改尺寸】。
  ------------------------------------------------------------------
  排列规则（三级策略，按顺序生效）：
    1) 能整齐放下：整组以屏幕中线为轴左右对称、整体居中，窗口之间留 Gap 缝隙
       2 个 → 中线左右各一个；3 个 → 中间一个两边各一个
    2) 严格放不下、但挤一挤仍在屏幕内：按网格排，行距自动压缩
       （压缩后每行窗口至少露出 MinVisible 比例的高度，比如露 55%）
       当前屏幕 1366x728 + 296x388 窗口时，这一档的容量正好是 8 个（4 列 x 2 行）
       （容量不是写死的：屏幕尺寸取系统实际可用区，窗口尺寸每次实测，
         所以换显示器 / 改分辨率 / 改缩放比例，重跑一次就会自动重算）
    3) 超过容量：多出来的窗口【错位叠放】在屏幕正中，每个右下偏移 CascadeStep 像素，
       形成一叠"卡片"，一眼就能看出还有几个没排进去
  ------------------------------------------------------------------
  可调参数（改默认值即可）：
    -ProcessName   进程名，不带 .exe。微信 4.x 是 Weixin，微信 3.x 是 WeChat
    -Columns       每行至少放几个窗口（下限）。按这个数排会上下压住时，脚本会自动加大
    -Gap           窗口之间的间距（像素），默认 32。想更紧凑 16，更透气 48
    -MinVisible    网格压缩后，每个窗口至少露出多少比例的高度（0~1，默认 0.55）
                    调大 = 宁可少排几个也不压住；调小 = 能塞更多行
    -CascadeStep   超出容量后错位叠放的偏移量（像素），默认 40。太小看不出层次
    -WaitSec       最多等几秒让窗口出现（窗口没画出来就干等，别设太大）
    -MaxWindows    最多排列几个窗口。0=不限制
    -Margin        整组窗口离屏幕边缘的最小安全距离（像素）
#>
param(
    [string]$ProcessName = 'Weixin',
    [int]$Columns        = 2,
    [int]$Gap            = 32,
    [double]$MinVisible  = 0.55,
    [int]$CascadeStep    = 40,
    [int]$WaitSec        = 12,
    [int]$MaxWindows     = 0,
    [int]$Margin         = 8
)

# ---------------- Win32 接口声明 ----------------
# GetWindowRect     : 取窗口当前绝对坐标和尺寸（用来知道它自己多大）
# MoveWindow        : 只用来改位置，宽高传它自己的原尺寸
# ShowWindow        : 9 = SW_RESTORE，把最小化的窗口先恢复出来
# SetProcessDPIAware: 声明 DPI 感知，否则 125%/150% 缩放下坐标会偏一圈
Add-Type -Namespace Win32 -Name Layout -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
[DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
public struct RECT { public int Left, Top, Right, Bottom; }
'@
[void][Win32.Layout]::SetProcessDPIAware()
Add-Type -AssemblyName System.Windows.Forms

# 取所有“带主窗口”的进程，按启动时间排序：先开的排前面，顺序稳定不乱跳
function Get-VisibleWindows {
    param([string]$Name)
    $take = if ($MaxWindows -gt 0) { $MaxWindows } else { 9999 }
    @(Get-Process -Name $Name -ErrorAction SilentlyContinue |
        Where-Object { $_.MainWindowHandle -ne 0 } |
        Sort-Object StartTime |
        Select-Object -First $take)
}

# 把窗口挪到 (x,y)，宽高用它的原尺寸；顺手把最小化的先恢复、并限制不跑出屏幕
# -Raise 为真时把它抬到最前。
#   注意：普通窗口各自是独立进程，直接 SetWindowPos(HWND_TOP) 抢不过别的进程窗口
#   （实测被网格窗口盖住，看着像只有一个），所以走 HWND_TOPMOST(-1) → HWND_NOTOPMOST(-2)
#   这一招：先临时置顶再退回普通层，落点仍在最前，且 SWP_NOACTIVATE 不会抢焦点。
function Move-To($handle, $x, $y, $w, $h, $area, [switch]$Raise) {
    if ($x -lt $area.X) { $x = $area.X }
    if ($y -lt $area.Y) { $y = $area.Y }
    if ($x + $w -gt $area.X + $area.Width)  { $x = $area.X + $area.Width  - $w }
    if ($y + $h -gt $area.Y + $area.Height) { $y = $area.Y + $area.Height - $h }
    [void][Win32.Layout]::ShowWindow($handle, 9)
    [void][Win32.Layout]::MoveWindow($handle, $x, $y, $w, $h, $true)
    if ($Raise) {
        # 0x0013 = SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE
        [void][Win32.Layout]::SetWindowPos($handle, [IntPtr](-1), 0, 0, 0, 0, 0x0013)
        [void][Win32.Layout]::SetWindowPos($handle, [IntPtr](-2), 0, 0, 0, 0, 0x0013)
    }
}

# ---------------- 等窗口出来 ----------------
# 刚 start 的窗口要一两秒才画出登录框；每 0.8 秒查一次，
# 数量连续两次不变就认为稳定，最多等到 WaitSec 秒
$deadline = (Get-Date).AddSeconds($WaitSec)
$last = -1
while ((Get-Date) -lt $deadline) {
    $now = @(Get-VisibleWindows -Name $ProcessName).Count
    if ($now -gt 0 -and $now -eq $last) { break }
    $last = $now
    Start-Sleep -Milliseconds 800
}

$wins = Get-VisibleWindows -Name $ProcessName
$n = $wins.Count
if ($n -eq 0) {
    Write-Output "  没有找到 $ProcessName 的可见窗口，跳过排列。"
    exit 0
}

# ---------------- 测出每个窗口自己的尺寸 ----------------
$rects = @()
foreach ($w in $wins) {
    $r = New-Object Win32.Layout+RECT
    [void][Win32.Layout]::GetWindowRect($w.MainWindowHandle, [ref]$r)
    $rects += [pscustomobject]@{
        Handle = $w.MainWindowHandle
        W      = $r.Right - $r.Left
        H      = $r.Bottom - $r.Top
    }
}

# 取最大宽高做统一格子，避免窗口大小不一时算错
$natW = ($rects | Measure-Object -Property W -Maximum).Maximum
$natH = ($rects | Measure-Object -Property H -Maximum).Maximum

$area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea   # 已扣掉任务栏
if ($Columns -lt 1) { $Columns = 1 }
if ($Gap -lt 0) { $Gap = 0 }
if ($CascadeStep -lt 1) { $CascadeStep = 1 }

# 一组窗口横着排 c 个、竖着排 r 行，需要的总宽高（含窗口之间的 Gap）
$needW = { param($c) $c * $natW + [math]::Max(0, $c - 1) * $Gap }
$needH = { param($r) $r * $natH + [math]::Max(0, $r - 1) * $Gap }

$screenW = $area.Width  - 2 * $Margin
$screenH = $area.Height - 2 * $Margin

# ---------------- 本屏容量（不管这次开几个，都先算出来） ----------------
# 每行最多几个：受屏幕宽度限制（和这次开几个无关，纯按屏幕算）
# 推导：c 个窗口需要 c*natW + (c-1)*Gap <= screenW，反解 c 取整
$maxCols = [math]::Max(1, [int][math]::Floor(($screenW + $Gap) / ($natW + $Gap)))

# 最多几行：受屏幕高度限制，但允许压住一部分，只要每行还露出 MinVisible 比例
# 行间最少要错开 natH * MinVisible，否则等于整个压没了
$minStepY = [int][math]::Round($natH * $MinVisible)
$maxRows = 1
if ($minStepY -gt 0) { $maxRows = [int][math]::Floor(($screenH - $natH) / $minStepY) + 1 }
if ($maxRows -lt 1) { $maxRows = 1 }
$capacity = [math]::Max(1, $maxCols * $maxRows)

# ---------------- 第一级：能不能整齐放下（不重叠） ----------------
$cols = $null
for ($c = [math]::Min($Columns, [math]::Min($n, $maxCols)); $c -le [math]::Min($n, $maxCols); $c++) {
    $rr = [int][math]::Ceiling($n / $c)
    if ((& $needW $c) -le $screenW -and (& $needH $rr) -le $screenH) { $cols = $c; break }
}

$overflow = 0
if (-not $cols) {
    # ---------------- 第二级：挤一挤（允许行间重叠） ----------------
    $gridN = [math]::Min($n, $capacity)           # 排进网格的个数
    $overflow = $n - $gridN                       # 剩下的错位叠放

    # 列数：优先满足 Columns，但不超过宽度上限，也不超过实际要排的个数
    $cols = [int][math]::Ceiling($gridN / $maxRows)
    if ($cols -lt $Columns) { $cols = $Columns }
    if ($cols -gt $maxCols) { $cols = $maxCols }
    $cols = [math]::Max(1, [math]::Min($cols, $gridN))
} else {
    $gridN = $n
}

$rows = [int][math]::Ceiling($gridN / $cols)

# ---------------- 计算行距 / 列距 ----------------
# 先按“窗口高 + 间距”的宽松值；如果总高超过屏幕，就把行距压到刚好放下，
# 压缩后每行露出的高度不会小于 natH * 0.4（再压就认不出是几个窗口了）
$stepX = $natW + $Gap
$stepY = $natH + $Gap
if ($rows -gt 1) {
    $maxStepY = [int][math]::Floor(($area.Height - 2 * $Margin - $natH) / ($rows - 1))
    if ($stepY -gt $maxStepY) { $stepY = [math]::Max($maxStepY, [int]($natH * 0.4)) }
}
if ($cols -gt 1) {
    $maxStepX = [int][math]::Floor(($area.Width - 2 * $Margin - $natW) / ($cols - 1))
    if ($stepX -gt $maxStepX) { $stepX = [math]::Max($maxStepX, [int]($natW * 0.4)) }
}

# 整组居中：用总宽高反推左上角
$groupW = $natW + $stepX * ($cols - 1)
$groupH = $natH + $stepY * ($rows - 1)
$startX = $area.X + [math]::Round(($area.Width  - $groupW) / 2)
$startY = $area.Y + [math]::Round(($area.Height - $groupH) / 2)
if ($startX -lt $area.X + $Margin) { $startX = $area.X + $Margin }
if ($startY -lt $area.Y + $Margin) { $startY = $area.Y + $Margin }

# ---------------- 摆放网格 ----------------
$i = 0
for ($r = 0; $r -lt $rows; $r++) {
    $inRow = [math]::Min($cols, $gridN - $r * $cols)      # 最后一行可能不满
    $rowW  = $natW + $stepX * ($inRow - 1)
    $rowX  = $area.X + [math]::Round(($area.Width - $rowW) / 2)   # 每行各自居中
    if ($rowX -lt $area.X + $Margin) { $rowX = $area.X + $Margin }

    $y = $startY + $r * $stepY
    for ($c = 0; $c -lt $inRow; $c++) {
        $x = $rowX + $c * $stepX
        Move-To $rects[$i].Handle $x $y $rects[$i].W $rects[$i].H $area
        $i++
    }
}

# ---------------- 第三级：超出容量的窗口错位叠放 ----------------
# 从屏幕正中起，每个往右下错开 step 像素，形成一条“阶梯”，
# 这样每个窗口都会露出自己的左/上边缘，一眼能看出还剩几个没排进去。
# 超出很多时自动收窄 step，保证整条阶梯都落在屏幕内、不跑出去。
if ($overflow -gt 0) {
    $step = $CascadeStep
    if ($overflow -gt 1) {
        $spanX = $area.Width  - 2 * $Margin - $natW
        $spanY = $area.Height - 2 * $Margin - $natH
        $step = [math]::Min($step, [int][math]::Floor($spanX / ($overflow - 1)))
        $step = [math]::Min($step, [int][math]::Floor($spanY / ($overflow - 1)))
    }
    if ($step -lt 6) { $step = 6 }        # 再小就完全看不出错位了

    $baseX = $area.X + [int](($area.Width  - $natW) / 2)
    $baseY = $area.Y + [int](($area.Height - $natH) / 2)
    for ($k = 0; $k -lt $overflow; $k++) {
        # 逐个抬高到最前：这样第 1 个在最底下往左上露出，最后 1 个在最上面，
        # 形成“一叠卡片”的效果，而不是互相盖死
        Move-To $rects[$i].Handle ($baseX + $k * $step) ($baseY + $k * $step) $rects[$i].W $rects[$i].H $area -Raise
        $i++
    }
}

$msg = "  已排列 $i 个窗口：$gridN 个进网格（$rows 行 x 每行最多 $cols 个，间距 ${Gap}px）"
if ($overflow -gt 0) { $msg += "，另外 $overflow 个超出屏幕容量，已在屏幕中央错位叠放（步进 ${CascadeStep}px）" }
$msg += "。本屏容量 $capacity 个（$maxCols 列 x $maxRows 行）"
$msg += "，可用区 $($area.Width)x$($area.Height)，单个窗口 $($natW)x$($natH)"
Write-Output $msg
Write-Output "  以上全部按当前屏幕实测尺寸计算：换显示器、改分辨率、改缩放后重跑本脚本会自动重新算。"