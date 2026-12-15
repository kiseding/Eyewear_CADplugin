param([string]$src='JP.lsp',[string]$test='check')
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$enc=[Text.Encoding]::GetEncoding(936,[Text.EncoderFallback]::ExceptionFallback,[Text.DecoderFallback]::ExceptionFallback)
$s=if ($src -eq 'JP.lsp'){[IO.File]::ReadAllText("$pwd\$src")}else{[IO.File]::ReadAllText("$pwd\$src",$enc)}
$lines=$s -split '\r?\n' | ForEach-Object {($_ -replace ';(?=(?:[^"]*"[^"]*")*[^"]*$).*','').Trim()} | Where-Object {$_}
$inputText=($lines -join "`r`n")+"`r`n"+[IO.File]::ReadAllText("$pwd\$test.txt").TrimEnd()+"`r`n_.QUIT`r`n_Y`r`n"
[IO.File]::WriteAllText("$pwd\$test.scr",$inputText.Replace("`r`n","`n").Replace("`n","`r`n"),$enc)
$p=Start-Process 'C:\Program Files\Autodesk\AutoCAD 2018\accoreconsole.exe' -ArgumentList "/i $pwd\test.dwg /s $pwd\$test.scr /l zh-CN" -NoNewWindow -PassThru -RedirectStandardOutput "$test.log" -RedirectStandardError "$test.err"
if (!$p.WaitForExit(40000)) {$p.Kill(); Write-Output 'TIMEOUT'}
Get-Content "$test.log" -Encoding Unicode | Where-Object {$_ -match '^\((MEASURE|OUTPUT|RESULT|TEST)|^; 错误|^\[Eyewear\]|未知命令|^  一体片完成|^  \[×\]'} | Select-Object -Last 38
