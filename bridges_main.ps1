# =====================================================================
# Tor Bridges Manager - Минимальная версия
# =====================================================================

# НАСТРОЙКИ
$sources = @(
    @{Url = "https://torscan-ru.ntc.party/relays.txt"; Type = "Standard"},
    @{Url = "https://relays.0x7c0.com/country/ru/"; Type = "Standard"},
    @{Url = "https://raw.githubusercontent.com/Enkidu-6/tor-relay-lists/main/snowflake.txt"; Type = "IPList"},
    @{Url = "https://raw.githubusercontent.com/Enkidu-6/tor-relay-lists/main/overloaded.txt"; Type = "IPList"},
    @{Url = "https://raw.githubusercontent.com/Enkidu-6/tor-relay-lists/main/authorities-v4.txt"; Type = "IPList"}
)
$outputFile = "bridges.txt"
$maxAttempts = 3
$defaultPort = "443"
$defaultFingerprint = "0000000000000000000000000000000000000000"
$maxBackups = 2
$checkSpeed = $true
$maxBridgesToCheck = 50
$topBridgesCount = 20
$pingTimeout = 2000

function Write-Status { param([string]$Message, [string]$Color = "White") $timestamp = Get-Date -Format "HH:mm:ss"; Write-Host "[$timestamp] $Message" -ForegroundColor $Color }

function Create-Backup {
    param([string]$filePath)
    if (-not (Test-Path $filePath)) { return }
    try {
        $backupName = "bridges_backup_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
        Copy-Item $filePath $backupName -Force
        Write-Status "Создан бэкап: $backupName" "Green"
        $backupFiles = Get-ChildItem -Path "." -Filter "bridges_backup_*.txt" | Sort-Object LastWriteTime -Descending | Select-Object -Skip $maxBackups
        foreach ($oldBackup in $backupFiles) { Remove-Item $oldBackup.FullName -Force }
    } catch { Write-Status "Ошибка бэкапа: $($_.Exception.Message)" "Red" }
}

function Get-ExistingBridges {
    if (Test-Path $outputFile) {
        try {
            $existingBridges = Get-Content $outputFile -Encoding UTF8 | Where-Object { $_.Trim() -ne "" -and $_ -match "^bridge\s+" }
            Write-Status "Загружено мостов: $($existingBridges.Count)" "Green"
            return $existingBridges
        } catch { return @() }
    }
    return @()
}

function Get-IPFromBridge {
    param([string]$bridgeLine)
    if ($bridgeLine -match "bridge\s+(?<ip>\d+\.\d+\.\d+\.\d+):") { return $matches.ip, "IPv4" }
    elseif ($bridgeLine -match "bridge\s+(?<ip>\[[a-fA-F0-9:]+\]):") { return $matches.ip.Trim('[', ']'), "IPv6" }
    return $null, $null
}

function Get-BridgesFromSource {
    param([string]$sourceUrl, [string]$sourceType)
    for ($i = 1; $i -le $maxAttempts; $i++) {
        try {
            $webClient = New-Object System.Net.WebClient
            $webClient.Encoding = [System.Text.Encoding]::UTF8
            $webClient.Headers.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
            $content = $webClient.DownloadString($sourceUrl)
            if ($content.Length -gt 10) { return $content }
        } catch { if ($i -lt $maxAttempts) { Start-Sleep -Seconds 1 } }
    }
    return $null
}

function Convert-ToBridges {
    param([string]$content, [string]$sourceType, [string]$sourceUrl)
    $bridgesFromSource = @()
    $lines = $content -split "`n"
    foreach ($line in $lines) {
        $line = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith("#")) { continue }
        if ($line -match "^(?<ip>\d+\.\d+\.\d+\.\d+):(?<port>\d+)\s+(?<fingerprint>[A-F0-9]+)$") {
            $bridgesFromSource += "bridge $($matches.ip):$($matches.port) $($matches.fingerprint)"
        } elseif ($line -match "^(?<ip>\[[a-fA-F0-9:]+\]):(?<port>\d+)\s+(?<fingerprint>[A-F0-9]+)$") {
            $bridgesFromSource += "bridge $($matches.ip):$($matches.port) $($matches.fingerprint)"
        } elseif ($line -match "^(?<ip>\d+\.\d+\.\d+\.\d+)$") {
            $bridgesFromSource += "bridge $($matches.ip):$defaultPort $defaultFingerprint"
        } elseif ($line -match "^(?<ip>[a-fA-F0-9:]+)$" -and $matches.ip -match ":") {
            $bridgesFromSource += "bridge [$($matches.ip)]:$defaultPort $defaultFingerprint"
        } elseif ($line -match "^bridge\s+") {
            $bridgesFromSource += $line
        }
    }
    return $bridgesFromSource
}

