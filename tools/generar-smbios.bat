@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0generar-smbios.ps1" %*
echo.
pause
