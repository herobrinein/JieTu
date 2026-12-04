@echo off
setlocal
set "jietu_arch=%PROCESSOR_ARCHITECTURE%"
if defined PROCESSOR_ARCHITEW6432 set "jietu_arch=%PROCESSOR_ARCHITEW6432%"
if /I "%jietu_arch%"=="ARM64" (
    start "" "%~dp0bin\JieTuWeb-arm64.exe"
    exit /b
)
if /I "%jietu_arch%"=="AMD64" (
    start "" "%~dp0bin\JieTuWeb-x64.exe"
    exit /b
)
echo JieTu Web requires 64-bit Windows on x64 or ARM64.
pause
