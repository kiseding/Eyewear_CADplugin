param([string]$Cli='cadcraft-cli')
$ErrorActionPreference='Stop'
function Test-Drawing([string]$Name,[string]$Commands,[string]$Check) {
    $steps=@('run','--metric','--cmd','appload {"path":"dist/Eyewear-CADCraft.lsp"}',
        '--cmd','appload {"path":"tests/cadcraft.lsp"}', '--script',$Commands,
        '--cmd',('lisp {"code":"'+$Check+'"}'))
    if($PSVersionTable.PSVersion.Major -lt 7 -or $PSNativeCommandArgumentPassing -eq 'Legacy' -or !$PSNativeCommandArgumentPassing){
        $steps=$steps | ForEach-Object {$_.Replace('"','\"')}
    }
    $rows=@(& $Cli @steps)
    if($LASTEXITCODE -ne 0){throw "$Name failed: $rows"}
    $results=@($rows | ForEach-Object {ConvertFrom-Json $_})
    if(($results | Where-Object {$_.error}) -or $results[0].commands -notcontains 'EW' -or $results[0].commands -notcontains 'JP' -or $results[0].commands -notcontains 'BB' -or $results[0].commands -notcontains 'LK' -or $results[-1].value -ne 'T'){
        throw "$Name drawing check failed: $rows"
    }
    Write-Output "$Name passed"
}
$base=if($PSScriptRoot){$PSScriptRoot}else{$PWD.Path}
$config=Join-Path ([IO.Path]::GetTempPath()) ('eyewear-cc-'+[guid]::NewGuid().ToString('N'))
$oldConfig=$env:CADCRAFT_CONFIG_DIR
$oldEncoding=[Console]::OutputEncoding
Push-Location $base
try {
    [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
    $env:CADCRAFT_CONFIG_DIR=$config
    $rect="_RECTANG`n0,0`n90,40`nJP`n0,20`n"
    Test-Drawing 'JP right' ($rect+"R`n") '(test:jp 90.0 40.0 1)'
    Test-Drawing 'JP left' ($rect+"L`n") '(test:jp 90.0 40.0 -1)'
    Test-Drawing 'JP single' ($rect+"N`n") '(test:jp 90.0 40.0 0)'
    Test-Drawing 'JP 52x36' "_RECTANG`n0,0`n52,36`nJP`n0,18`nN`n" '(test:jp 52.0 36.0 0)'
    Test-Drawing 'JP 36x52' "_RECTANG`n0,0`n36,52`nJP`n0,26`nR`n" '(test:jp 36.0 52.0 1)'
    Test-Drawing 'JP wide' "_RECTANG`n0,0`n90.01,40`nJP`n0,20`n" '(test:jp 90.01 40.0 0)'
    $shapes="_RECTANG`n0,0`n52,36`n_CIRCLE`n80,18`n10`n"
    Test-Drawing 'BB picks' ($shapes+"BB`n2`n0,18`n90,18`n`n_REGEN`n") '(test:bb)'
    Test-Drawing 'BB selection' ($shapes+"_SELECT`n_ALL`n`nBB`n2`n_REGEN`n") '(test:bb)'
    Test-Drawing 'EW JP' "_RECTANG`n0,0`n90,40`nEW`nJP`n0,20`nL`n" '(test:jp 90.0 40.0 -1)'
    Test-Drawing 'EW BB' ($shapes+"EW`nBB`n2`n0,18`n90,18`n`n_REGEN`n") '(test:bb)'
    if(Select-String -Quiet -Path 'dist/Eyewear-CADCraft.lsp' -SimpleMatch '(setq *lk:parts*'){
        $index=0
        foreach($part in Import-Csv 'Hinges.csv'){
            $index++
            $count=$part.Handles.Split(' ').Count
            Test-Drawing "LK $($part.Model)" "LK`n$index`n10,20`n90`n" "(test:lk $index $count)"
        }
        Test-Drawing 'EW LK repeat' "EW`nLK`nhp-k22`n0,0`n30`nLK`n`n20,10`n`n_REGEN`n" '(test:lk-repeat)'
    }else{
        Test-Drawing 'LK without catalog' "LK`n" '(null (entlast))'
    }
} finally {
    [Console]::OutputEncoding=$oldEncoding
    Pop-Location
    $env:CADCRAFT_CONFIG_DIR=$oldConfig
    if(Test-Path -LiteralPath $config){Remove-Item -LiteralPath $config -Recurse -Force}
}
