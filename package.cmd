@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\ps1\package.ps1" %*
set "NK_RC=%ERRORLEVEL%"
if "%~1"=="" if not defined CI (
    echo %CMDCMDLINE% | findstr /i /c:"\"%~f0\" \"" >nul 2>&1
    if not errorlevel 1 (
        echo.
        pause
    )
)
exit /b %NK_RC%
