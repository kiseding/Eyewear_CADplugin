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

# MK: same front view, 1 mm insertion versus a flush rim. Keep the test
# independent of the number and ordering of paths returned by WPF.
function Test-Brow {
    $left="P`n-59 0`n-52 14`n-34 21`n-16 14`n-9 0`n-16 -14`n-34 -21`n-52 -14`n-59 0"
    $right="P`n9 0`n16 14`n34 21`n52 14`n59 0`n52 -14`n34 -21`n16 -14`n9 0"
    $lo="P`n-60 0`n-53 15`n-34 22`n-15 15`n-8 0`n-15 -15`n-34 -22`n-53 -15`n-60 0"
    $ro="P`n8 0`n15 15`n34 22`n53 15`n60 0`n53 -15`n34 -22`n15 -15`n8 0"
    $crest="P`n-59 0`n-68 4`n-68 16`n-34 26`n-8 15`n8 15`n34 26`n68 16`n68 4`n59 0"
    $bridge="P`n9 0`n5 6`n-5 6`n-9 0"
    $full="$left`n$lo`n$right`n$ro`n$crest`n$bridge"
    $wire="$left`n$right`n$crest`n$bridge"
    $closed="$left`n$right`n$crest`n52 14`n34 21`n16 14`n9 0`n5 6`n-5 6`n-9 0`n-16 14`n-34 21`n-52 14`n-59 0"
    $header="MK`n87.1666666667`n"
    $a="A`n5 8 2 2 4 1 0`n"
    $b="B`n5 8 2 2 4 0 0`n"
    $c="C`n5 8 2 0 4 0 0.5`n"
    $views=@()
    foreach($sample in ($a+$full),($b+$full),($c+$wire),($c+$closed)) {
        $rows=@(Invoke-Geometry ($header+$sample))
        if($rows[0] -ne 'OK 0'){throw "MK $($sample[0]): $($rows[0])"}
        $box=@{}
        for($i=1;$i -lt $rows.Count;){
            if($rows[$i] -notmatch '^([A-Z]+ [TS]) (\d+)$'){throw 'MK path header'}
            $key=$Matches[1]
            $n=[int]$Matches[2]
            $i++
            if($n -lt 3 -or $i+$n -gt $rows.Count){throw 'MK invalid contour'}
            if(!$box.ContainsKey($key)){$box[$key]=@(1e9,1e9,-1e9,-1e9)}
            $bounds=$box[$key]
            foreach($point in $rows[$i..($i+$n-1)]){
                $x,$y=[double[]]$point.Split(' ')
                $bounds[0]=[math]::Min($bounds[0],$x)
                $bounds[1]=[math]::Min($bounds[1],$y)
                $bounds[2]=[math]::Max($bounds[2],$x)
                $bounds[3]=[math]::Max($bounds[3],$y)
            }
            $i+=$n
        }
        $part=if($sample[0] -eq 'C'){'WIRE'}else{'RIM'}
        foreach($label in 'BROW','LENS',$part){foreach($axis in 'T','S'){
            if(!$box.ContainsKey("$label $axis")){throw "MK missing $label $axis"}
        }}
        if($box.Count -ne 6 -or [math]::Abs($box['BROW T'][2]-$box['BROW T'][0]-136) -gt 0.001){throw 'MK brow width or parts'}
        if($part -eq 'WIRE' -and ($box['WIRE S'][3] -gt 0.251 -or [math]::Abs($box['WIRE S'][1]+21.25) -gt 0.01)){throw 'MK wire must follow lower arc'}
        $views+=$box
    }
    foreach($key in $views[0].Keys){
        foreach($j in 0..3){
            $delta=$views[0][$key][$j]-$views[1][$key][$j]
            $expected=if(($key -eq 'BROW T' -and $j%2 -eq 1) -or ($key -eq 'BROW S' -and $j%2 -eq 0)){1}else{0}
            if([math]::Abs($delta-$expected) -gt 0.001){throw "MK $key inset: $delta"}
        }
    }
    if((Invoke-Geometry ($header+$a+$full.Replace('-9 0','-9 0').Replace('5 6' + "`n-9 0",'5 6' + "`n-7 0"))) -ne 'MK_LEFT'){throw 'MK accepted disconnected left bridge'}
    if((Invoke-Geometry ($header+$a.Replace('4 1 0','4 3 0')+$full)) -ne 'MK_THICK'){throw 'MK accepted excessive inset'}
    # Intersect the emitted top outline at the bridge, both eye centres and ends.
    # With zero tilt both edges should have the same sag, even at a different base.
    foreach($case in '6 0','6 5','8 5','6 -5') {
        $baseD,$angle=[int[]]$case.Split(' ')
        $r=(523.0/$baseD).ToString([Globalization.CultureInfo]::InvariantCulture)
        $rows=@(Invoke-Geometry ("MK`n$r`nA`n$angle 0 2 2 4 1 0`n"+$full))
        if($rows[0] -ne 'OK 0' -or $rows[1] -notmatch '^BROW T (\d+)$'){throw "MK top outline: $($rows[0])"}
        $n=[int]$Matches[1]
        $points=foreach($row in $rows[2..($n+1)]){,([double[]]$row.Split(' '))}
        $front=@{}
        foreach($x in 0,-68,-35,-34,-33,-8,8,33,34,35,68){
            $hits=foreach($i in 0..($n-1)){
                $p=$points[$i-1]; $q=$points[$i]
                if($p[0] -eq $x){$p[1]}
                elseif(($p[0]-$x)*($q[0]-$x) -lt 0){$p[1]+($q[1]-$p[1])*($x-$p[0])/($q[0]-$p[0])}
            }
            $depth=$hits | Measure-Object -Minimum -Maximum
            if($depth.Count -lt 2 -or [math]::Abs($depth.Maximum-$depth.Minimum-4) -gt 0.002){throw "MK thickness at $x ($case)"}
            $front[$x]=$depth.Minimum
            $expected=@{0=0;8=0.082038;33=1.398280;34=1.484472;35=1.573257;68=5.972307}[[math]::Abs($x)] * [math]::Sign($angle)
            if([math]::Abs($front[$x]-$front[0]-$expected) -gt 0.002){throw "MK sag at $x ($case)"}
        }
        foreach($cx in -34,34){
            $tangent=[math]::Atan(($front[$cx+1]-$front[$cx-1])/2)*180/[math]::PI
            if([math]::Abs($tangent-[math]::Sign($cx)*$angle) -gt 0.05){throw "MK tangent at ${cx}: $tangent ($case)"}
        }
        Write-Output ('MK: {0} D, face {1}, right tangent {2:F3} deg, end sag {3:F4} mm' -f $baseD,$angle,$tangent,($front[68]-$front[0]))
    }
    if((Invoke-Geometry ($header+$a.Replace('5 8','30 0')+$full.Replace('68 16','69 16'))) -ne 'MK_WRAP'){throw 'MK accepted brow outside wrap radius'}
    Write-Output 'MK: 136 mm brow, 1 mm inset in both views, flush rim, lower wire, open/closed brow and invalid joints passed.'
}
Test-Brow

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

