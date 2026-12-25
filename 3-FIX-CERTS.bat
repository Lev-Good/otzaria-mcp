@echo off
chcp 65001 >nul
title Otzaria MCP - Rebuild Filter Certs
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\setup-certs.ps1"
echo.
pause