function Test-BridgeConnectivity {
    param([string]$ipAddress, [string]$port)
    try {
        $tcpClient = New-Object System.Net.Sockets.TcpClient
        $asyncResult = $tcpClient.BeginConnect($ipAddress, $port, $null, $null)
        $wait = $asyncResult.AsyncWaitHandle.WaitOne(2000, $false)
        if ($wait -and $tcpClient.Connected) { $tcpClient.EndConnect($asyncResult); $tcpClient.Close(); return $true }
        $tcpClient.Close()
    } catch { }
    return $false
}

function Test-BridgePing {
    param([string]$ipAddress)
    try {
        $ping = New-Object System.Net.NetworkInformation.Ping
        $reply = $ping.Send($ipAddress, $pingTimeout)
        if ($reply.Status -eq "Success") { return [math]::Round($reply.RoundtripTime, 1) }
    } catch { }
    return $null
}

function Test-And-SelectTopBridges {
    param([array]$bridges)
    if (-not $checkSpeed) { return $bridges }
    Write-Status "Проверка скорости $maxBridgesToCheck мостов..." "Yellow"
    $testResults = @()
    $totalToTest = [Math]::Min($maxBridgesToCheck, $bridges.Count)
    $bridgesToTest = $bridges[0..($totalToTest-1)]
    foreach ($bridge in $bridgesToTest) {
        $ip, $ipType = Get-IPFromBridge -bridgeLine $bridge
        $port = if ($bridge -match "bridge\s+[^:]+:(\d+)") { $matches[1] } else { $defaultPort }
        $result = @{ Bridge = $bridge; IP = $ip; IsOnline = $false; Ping = $null }
        $result.IsOnline = Test-BridgeConnectivity -ipAddress $ip -port $port
        if ($result.IsOnline) { $result.Ping = Test-BridgePing -ipAddress $ip }
        $testResults += $result
        Write-Host "." -NoNewline -ForegroundColor Cyan
        Start-Sleep -Milliseconds 50
    }
    Write-Host ""
    $onlineBridgesWithPing = $testResults | Where-Object { $_.IsOnline -and $_.Ping -ne $null }
    $sortedResults = $onlineBridgesWithPing | Sort-Object Ping
    $topBridges = $sortedResults | Select-Object -First $topBridgesCount | ForEach-Object { $_.Bridge }
    $remainingOnlineBridges = $testResults | Where-Object { $_.IsOnline -and $topBridges -notcontains $_.Bridge } | ForEach-Object { $_.Bridge }
    $uncheckedBridges = $bridges | Where-Object { $bridgesToTest -notcontains $_ }
    $finalBridges = $topBridges + $remainingOnlineBridges + $uncheckedBridges
    Write-Status "Онлайн: $(($testResults | Where-Object { $_.IsOnline }).Count), Быстрых: $($topBridges.Count)" "Green"
    return $finalBridges
}

