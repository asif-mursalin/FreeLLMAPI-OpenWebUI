@echo off
rem Runs smoke-test.ps1 from cmd or PowerShell (Windows PowerShell 5.1, built in).
rem -ExecutionPolicy Bypass applies to this one run only.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0smoke-test.ps1" %*
exit /b %ERRORLEVEL%
