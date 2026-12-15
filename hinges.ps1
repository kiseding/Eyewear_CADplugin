param([string]$Source = "$PSScriptRoot\dist\NSMR", [switch]$Download)
# Local import only. Original DXFs: https://www.nsmr.jp/caddata_hinges
# Pin both the complete file and the handles of the manufacturer's model entities.
$ErrorActionPreference='Stop'
$inv=[Globalization.CultureInfo]::InvariantCulture
function Read-Entities($path) {
    $lines=[IO.File]::ReadAllLines($path,[Text.Encoding]::GetEncoding(932))
    $entities=@{}
    $inside=$false
    for($i=0;$i -lt $lines.Length-1;$i+=2){
        $code=$lines[$i].Trim()
        $val=$lines[$i+1].Trim()
        if(!$inside){$inside=($code -eq '2' -and $val -eq 'ENTITIES');continue}
        if($code -eq '0'){
            if($val -eq 'ENDSEC'){break}
            $record=@{kind=$val;vertices=[Collections.Generic.List[string]]::new()}
        }
        if($code -eq '5'){$entities.Add($val,$record)}
        $record[$code]=$val
        if($record.kind -eq 'LWPOLYLINE'){
            if($code -eq '20'){$record.vertices.Add("(10 $($record['10']) $val)")}
            if($code -eq '42'){$record.vertices.Add("(42 . $val)")}
        }
    }
    $entities
}
function To-Radians([string]$angle) {
    ([double]::Parse($angle,$inv)*[Math]::PI/180.0).ToString('0.0####################',$inv)
}
function Entity-Data($e) {
    $p="(10 $($e['10']) $($e['20']) 0.0)"
    switch($e.kind){
        'LINE' { $tags="$p (11 $($e['11']) $($e['21']) 0.0)" }
        'ARC' { $tags="$p (40 . $($e['40'])) (50 . $(To-Radians $e['50'])) (51 . $(To-Radians $e['51']))" }
        'LWPOLYLINE' { $tags="(90 . $($e['90'])) (70 . $($e['70'])) " + ($e.vertices -join ' ') }
        default { throw 'Missing or unexpected model entity' }
    }
    '((0 . "'+$e.kind+'") (100 . "AcDbEntity") (8 . "0") ' + $(if($e.kind -eq 'LWPOLYLINE'){'(100 . "AcDbPolyline") '}) + $tags + ')'
}
if($Download){[void][IO.Directory]::CreateDirectory($Source)}
$catalog=foreach($item in Import-Csv "$PSScriptRoot\Hinges.csv"){
    $model=$item.Model
    $path=Join-Path $Source "$model.dxf"
    if($Download -and !(Test-Path -LiteralPath $path)){
        $url="https://www.nsmr.jp/caddata_files/hinges/dxf/$model.dxf"
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $path -TimeoutSec 45
    }
    if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $item.SHA256){throw "DXF mismatch: $model"}
    $entities=Read-Entities $path
    $dim=$entities[$item.PivotDim]
    if($dim.kind -ne 'DIMENSION' -or !$dim['14'] -or !$dim['24']){throw "Missing pivot: $model"}
    $objects=foreach($handle in $item.Handles.Split(' ')){Entity-Data $entities[$handle]}
    '("'+$model+'" ('+$dim['14']+' '+$dim['24']+' 0.0)' + "`n" + ($objects -join "`n") + ')'
}
if($catalog.Count -ne 16){throw 'Incomplete NSMR catalog'}
";; Nishimura Co., Ltd. | https://www.nsmr.jp/caddata_hinges`n(setq *lk:parts* '(`n" + ($catalog -join "`n") + "`n))"
