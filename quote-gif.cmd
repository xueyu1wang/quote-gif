@echo off
setlocal DisableDelayedExpansion
set "SHIJU_ROOT=%~dp0"
set "SHIJU_PY=%~dp0.runtime\python-3.14.11"
if /i "%PROCESSOR_ARCHITECTURE%"=="AMD64" goto architecture_ok
if /i "%PROCESSOR_ARCHITEW6432%"=="AMD64" goto architecture_ok
echo QuoteGIF requires Windows 10 or Windows 11 on an Intel or AMD x64 PC. 1>&2
exit /b 1

:architecture_ok
if exist "%SHIJU_PY%\python.exe" goto launch
echo Preparing QuoteGIF for the first time. No administrator rights required. 1>&2
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -Command ^
 "$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue';" ^
 "$root=$env:SHIJU_ROOT; $dest=$env:SHIJU_PY; $base=Join-Path $root '.runtime';" ^
 "$item=(Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Windows\runtime.json') | ConvertFrom-Json).python;" ^
 "$tmp=Join-Path $base ([Guid]::NewGuid().ToString()); [IO.Directory]::CreateDirectory($tmp) | Out-Null;" ^
 "$zip=Join-Path $tmp 'python.zip'; $dir=Join-Path $tmp 'python';" ^
 "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12;" ^
 "try { Invoke-WebRequest -UseBasicParsing -Uri $item.url -OutFile $zip -TimeoutSec 240;" ^
 "if ((Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash -ne $item.sha256) {throw 'Invalid Python archive checksum'};" ^
 "Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip,$dir);" ^
 "if (!(Test-Path -LiteralPath (Join-Path $dest 'python.exe'))) {[IO.Directory]::Move($dir,$dest)}" ^
 "} finally {if ([IO.Directory]::Exists($tmp)) {[IO.Directory]::Delete($tmp,$true)}}" 1>&2
if errorlevel 1 exit /b 1

:launch
"%SHIJU_PY%\python.exe" -X utf8 -B "%SHIJU_ROOT%Windows\start.py" %*
exit /b %errorlevel%
