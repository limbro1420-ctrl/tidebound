@echo off
title Tidebound - Rojo
cd /d "%~dp0"
echo.
echo  Tidebound: getting the latest code, then starting Rojo.
echo.
rem Stop any Rojo that is already running, so the port is free.
taskkill /IM rojo.exe /F >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { $zip = Join-Path $env:TEMP 'tidebound-update.zip'; Invoke-WebRequest 'https://github.com/limbro1420-ctrl/tidebound/archive/refs/heads/main.zip' -OutFile $zip -UseBasicParsing; Expand-Archive -Path $zip -DestinationPath (Split-Path -Parent (Get-Location)) -Force; Write-Host ' Code is up to date.' -ForegroundColor Green } catch { Write-Host (' Could not update (using the code you already have): ' + $_.Exception.Message) -ForegroundColor Yellow }; Write-Host ''; Write-Host ' Starting Rojo. Keep this window open, then click Connect in the Rojo plugin in Studio.' -ForegroundColor Cyan; Write-Host ''; rojo serve"
echo.
echo  Rojo stopped. If you saw a red error above, copy it and send it to Claude.
pause
