@echo off
rem Runs init.test.ps1 from cmd or PowerShell (Windows PowerShell 5.1, built in).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0init.test.ps1" %*
exit /b %ERRORLEVEL%
