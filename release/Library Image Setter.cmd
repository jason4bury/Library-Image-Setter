@echo off
rem Library Image Setter - double-click to start it.
rem Each time, this makes (or refreshes) the Library Image Setter shortcut in this folder and in the Start menu,
rem then starts Library Image Setter from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Library Image Setter without a console window.
rem The execution-policy bypass applies to Library Image Setter's own run only; no Windows settings are changed.
rem If Library Image Setter doesn't open, run   "Library Image Setter.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Library-Image-Setter.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-LibraryImageSetterShortcut.ps1" -Launch
if errorlevel 1 pause
