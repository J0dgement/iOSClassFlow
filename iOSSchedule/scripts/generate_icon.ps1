Add-Type -AssemblyName System.Drawing

$outPath = Join-Path $PSScriptRoot '..\ClassFlow\Assets.xcassets\AppIcon.appiconset\AppIcon.png'
$size = 1024
$bmp = New-Object System.Drawing.Bitmap($size, $size)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

# Background gradient (vibrant iOS sky-blue to indigo)
$rect = New-Object System.Drawing.Rectangle(0, 0, $size, $size)
$bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    $rect,
    [System.Drawing.Color]::FromArgb(255, 34, 132, 250),
    [System.Drawing.Color]::FromArgb(255, 88, 72, 232),
    45.0
)
$g.FillRectangle($bgBrush, $rect)

function Add-RoundedRectPath($x, $y, $w, $h, $r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

# Frosted card base
$cardPath = Add-RoundedRectPath 172 192 680 656 120
$cardBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(245, 255, 255, 255))
$g.FillPath($cardBrush, $cardPath)

# Calendar top header bar
$headerPath = Add-RoundedRectPath 172 192 680 156 120
$headerBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 234, 242, 255))
$g.FillPath($headerBrush, $headerPath)
$g.FillRectangle($headerBrush, 172, 276, 680, 72)

# Two top calendar rings
$ringBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 255, 255, 255))
$ringPath1 = Add-RoundedRectPath 320 132 68 128 34
$ringPath2 = Add-RoundedRectPath 636 132 68 128 34
$g.FillPath($ringBrush, $ringPath1)
$g.FillPath($ringBrush, $ringPath2)

# Timetable colored blocks (3 columns x 2 rows)
$blocks = @(
    @{ x=232; y=400; w=170; h=180; c=[System.Drawing.Color]::FromArgb(255, 59, 130, 246) },
    @{ x=427; y=400; w=170; h=110; c=[System.Drawing.Color]::FromArgb(255, 16, 185, 129) },
    @{ x=622; y=400; w=170; h=240; c=[System.Drawing.Color]::FromArgb(255, 139, 92, 246) },
    @{ x=232; y=604; w=170; h=180; c=[System.Drawing.Color]::FromArgb(255, 245, 158, 11) },
    @{ x=427; y=534; w=170; h=250; c=[System.Drawing.Color]::FromArgb(255, 236, 72, 153) },
    @{ x=622; y=664; w=170; h=120; c=[System.Drawing.Color]::FromArgb(255, 14, 165, 233) }
)

foreach ($b in $blocks) {
    $bp = Add-RoundedRectPath $b.x $b.y $b.w $b.h 32
    $bb = New-Object System.Drawing.SolidBrush($b.c)
    $g.FillPath($bb, $bp)
    $bb.Dispose()
    $bp.Dispose()
}

$outFull = [System.IO.Path]::GetFullPath($outPath)
$bmp.Save($outFull, [System.Drawing.Imaging.ImageFormat]::Png)

$g.Dispose()
$bmp.Dispose()
Write-Output "Generated icon at: $outFull"
