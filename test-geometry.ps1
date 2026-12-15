param([string]$Worker = "$PSScriptRoot\dist\Eyewear.Geometry.exe")
$ErrorActionPreference = 'Stop'
function Invoke-Geometry([string]$Data) {
    $path = [IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($path,$Data,[Text.Encoding]::GetEncoding(936))
        $proc = Start-Process -FilePath $Worker -ArgumentList ('"'+$path+'"') -Wait -PassThru
        if($proc.ExitCode -ne 0) { throw "Worker exit code $($proc.ExitCode)" }
        [IO.File]::ReadAllLines("$path.out")
    } finally {
        [IO.File]::Delete($path)
        [IO.File]::Delete("$path.out")
    }
}

# YT selection must pass validation before surface parameters are available.
$check="YT`n0`nCHECK`n0 0`nP`n"
$flat="110 65`n270 65`n270 15`n202 15`n190 32`n178 15`n110 15`n110 65"
$box=@(Invoke-Geometry ($check+$flat))
if($box[0] -ne 'OK 0' -or $box[1] -ne '160.0 50.0'){throw 'YT selection dimensions'}
if((Invoke-Geometry ($check+"0 0`n5 0`n5 5")) -notlike 'GAP *'){throw 'YT accepted open path'}
if((Invoke-Geometry ($check+"0 0`n5 5`n0 5`n5 0`n0 0")) -notlike 'CROSS *'){throw 'YT accepted crossing'}
function Test-Shield([double]$ry,[double]$angle) {
    $spec="$ry $angle`nP`n"
    $rolled=@(Invoke-Geometry ("YT`n90`nC`n"+$spec+$flat))
    if($rolled[0] -ne 'OK 0'){throw "YT C: $($rolled[0])"}
    $meta=$rolled[1].Split(' ')
    $count=[int]$meta[0]
    if($count -lt 8 -or $count+2 -ne $rolled.Count -or [double]$meta[5] -lt 80){throw 'YT C sampling or clearance'}
    # Known upper-left corner: two central arc lengths, then rigid tilt about the pole.
    $t=$angle*[math]::PI/180
    $y=25.0
    $h=90.0
    if($ry -gt 0){$y=$ry*[math]::Sin(25/$ry); $h-=$ry*(1-[math]::Cos(25/$ry))}
    $x=190-$h*[math]::Sin(80/90)
    $v=40+$y*[math]::Cos($t)+(90-$h*[math]::Cos(80/90))*[math]::Sin($t)
    $corner=$rolled[2].Split(' ')
    if([math]::Abs([double]$corner[2]-$x) -gt 1e-6 -or [math]::Abs([double]$corner[3]-$v) -gt 1e-6){throw 'YT wrong projection origin or tilt'}
    foreach($kind in 'B','A') {
        $k=if($kind -eq 'B'){0}else{2}
        $path=for($i=0;$i -le $count;$i++){
            $p=$rolled[2+($i%$count)].Split(' ')
            $p[$k]+' '+$p[$k+1]
        }
        $out=@(Invoke-Geometry ("YT`n90`n$kind`n"+$spec+($path -join "`n")))
        if($out[0] -ne 'OK 0'){throw "YT $kind $ry $angle : $($out[0])"}
        # Conversion can subdivide chords further. Compare all original vertices in order.
        $j=2
        for($i=2;$i -lt $rolled.Count;$i++) {
            $expected=$rolled[$i].Split(' ')
            do {
                if($j -ge $out.Count){throw "YT $kind $ry $angle : vertex $i not recovered"}
                $actual=$out[$j].Split(' ')
                $j++
            } while([math]::Abs([double]$actual[$k]-[double]$expected[$k]) -gt 1e-6 -or [math]::Abs([double]$actual[$k+1]-[double]$expected[$k+1]) -gt 1e-6)
            foreach($axis in 0..3) {
                if([math]::Abs([double]$actual[$axis]-[double]$expected[$axis]) -gt 0.005){throw "YT $kind $ry $angle : vertex $i mismatch"}
            }
        }
    }
    Write-Output "YT: Ry $ry, tilt $angle, $count vertices; A/B/C agree within 0.005 mm."
}
Test-Shield 0 8
Test-Shield 90 -12
Test-Shield 180 8
Test-Shield 180 0