# Decode the outgoing DXF bulge including the segment back to vertex zero.
function Expand-Outline([string[]]$Rows, [int]$Expected=0) {
    if ($Rows[0] -ne 'OK 0') {throw "ZX failed: $($Rows[0])"}
    $rings=0
    $pos=1
    while ($pos -lt $Rows.Count) {
        if ($Rows[$pos] -notmatch '^P (\d+)$') {throw 'Missing contour header'}
        $n=[int]$Matches[1]
        $pos++
        if ($n -lt 2 -or $pos+$n -gt $Rows.Count) {throw 'Truncated glyph contour'}
        for ($j=0; $j -lt $n; $j++) {
            $p=$Rows[$pos+$j].Split(' ')
            $q=$Rows[$pos+(($j+1)%$n)].Split(' ')
            $b=[double]$p[2]
            if ($p.Length -ne 3 -or [math]::Abs($b) -gt 1) {throw 'Invalid polyline vertex'}
            $dx=[double]$q[0]-[double]$p[0]
            $dy=[double]$q[1]-[double]$p[1]
            if ($dx*$dx+$dy*$dy -lt 1e-18) {throw 'Zero-length segment'}
            $ends="$($p[0]) $($p[1]) $($q[0]) $($q[1])"
            if ($b -eq 0) {"L $ends"; continue}
            $k=(1-$b*$b)/(4*$b)
            $cx=[double]$p[0]+$dx/2-$k*$dy
            $cy=[double]$p[1]+$dy/2+$k*$dx
            "A $cx $cy $ends"
        }
        $pos+=$n
        $rings++
    }
    if (!$rings -or ($Expected -and $Expected -ne $rings)) {throw "ZX expected $Expected contours, got $rings"}
}
function Test-Outline([string]$Face,[string]$Text,[int]$Expected=0) {
    $rows = @(Invoke-Geometry "ZX`n0.001`nT -10 5 12 0.8 0.45 0`n$Face`n$Text")
    $strokes = @(Expand-Outline $rows $Expected)
    $lines = ($strokes -match '^L ').Count
    $arcs = ($strokes -match '^A ').Count
    if (!$arcs -or (!$lines -and $Text -ne '8')) {throw 'Missing line or arc segments'}
    $ends = @{}
    foreach ($s in $strokes) {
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
    Write-Output "ZX ($Face $Text): $lines lines, $arcs arcs; $(($rows -match '^P ').Count) closed glyph contours."
}
Test-Outline 'Arial' 'D' 2
Test-Outline 'Arial' '8' 3
Test-Outline 'Arial' 'AB08' 10
Test-Outline 'Arial' 'FDDAWFDR' 13
# CAD provides positioned runs for MTEXT. The worker must not scale them into one box.
$header="ZX`n0.001`n"
$upper="T -10 35 12 0.8 0.45 0 0 11 23 34`nArial`nAB08"
$lower="T 7 -12 8 1 -0.15 1 0 10 19`nArial`nB80"
$one=@(Invoke-Geometry ($header+$upper))
$two=@(Invoke-Geometry ($header+$lower))
$both=@(Invoke-Geometry ($header+$upper+"`n"+$lower))
if($one.Count -lt 2 -or $two.Count -lt 2 -or $both[0] -ne 'OK 0' -or
   ($both -join "`n") -ne (($one+$two[1..($two.Count-1)]) -join "`n")) {throw 'ZX positioned runs changed during batch conversion'}
Write-Output 'ZX: two positioned text runs match separate conversions at 0.001 mm.'

# AutoCAD 2018 TEXTBOX: Arial, baseline (10,20), 10 mm, width factor 0.8.
function Test-CadText([string[]]$Rows) {
    $joints=@{}
    $edges=@()
    $xs=foreach($row in $Rows){
        $v=$row.Split(' ')
        $arc=$v[0] -eq 'A'
        $x1=[double]$v[-4]; $y1=[double]$v[-3]; $x2=[double]$v[-2]; $y2=[double]$v[-1]
        $x1; $x2
        if(!$arc -and [math]::Abs($x1-$x2) -lt 1e-7 -and [math]::Abs($y1-20) -lt 1e-7 -and [math]::Abs($y2-30) -lt 1e-7){$edges+=$x1}
        foreach($i in -4,-2){
            $x=[double]$v[$i]; $y=[double]$v[$i+1]
            $key='{0:F7},{1:F7}' -f $x,$y
            $angle=if($arc){[math]::Atan2($y-[double]$v[2],$x-[double]$v[1])+[math]::PI/2}else{[math]::Atan2($y2-$y1,$x2-$x1)}
            $joints[$key]+= @(@{arc=$arc;angle=$angle;x=$x})
        }
    }
    $bounds=$xs|Measure-Object -Minimum -Maximum
    if([math]::Abs($bounds.Minimum-10.91678035) -gt 0.00001 -or [math]::Abs($bounds.Maximum-73.79809004) -gt 0.00001){throw 'ZX left or right bearing changed'}
    foreach($expected in 10.91678035,17.68894952,25.75989086,58.66030014,66.74761255){
        if(!($edges|Where-Object {[math]::Abs($_-$expected) -lt 0.00001})){throw "ZX stem missing at $expected"}
    }
    $aa=0; $la=0; $corners=0; $worst=0.0; $sharp=0
    foreach($pair in $joints.Values){
        if($pair.Count -ne 2){throw 'Unmatched glyph endpoints'}
        $sin=[math]::Abs([math]::Sin($pair[0].angle-$pair[1].angle))
        $x=$pair[0].x
        if(!(($x -gt 17 -and $x -lt 32.5) -or ($x -gt 58.5 -and $x -lt 66))){
            if($pair[0].arc -or $pair[1].arc){
                if($sin -gt 0.2){$sharp++}
                elseif($sin -gt 1e-6){throw "ZX tangent break at X=$x"}
            }
            continue
        }
        if($pair[0].arc -and $pair[1].arc){$aa++}
        elseif($pair[0].arc -or $pair[1].arc){$la++}
        else{if($sin -gt 0.999999){$corners++}; continue}
        $worst=[math]::Max($worst,$sin)
    }
    if($sharp -ne 5){throw "ZX A/W/R: expected five original sharp arc joins, got $sharp"}
    if($aa -lt 6 -or $la -ne 12 -or $corners -ne 12 -or $worst -gt 1e-6){throw "ZX D joins: $aa arcs, $la transitions, $corners corners, error $worst"}
    Write-Output "ZX FDDAWFDR: bearings and stems match; $aa arc/arc, $la line/arc joints; max tangent sine $worst."
}
$cadRun="T 10 20 10 0.8 0 0 0 6.826739427012 14.897680763984 22.968622100955 30.422919508868 40.971350613915 47.798090040928 55.869031377899`nArial`nFDDAWFDR"
$result=@(Invoke-Geometry ($header+$cadRun))
Test-CadText @(Expand-Outline $result 13)
if (Test-Path "$env:WINDIR\Fonts\msyh.ttc") {
    Test-Outline 'Microsoft YaHei' ([string][char]0x773c+[char]0x955c+'08')
}
