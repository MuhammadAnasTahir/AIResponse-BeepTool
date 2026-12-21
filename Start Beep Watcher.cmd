@echo off
rem Starts the Claude beep watcher in the background (tray icon). Safe to run twice: only one copy runs.
start "" powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0BeepWatcher.ps1"