# Forward-project a known asymmetric 52 x 36 mm outline, independently of the worker.
function Test-Reverse([double]$bend,[double]$face,[double]$tilt,[double]$shift) {
    $r=523.0/$bend
    $f=$face*[math]::PI/180
    $t=$tilt*[math]::PI/180
    $cf=[math]::Cos($f)
    $sf=[math]::Sin($f)
    $ct=[math]::Cos($t)
    $st=[math]::Sin($t)
    $format=[Globalization.CultureInfo]::InvariantCulture
    $params="$face $tilt"
    if($shift -ne 0){$params+=' 140 -70'}
    $request=[Text.StringBuilder]::new()
    [void]$request.AppendLine('NX').AppendLine($r.ToString('R',$format)).AppendLine($params).AppendLine('P')
    $original=@()
    $right=[double]::NegativeInfinity
    for($i=0;$i -lt 720;$i++) {
        $a=$i*[math]::PI/360
        $x=26*[math]::Cos($a)
        $y=18*[math]::Sin($a)
        if($y -lt 0){$y*=1-0.28*[math]::Pow($x/26,2)}
        $original+=,@($x,$y)
        $x+=$shift
        $z=[math]::Sqrt($r*$r-$x*$x-$y*$y)-$r
        $px=140+$x*$cf+($y*$st+$z*$ct)*$sf
        $py=-70+$y*$ct-$z*$st
        $right=[math]::Max($right,$px)
        $pair=$px.ToString('R',$format)+' '+$py.ToString('R',$format)
        if($i -eq 0){$first=$pair}
        [void]$request.AppendLine($pair)
    }
    [void]$request.AppendLine($first)
    $result=@(Invoke-Geometry ($request.ToString()))
    if($result[0] -ne 'OK 0'){throw "NX failed: $($result[0])"}
    $meta=$result[1].Split(' ')
    if([int]$meta[0] -ne $original.Count -or $result.Count -ne 722 -or
        [math]::Abs([double]$meta[1]-52) -gt 1e-5 -or [math]::Abs([double]$meta[2]-36) -gt 1e-5 -or
        [math]::Abs([double]$meta[3]-26-$right-20) -gt 1e-5){throw "NX dimensions or placement: $($result[1])"}
    $maxError=0.0
    for($i=0;$i -lt $original.Count;$i++) {
        $xy=$result[$i+2].Split(' ')
        $dx=[double]$xy[0]-$original[$i][0]
        $dy=[double]$xy[1]-$original[$i][1]
        $maxError=[math]::Max($maxError,[math]::Sqrt($dx*$dx+$dy*$dy))
    }
    if($maxError -gt 1e-5){throw "NX outline mismatch: $maxError mm"}
    Write-Output "NX: $bend D, face $face, tilt $tilt, decenter $shift mm; 52 x 36, max vertex error $maxError mm"
}
Test-Reverse 6 0 0 0
Test-Reverse 6 12 8 0
Test-Reverse 6 -12 8 0
Test-Reverse 8 15 -10 4
if((Invoke-Geometry "NX`n30`n0 0`nP`n0 0`n80 0`n80 20`n0 20`n0 0") -notlike 'RADIUS *'){throw 'NX accepted impossible width'}
if((Invoke-Geometry "NX`n90`n0 0`nP`n0 0`n5 0`n5 5") -notlike 'GAP *'){throw 'NX accepted open outline'}
if((Invoke-Geometry "NX`n90`n0 0`nP`n0 0`n5 0`n5 5`n0 0`nP`n10 0`n15 0`n15 5`n10 0") -ne 'MULTI'){throw 'NX accepted two lenses'}

