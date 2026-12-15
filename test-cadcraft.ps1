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
    if(($results | Where-Object {$_.error}) -or $results[0].commands -notcontains 'EW' -or $results[0].commands -notcontains 'JP' -or $results[0].commands -notcontains 'BB' -or $results[-1].value -ne 'T'){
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
    Test-Drawing 'JP right' ($rect+"R`n") '(test:jp 90.0 1)'
    Test-Drawing 'JP left' ($rect+"L`n") '(test:jp 90.0 -1)'
    Test-Drawing 'JP single' ($rect+"N`n") '(test:jp 90.0 0)'
    Test-Drawing 'JP wide' "_RECTANG`n0,0`n90.01,40`nJP`n0,20`n" '(test:jp 90.01 0)'
    $shapes="_RECTANG`n0,0`n52,36`n_CIRCLE`n80,18`n10`n"
    Test-Drawing 'BB picks' ($shapes+"BB`n2`n0,18`n90,18`n`n_REGEN`n") '(test:bb)'
    Test-Drawing 'BB selection' ($shapes+"_SELECT`n_ALL`n`nBB`n2`n_REGEN`n") '(test:bb)'
    Test-Drawing 'EW JP' "_RECTANG`n0,0`n90,40`nEW`nJP`n0,20`nL`n" '(test:jp 90.0 -1)'
    Test-Drawing 'EW BB' ($shapes+"EW`nBB`n2`n0,18`n90,18`n`n_REGEN`n") '(test:bb)'
} finally {
    [Console]::OutputEncoding=$oldEncoding
    Pop-Location
    $env:CADCRAFT_CONFIG_DIR=$oldConfig
    if(Test-Path -LiteralPath $config){Remove-Item -LiteralPath $config -Recurse -Force}
}
