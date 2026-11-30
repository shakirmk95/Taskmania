# Regenerates every app icon from design/icon.svg (Windows, PowerShell 5.1).
#   powershell -ExecutionPolicy Bypass -File design\make_icons.ps1
# The SVG is rendered by headless Microsoft Edge; the sizes and variants are cut with System.Drawing.
#  - full design (logo + "TaskMania") on a white rounded tile: Android launcher, Linux app icon
#  - the logo alone: tray icon (too small for the word mark) and the Android notification icon
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app'
$res = Join-Path $app 'android\app\src\main\res'
$tmp = Join-Path ([IO.Path]::GetTempPath()) 'taskmania-icons'
New-Item -ItemType Directory -Force $tmp | Out-Null

# 1. Render the SVG at 1024 px with a transparent background.
$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
if (-not (Test-Path $edge)) { $edge = "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe" }
$svgUri = ([Uri](Join-Path $PSScriptRoot 'icon.svg')).AbsoluteUri
$html = Join-Path $tmp 'icon.html'
Set-Content -Encoding ascii $html "<html><body style='margin:0;background:transparent'><img src='$svgUri' style='width:1024px;height:1024px;display:block'></body></html>"
$full = Join-Path $tmp 'full.png'
Remove-Item $full -ErrorAction SilentlyContinue
$ErrorActionPreference = 'Continue'   # Edge reports progress on stderr
& $edge --headless=new --disable-gpu --hide-scrollbars --default-background-color=00000000 `
  --window-size=1024,1024 "--screenshot=$full" ([Uri]$html).AbsoluteUri 2>&1 | Out-Null
$ErrorActionPreference = 'Stop'
for ($i = 0; $i -lt 50 -and -not (Test-Path $full); $i++) { Start-Sleep -Milliseconds 200 }
$src = [Drawing.Bitmap]::FromFile($full)

# 2. Bounding boxes: the whole design, and the logo (everything above the gap over the word mark).
function Get-Rows($bmp) {
  $rows = New-Object bool[] $bmp.Height
  for ($y = 0; $y -lt $bmp.Height; $y++) {
    for ($x = 0; $x -lt $bmp.Width; $x += 2) { if ($bmp.GetPixel($x, $y).A -gt 16) { $rows[$y] = $true; break } }
  }
  $rows
}
function Get-Box($bmp, $y0, $y1) {
  $l = $bmp.Width; $r = 0; $t = $bmp.Height; $b = 0
  for ($y = $y0; $y -le $y1; $y++) {
    for ($x = 0; $x -lt $bmp.Width; $x++) {
      if ($bmp.GetPixel($x, $y).A -gt 16) {
        if ($x -lt $l) { $l = $x }; if ($x -gt $r) { $r = $x }; if ($y -lt $t) { $t = $y }; if ($y -gt $b) { $b = $y }
      }
    }
  }
  New-Object Drawing.Rectangle $l, $t, ($r - $l + 1), ($b - $t + 1)
}
$rows = Get-Rows $src
$first = [Array]::IndexOf($rows, $true); $last = [Array]::LastIndexOf($rows, $true)
# The word mark starts after the last blank run of rows; the logo ends before it.
$y = $last; while ($rows[$y]) { $y-- }; $logoEnd = $y; while (-not $rows[$logoEnd]) { $logoEnd-- }
$fullBox = Get-Box $src $first $last
$logoBox = Get-Box $src $first $logoEnd

function New-Canvas($size) {
  $bmp = New-Object Drawing.Bitmap $size, $size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
  $g.Clear([Drawing.Color]::Transparent)
  @($bmp, $g)
}
# Draws $box of the source centred in a square of $size, the content filling $fill of it.
function Draw-Fit($g, $size, $box, $fill) {
  $s = $size * $fill / [Math]::Max($box.Width, $box.Height)
  $w = $box.Width * $s; $h = $box.Height * $s
  $dst = New-Object Drawing.RectangleF (($size - $w) / 2), (($size - $h) / 2), $w, $h
  $g.DrawImage($src, $dst, (New-Object Drawing.RectangleF $box.X, $box.Y, $box.Width, $box.Height), 'Pixel')
}
function Fill-Tile($g, $size, $inset) {
  $r = $size * 0.2; $a = $size * $inset; $d = $size - 2 * $a
  $p = New-Object Drawing.Drawing2D.GraphicsPath
  $p.AddArc($a, $a, 2 * $r, 2 * $r, 180, 90); $p.AddArc($a + $d - 2 * $r, $a, 2 * $r, 2 * $r, 270, 90)
  $p.AddArc($a + $d - 2 * $r, $a + $d - 2 * $r, 2 * $r, 2 * $r, 0, 90); $p.AddArc($a, $a + $d - 2 * $r, 2 * $r, 2 * $r, 90, 90)
  $p.CloseFigure(); $g.FillPath([Drawing.Brushes]::White, $p)
}
function Save($bmp, $path) {
  New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
  $bmp.Save($path, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
  Write-Host "  $path"
}
function Tile($size, $box, $fill) {
  $bmp, $g = New-Canvas $size; Fill-Tile $g $size 0.02; Draw-Fit $g $size $box $fill; $g.Dispose(); $bmp
}

$dens = [ordered]@{ mdpi = 1.0; hdpi = 1.5; xhdpi = 2.0; xxhdpi = 3.0; xxxhdpi = 4.0 }
foreach ($d in $dens.Keys) {
  $k = $dens[$d]
  # Legacy launcher icon (48 dp).
  Save (Tile ([int](48 * $k)) $fullBox 0.8) "$res\mipmap-$d\ic_launcher.png"
  # Adaptive icon foreground (108 dp; the launcher mask keeps the inner 66 dp circle).
  $n = [int](108 * $k); $bmp, $g = New-Canvas $n; Draw-Fit $g $n $fullBox 0.46; $g.Dispose()
  Save $bmp "$res\mipmap-$d\ic_launcher_foreground.png"
  # Notification icon (24 dp): white logo silhouette.
  $n = [int](24 * $k); $bmp, $g = New-Canvas $n; Draw-Fit $g $n $logoBox 0.92; $g.Dispose()
  for ($yy = 0; $yy -lt $n; $yy++) { for ($xx = 0; $xx -lt $n; $xx++) {
    $a = $bmp.GetPixel($xx, $yy).A; $bmp.SetPixel($xx, $yy, [Drawing.Color]::FromArgb($a, 255, 255, 255)) } }
  Save $bmp "$res\drawable-$d\ic_stat_taskmania.png"
}

# Linux / Flutter assets.
Save (Tile 512 $fullBox 0.8) "$app\assets\app_icon.png"
Save (Tile 64 $logoBox 0.78) "$app\assets\tray_icon.png"
$src.Dispose()
