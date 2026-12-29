@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul
title QuoteGIF
call "%~dp0quote-gif.cmd" --gui
if errorlevel 1 (
    echo.
    echo 启动失败。请保留上方提示，核对 Windows 使用说明或改用完整离线包。
    pause
    exit /b 1
)
