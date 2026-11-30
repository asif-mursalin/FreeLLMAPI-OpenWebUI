@echo off
rem Runs init.ps1 from cmd or PowerShell (Windows PowerShell 5.1, built in).
rem -ExecutionPolicy Bypass applies to this one run only.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0init.ps1" %*
exit /b %ERRORLEVEL%
