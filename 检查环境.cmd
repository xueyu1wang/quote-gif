@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul
title QuoteGIF - Self Test
call "%~dp0quote-gif.cmd" --self-test
set "RESULT=%errorlevel%"
echo.
if not "%RESULT%"=="0" echo 检查未通过。请保留上方的错误提示。
pause
exit /b %RESULT%
