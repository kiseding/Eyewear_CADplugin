param([ValidateSet('x86','x64','both')][string]$Platform='both', [switch]$WithHinges)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
if (!$root) { $root=$PWD.Path }
$dist=Join-Path $root 'dist'
[void][IO.Directory]::CreateDirectory($dist)
$utf8=[Text.UTF8Encoding]::new($false,$true)
$gb=[Text.Encoding]::GetEncoding(936,[Text.EncoderFallback]::ExceptionFallback,[Text.DecoderFallback]::ExceptionFallback)
function Read-Lisp($file) {
    $s=[IO.File]::ReadAllText((Join-Path $root $file),$utf8)
    $depth=0
    foreach($line in $s -split '\r?\n') {
        $code=$line -replace '"(?:\\.|[^"\\])*"','' -replace ';.*',''
        if($code -match '^\(defun c:' -and $depth -ne 0) {throw "Nested command in $file : $line"}
        $depth+=([regex]::Matches($code,'\(')).Count-([regex]::Matches($code,'\)')).Count
        if($depth -lt 0) {throw "Unmatched bracket in $file : $line"}
    }
    if($depth -ne 0){throw "Unclosed form in $file"}
    $s.TrimEnd()
}
$library=Read-Lisp 'Library.lsp'
$localResources=@()
if($WithHinges){
    $catalog=& "$root\hinges.ps1" -Download
    [IO.File]::WriteAllText("$dist\Eyewear-Hinges.lsp",$catalog,$utf8)
    $library=(Read-Lisp 'dist\Eyewear-Hinges.lsp') + "`n" + $library
    $localResources+="/resource:$dist\Eyewear-Hinges.lsp,hinges"
}
$parts=foreach($file in 'Views.lsp','HammerTexture.lsp','SplineToArc.lsp','JP.lsp','Geometry.lsp','Brow.lsp','Menu.lsp') {
    Read-Lisp $file
}
$parts+=$library
$parts+=Read-Lisp 'HingeDialog.lsp'
$shared=[regex]::Matches((Read-Lisp 'JP.lsp'),'(?ms)^;; BEGIN portable\r?\n(.*?)^;; END portable')
if($shared.Count -ne 2){throw 'Missing portable JP sections'}
$cc=";;; Eyewear-CADCraft managed 1C8777B2`n" + (($shared | ForEach-Object {$_.Groups[1].Value}) -join "`n") + (Read-Lisp 'CadCraft.lsp') + "`n" + $library
if($cc -match '\((?:vla-|vlax-|vl-registry-|getenv )'){throw 'Unsupported CADCraft API'}
[IO.File]::WriteAllText("$dist\Eyewear-CADCraft.lsp",$cc,$utf8)
$all=$parts -join "`r`n`r`n"
$m=[IO.File]::ReadAllText((Join-Path $root 'Eyewear.mnu'),$utf8)
$entries=[regex]::Matches($m,'\]((?:\^C\^C)?(\w+);)')
$commands=$entries | ForEach-Object {$_.Groups[2].Value}
foreach($cmd in $commands){if($all -notmatch "\(defun c:$cmd\s"){throw "Missing command $cmd"}}
if($all -match '\(defun c:cp\s' -or $commands.Count -ne 23){throw 'Menu check failed'}
if($m -notmatch '\]YT;' -or $all -notmatch '(?s)\(defun ct:yt-run .*?\(ct:pick-open .*?\(ct:yt-check rim\).*?\(ct:choice ''YTK ' -or
   $all -notmatch '(?s)\(defun c:yt .*?"_I".*?\(ct:guard ''ct:yt-run\)'){throw 'YT selection must precede type prompt'}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip=[IO.Compression.ZipFile]::OpenRead("$root\Native.cuix")
try {
    $menus=foreach($name in 'MenuGroup.cui','PopMenuRoot.cui') {
        $reader=[IO.StreamReader]::new($zip.GetEntry($name).Open())
        try { [xml]$reader.ReadToEnd() } finally { $reader.Dispose() }
    }
    $macros=@{}
    foreach($macro in $menus[0].SelectNodes('//MenuMacro')) { $macros[$macro.UID]=$macro.Macro.Command }
    $native=foreach($ref in $menus[1].SelectNodes('//MacroRef')) { $macros[$ref.MenuMacroID] }
    if(($native -join '') -ne (($entries | ForEach-Object {$_.Groups[1].Value}) -join '')) { throw 'Native menu mismatch' }
} finally { $zip.Dispose() }
[IO.File]::WriteAllText("$dist\Eyewear.lsp",($all -replace '\r?\n',"`r`n"),$gb)
[IO.File]::WriteAllText("$dist\Eyewear.mnu",($m -replace '\r?\n',"`r`n"),$gb)
& "$root\icon.ps1" -OutputPath "$dist\Eyewear.ico"
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
if (!(Test-Path $csc)) {throw 'Install .NET Framework 4.x with the C# compiler.'}
& $csc /nologo /target:winexe /platform:anycpu /codepage:65001 /optimize+ /r:System.Drawing.dll /r:System.Core.dll `
    "/r:$(Split-Path $csc)\WPF\WindowsBase.dll" "/r:$(Split-Path $csc)\WPF\PresentationCore.dll" `
    /r:System.Windows.Forms.dll "/resource:$root\Hinges.csv,models" `
    "/out:$dist\Eyewear.Geometry.exe" "$root\Geometry.cs" "$root\Shield.cs" "$root\Brow.cs" "$root\Hinges.cs"
if($LASTEXITCODE -ne 0){throw 'Geometry compilation failed'}
$targets=if ($Platform -eq 'both') { 'x86','x64' } else { $Platform }
foreach ($arch in $targets) {
    $exe=Join-Path $dist "Eyewear-Setup-$arch.exe"
    & $csc /nologo /target:winexe "/platform:$arch" /codepage:65001 /optimize+ /r:System.Windows.Forms.dll /r:System.Drawing.dll `
        "/win32icon:$dist\Eyewear.ico" "/resource:$dist\Eyewear.lsp,tools" "/resource:$dist\Eyewear.mnu,menu" `
        "/resource:$root\Native.cuix,native" "/resource:$root\PackageContents.xml,package" "/resource:$root\Readme.txt,guide" `
        "/resource:$dist\Eyewear-CADCraft.lsp,cadcraft" "/resource:$dist\Eyewear.Geometry.exe,geometry" @localResources "/out:$exe" "$root\Setup.cs"
    if($LASTEXITCODE -ne 0){throw "Compilation failed: $arch"}
    $bytes=[IO.File]::ReadAllBytes($exe)
    $machine=[BitConverter]::ToUInt16($bytes,([BitConverter]::ToInt32($bytes,60)+4))
    if($machine -ne (@{x86=0x14c;x64=0x8664}[$arch])){throw "Incorrect PE machine: $arch"}
    $icon=[Drawing.Icon]::ExtractAssociatedIcon($exe)
    if(!$icon){throw "Missing icon: $arch"}
    $icon.Dispose()
    Write-Output "$exe ($($bytes.Length) bytes)"
}
