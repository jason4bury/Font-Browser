@echo off
rem Font Browser - double-click to start it.
rem Each time, this makes (or refreshes) the Font Browser shortcut in this folder and in the Start menu,
rem then starts Font Browser from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Font Browser without a console window.
rem The execution-policy bypass applies to Font Browser's own run only; no Windows settings are changed.
rem If Font Browser doesn't open, run   "Font Browser.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Font-Browser.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-FontBrowserShortcut.ps1" -Launch
if errorlevel 1 pause
