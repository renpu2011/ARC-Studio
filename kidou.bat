@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ARC Studio.v2.1.ps1"
if errorlevel 1 pause