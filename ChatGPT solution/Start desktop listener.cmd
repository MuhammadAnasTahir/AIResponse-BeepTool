@echo off
cd /d "%~dp0"
where pythonw.exe >nul 2>&1 || (echo Python for Windows is required. & pause & exit /b 1)
start "" pythonw.exe "%~dp0desktop.py"