function Enhance-TopBridges {
    param([array]$bridges)
    $bridgesToEnhance = $bridges[0..([Math]::Min($topBridgesCount-1, $bridges.Count-1))]
    $bridgesWithoutFingerprints = $bridgesToEnhance | Where-Object { $_ -match $defaultFingerprint }
    if ($bridgesWithoutFingerprints.Count -eq 0) { return $bridges }
    Write-Status "Поиск отпечатков для $($bridgesWithoutFingerprints.Count) мостов..." "Yellow"
    $enhancedBridges = @()
    $fingerprintsFound = 0
    foreach ($bridge in $bridgesWithoutFingerprints) {
        $ip, $ipType = Get-IPFromBridge -bridgeLine $bridge
        try {
            $webClient = New-Object System.Net.WebClient
            $webClient.Headers.Add("User-Agent", "Mozilla/5.0 (Tor Bridges Manager)")
            $webClient.Timeout = 5000
            $content = $webClient.DownloadString("https://onionoo.torproject.org/details?search=$ip")
            if ($content -match '"fingerprint":"([A-F0-9]{40})"') {
                $newBridge = $bridge -replace $defaultFingerprint, $matches[1]
                $enhancedBridges += $newBridge
                $fingerprintsFound++
                Write-Host "+" -NoNewline -ForegroundColor Green
            } else {
                $enhancedBridges += $bridge
                Write-Host "." -NoNewline -ForegroundColor Yellow
            }
        } catch {
            $enhancedBridges += $bridge
            Write-Host "-" -NoNewline -ForegroundColor Red
        }
        Start-Sleep -Milliseconds 200
    }
    Write-Host ""
    Write-Status "Найдено отпечатков: $fingerprintsFound" "Green"
    $bridgesWithFingerprints = $bridges | Where-Object { $_ -notmatch $defaultFingerprint }
    $finalBridges = $bridgesWithFingerprints + $enhancedBridges
    $remainingBridges = $bridges | Where-Object { $bridgesToEnhance -notcontains $_ }
    return $finalBridges + $remainingBridges
}

# ОСНОВНОЙ КОД
try {
    Write-Host "=== Tor Bridges Manager ===" -ForegroundColor Cyan
    Write-Host "Минимальная версия" -ForegroundColor Gray
    Write-Host ""

    $existingBridges = Get-ExistingBridges
    Create-Backup -filePath $outputFile

    $newBridges = @()
    $successfulSources = 0
    foreach ($source in $sources) {
        $content = Get-BridgesFromSource -sourceUrl $source.Url -sourceType $source.Type
        if ($content) {
            $bridgesFromSource = Convert-ToBridges -content $content -sourceType $source.Type -sourceUrl $source.Url
            $newBridges += $bridgesFromSource
            $successfulSources++
        }
    }

    Write-Status "Источников: $successfulSources/$($sources.Count)" "Cyan"
    $allBridges = $existingBridges + $newBridges
    if ($allBridges.Count -eq 0) { Write-Status "Нет мостов" "Red"; exit 1 }

    Write-Status "Всего мостов: $($allBridges.Count)" "Green"

    $uniqueBridges = @()
    $seenIPs = @{}
    $duplicatesRemoved = 0
    foreach ($bridge in $allBridges) {
        $cleanLine = $bridge.Trim() -replace '^п»ї', ''
        $ip, $ipType = Get-IPFromBridge -bridgeLine $cleanLine
        if ($ip -and -not $seenIPs.ContainsKey($ip)) {
            $uniqueBridges += $cleanLine
            $seenIPs[$ip] = $true
        } else { $duplicatesRemoved++ }
    }

    Write-Status "Удалено дубликатов: $duplicatesRemoved" "Yellow"
    Write-Status "Уникальных мостов: $($uniqueBridges.Count)" "Green"

    $selectedBridges = Test-And-SelectTopBridges -bridges $uniqueBridges
    $finalBridges = Enhance-TopBridges -bridges $selectedBridges

    $cleanedBridges = @()
    $finalSeen = @{}
    foreach ($bridge in $finalBridges) {
        $cleanBridge = $bridge.Trim()
        $ip, $ipType = Get-IPFromBridge -bridgeLine $cleanBridge
        if ($ip -and -not $finalSeen.ContainsKey($ip)) {
            $cleanedBridges += $cleanBridge
            $finalSeen[$ip] = $true
        }
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $stream = [System.IO.StreamWriter]::new($outputFile, $false, $utf8NoBom)
    foreach ($bridge in $cleanedBridges) { $stream.WriteLine($bridge) }
    $stream.Close()

    Write-Status "Сохранено мостов: $($cleanedBridges.Count)" "Green"
    Write-Status "Готово!" "Green"
}
catch { Write-Status "Ошибка: $($_.Exception.Message)" "Red" }

Write-Host ""
exit 0