# Two reversed fragments, a 0.08 mm gap, a hole and an island inside the hole.
$boundary = @'
P
0 0
5 -1
10 0
P
0 10
10 10
P
10 10
10 0.08
P
0 0
0 10
P
2 2
8 2
8 8
2 8
2 2
P
4 4
6 4
6 6
4 6
4 4
'@
$fill = @(Invoke-Geometry "TC`n0.1`n$boundary")
if ($fill[0] -ne 'OK 1' -or ($fill -match '^H$').Count -ne 2 -or ($fill -match '^P ').Count -ne 3) {throw 'Incorrect fill topology'}
if ((Invoke-Geometry "TC`n0.05`n$boundary") -notlike 'GAP *') {throw 'Oversize gap accepted'}
if ((Invoke-Geometry "TC`n0.1`n$boundary`nP`n0 0`n-1 -1") -notlike 'BRANCH *') {throw 'Branch accepted'}
if ((Invoke-Geometry "TC`n0`nP`n0 0`n2 2`n2 0`n0 2`n0 0") -notlike 'CROSS *') {throw 'Crossing accepted'}
Write-Output 'TC: one bridge, hole and island; oversized gap, branch and crossing rejected.'

function Test-Outline([string]$Face,[string]$Text) {
    $strokes = @(Invoke-Geometry "ZX`n0.001`n-10 5 60 12 0.45 0 0`n$Face`n$Text")
    $lines = ($strokes -match '^L ').Count
    $arcs = ($strokes -match '^A ').Count
    if ($strokes[0] -ne 'OK 0' -or !$lines -or !$arcs -or ($lines+$arcs+1) -ne $strokes.Count) {throw "Unexpected ZX output: $($strokes[0])"}
    $ends = @{}
    foreach ($s in $strokes[1..($strokes.Count-1)]) {
        $v = $s.Split(' ')
        if ($v[0] -eq 'A') {
            $r1 = [math]::Sqrt([math]::Pow(([double]$v[3]-[double]$v[1]),2)+[math]::Pow(([double]$v[4]-[double]$v[2]),2))
            $r2 = [math]::Sqrt([math]::Pow(([double]$v[5]-[double]$v[1]),2)+[math]::Pow(([double]$v[6]-[double]$v[2]),2))
            if ($r1 -le 0 -or [math]::Abs($r1-$r2) -gt 1e-7) {throw 'Invalid arc radius'}
        }
        $ends[($v[-4]+' '+$v[-3])]++
        $ends[($v[-2]+' '+$v[-1])]++
    }
    foreach ($degree in $ends.Values) {if ($degree % 2) {throw 'Unclosed glyph contour'}}
    Write-Output "ZX ($Face): $lines lines, $arcs arcs; closed glyph contours."
}
Test-Outline 'Arial' 'AB08'
Test-Outline 'Arial' 'AB\P08'
# CAD provides positioned runs for MTEXT. The worker must not scale them into one box.
$header="ZX`n0.001`n"
$upper="-10 35 60 12 0.45 0 0`nArial`nAB08"
$lower="7 -12 24 8 -0.15 1 0`nArial`nB80"
$one=@(Invoke-Geometry ($header+$upper))
$two=@(Invoke-Geometry ($header+$lower))
$both=@(Invoke-Geometry ($header+$upper+"`n"+$lower))
if($one.Count -lt 2 -or $two.Count -lt 2 -or $both[0] -ne 'OK 0' -or
   ($both -join "`n") -ne (($one+$two[1..($two.Count-1)]) -join "`n")) {throw 'ZX positioned runs changed during batch conversion'}
Write-Output 'ZX: two positioned text runs match separate conversions at 0.001 mm.'
if (Test-Path "$env:WINDIR\Fonts\msyh.ttc") {
    Test-Outline 'Microsoft YaHei' ([string][char]0x773c+[char]0x955c+'08')
}
