param([Parameter(Mandatory=$true)][string]$OutputPath)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$sizes = @(16,20,24,32,40,48,64,128,256)
$stream = [IO.MemoryStream]::new()
$writer = [IO.BinaryWriter]::new($stream)
$writer.Write([uint16]0)
$writer.Write([uint16]1)
$writer.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
$frames = [Collections.Generic.List[byte[]]]::new()
foreach ($n in $sizes) {
    $bitmap = [Drawing.Bitmap]::new($n,$n)
    $g = [Drawing.Graphics]::FromImage($bitmap)
    $g.SmoothingMode = 'AntiAlias'
    $g.PixelOffsetMode = 'HighQuality'
    $g.ScaleTransform(($n/64.0),($n/64.0))
    $bg = [Drawing.Drawing2D.GraphicsPath]::new()
    $bg.AddArc(1,1,26,26,180,90)
    $bg.AddArc(37,1,26,26,270,90)
    $bg.AddArc(37,37,26,26,0,90)
    $bg.AddArc(1,37,26,26,90,90)
    $bg.CloseFigure()
    $brush = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.Rectangle]::new(0,0,64,64),[Drawing.Color]::FromArgb(5,149,148),[Drawing.Color]::FromArgb(7,49,75),55.0)
    $g.FillPath($brush,$bg)
    $pen = [Drawing.Pen]::new([Drawing.Color]::White,4.2)
    $pen.StartCap = $pen.EndCap = 'Round'
    $g.DrawBezier($pen,28,31,30,28,34,28,36,31)
    $g.DrawLine($pen,7,27,10,28)
    $g.DrawLine($pen,54,28,57,27)
    $glint = [Drawing.Pen]::new([Drawing.Color]::FromArgb(122,246,223),2.7)
    $glint.StartCap = $glint.EndCap = 'Round'
    foreach ($x in 9,35) {
        $g.DrawEllipse($pen,$x,23,20,20)
        if ($n -ge 24) { $g.DrawArc($glint,($x+5),28,10,10,195,63) }
    }
    $data = [IO.MemoryStream]::new()
    $bitmap.Save($data,[Drawing.Imaging.ImageFormat]::Png)
    $frames.Add($data.ToArray())
    $writer.Write([byte]($n % 256))
    $writer.Write([byte]($n % 256))
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]32)
    $writer.Write([uint32]$data.Length)
    $writer.Write([uint32]$offset)
    $offset += $data.Length
    foreach ($obj in $data,$g,$bitmap,$pen,$glint,$brush,$bg) { $obj.Dispose() }
}
foreach ($frame in $frames) { $writer.Write($frame) }
[IO.File]::WriteAllBytes($OutputPath,$stream.ToArray())
$writer.Dispose()
