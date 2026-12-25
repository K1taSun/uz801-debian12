@echo off
rem UZ801 Debian 12 (hardened) installer - runs install.ps1
rem   install.bat                 install (modem with OpenStick / Debian)
rem   install.bat -Check          only check, write nothing
rem   install.bat -Key C:\path\id_ed25519.pub
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
if errorlevel 1 (echo. & echo Installation stopped - see the message above. & pause & exit /b 1)
pause
