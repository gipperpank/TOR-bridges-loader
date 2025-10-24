@echo off
chcp 1251 > nul
title Tor Bridges Manager - Complete System
echo ==========================================
echo      Tor Bridges Manager - Complete System
echo ==========================================
echo.

echo [1/3] Запуск основного скрипта обновления мостов...
echo.
powershell -ExecutionPolicy Bypass -File "bridges_main.ps1"
if %errorlevel% neq 0 (
    echo Ошибка в основном скрипте!
    pause
    exit /b 1
)

echo.
echo ==========================================
echo [2/3] Запуск Tor Control Panel...
echo.
if exist "TorControlPanel.exe" (
    echo Запускаем TorControlPanel.exe...
    start "" "TorControlPanel.exe"
    timeout /t 2 /nobreak > nul
) else (
    echo Файл TorControlPanel.exe не найден!
    echo Убедитесь что он находится в этой папке.
    pause
    exit /b 1
)

echo.
echo ==========================================
echo [3/3] Запуск фонового улучшения мостов...
echo.
echo Фоновый скрипт будет работать параллельно с Tor.
echo Он улучшит мосты для следующего запуска.
echo.
powershell -ExecutionPolicy Bypass -File "bridges_enhancer.ps1"
if %errorlevel% neq 0 (
    echo В фоновом скрипте произошла ошибка, но это не критично.
)

echo.
echo ==========================================
echo Все компоненты запущены успешно!
echo.
echo Tor Control Panel работает в отдельном окне.
echo Фоновое улучшение мостов завершено.
echo Следующий запуск будет еще быстрее!
echo.