# =====================================================================
# Tor Bridges Fingerprint Enhancer - Минимальная версия
# =====================================================================

# НАСТРОЙКИ
$bridgesFile = "bridges.txt"
$defaultFingerprint = "0000000000000000000000000000000000000000"
$maxThreads = 6
$delayBetweenRequests = 500

function Write-Status { param([string]$Message, [string]$Color = "White") $timestamp = Get-Date -Format "HH:mm:ss"; Write-Host "[$timestamp] $Message" -ForegroundColor $Color }

function Get-IPFromBridge {
    param([string]$bridgeLine)
    if ($bridgeLine -match "bridge\s+(?<ip>\d+\.\d+\.\d+\.\d+):") { return $matches.ip, "IPv4" }
    elseif ($bridgeLine -match "bridge\s+(?<ip>\[[a-fA-F0-9:]+\]):") { return $matches.ip.Trim('[', ']'), "IPv6" }
    return $null, $null
}

function Get-FingerprintDeepSearch {
    param([string]$ipAddress)
    
    try {
        $webClient = New-Object System.Net.WebClient
        $webClient.Headers.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
        $webClient.Timeout = 8000
        
        # Метод 1: Onionoo Details
        try {
            $url = "https://onionoo.torproject.org/details?search=$ipAddress"
            $content = $webClient.DownloadString($url)
            if ($content -match '"fingerprint":"([A-F0-9]{40})"') { return $matches[1] }
        } catch { }
        
        Start-Sleep -Milliseconds 200
        
        # Метод 2: Onionoo Summary
        try {
            $url = "https://onionoo.torproject.org/summary?search=$ipAddress"
            $content = $webClient.DownloadString($url)
            if ($content -match '"f":"([A-F0-9]{40})"') { return $matches[1] }
        } catch { }
        
        Start-Sleep -Milliseconds 200
        
        # Метод 3: Bridges API
        try {
            $url = "https://bridges.torproject.org/bridges?transport=obfs4"
            $content = $webClient.DownloadString($url)
            if ($content -match "$ipAddress.*?([A-F0-9]{40})") { return $matches[1] }
        } catch { }
        
    } catch { }
    
    return $null
}

function Enhance-BridgesFast {
    param([array]$bridges)
    
    $bridgesWithoutFingerprints = $bridges | Where-Object { $_ -match $defaultFingerprint }
    if ($bridgesWithoutFingerprints.Count -eq 0) {
        Write-Status "Все мосты уже имеют отпечатки!" "Green"
        return $bridges
    }
    
    Write-Status "Мостов без отпечатков: $($bridgesWithoutFingerprints.Count)" "Yellow"
    
    $runspacePool = [runspacefactory]::CreateRunspacePool(1, $maxThreads)
    $runspacePool.Open()
    
    $jobs = @()
    $enhancedBridges = @()
    $fingerprintsFound = 0
    $total = $bridgesWithoutFingerprints.Count
    
    foreach ($bridge in $bridgesWithoutFingerprints) {
        $ip, $ipType = Get-IPFromBridge -bridgeLine $bridge
        
        $powershell = [powershell]::Create()
        $powershell.RunspacePool = $runspacePool
        
        $powershell.AddScript({
            param($ipAddress, $bridgeLine, $defaultFingerprint)
            $realFingerprint = Get-FingerprintDeepSearch -ipAddress $ipAddress
            if ($realFingerprint) {
                $newBridge = $bridgeLine -replace $defaultFingerprint, $realFingerprint
                return @{ Success = $true; Bridge = $newBridge }
            } else {
                return @{ Success = $false; Bridge = $bridgeLine }
            }
        }) | Out-Null
        
        $powershell.AddParameter("ipAddress", $ip) | Out-Null
        $powershell.AddParameter("bridgeLine", $bridge) | Out-Null
        $powershell.AddParameter("defaultFingerprint", $defaultFingerprint) | Out-Null
        
        $handle = $powershell.BeginInvoke()
        $jobs += @{ Handle = $handle; PowerShell = $powershell; IP = $ip }
        
        Start-Sleep -Milliseconds 30
    }
    
    # Ожидаем завершения
    $completed = 0
    while ($jobs.Count -gt 0) {
        foreach ($job in @($jobs)) {
            if ($job.Handle.IsCompleted) {
                $result = $job.PowerShell.EndInvoke($job.Handle)
                $job.PowerShell.Dispose()
                
                if ($result[0].Success) {
                    $enhancedBridges += $result[0].Bridge
                    $fingerprintsFound++
                    Write-Host "+" -NoNewline -ForegroundColor Green
                } else {
                    $enhancedBridges += $result[0].Bridge
                    Write-Host "." -NoNewline -ForegroundColor Yellow
                }
                
                $jobs = $jobs | Where-Object { $_.IP -ne $job.IP }
                $completed++
                break
            }
        }
        Start-Sleep -Milliseconds 50
    }
    
    $runspacePool.Close()
    Write-Host ""
    Write-Status "Найдено отпечатков: $fingerprintsFound/$total" "Green"
    
    $bridgesWithFingerprints = $bridges | Where-Object { $_ -notmatch $defaultFingerprint }
    return $bridgesWithFingerprints + $enhancedBridges
}

# ОСНОВНОЙ КОД
try {
    Write-Host "=== Tor Bridges Enhancer ===" -ForegroundColor Cyan
    Write-Host "Минимальная версия" -ForegroundColor Gray
    
    if (-not (Test-Path $bridgesFile)) {
        Write-Status "Файл $bridgesFile не найден!" "Red"
        exit 1
    }
    
    $bridges = Get-Content $bridgesFile -Encoding UTF8
    if ($bridges.Count -eq 0) { Write-Status "Файл пуст!" "Red"; exit 1 }
    
    Write-Status "Загружено мостов: $($bridges.Count)" "Green"
    
    $enhancedBridges = Enhance-BridgesFast -bridges $bridges
    $enhancedBridges | Out-File $bridgesFile -Encoding UTF8
    
    $original = ($bridges | Where-Object { $_ -match $defaultFingerprint }).Count
    $enhanced = ($enhancedBridges | Where-Object { $_ -match $defaultFingerprint }).Count
    $improvement = $original - $enhanced
    
    Write-Status "Улучшено: $improvement мостов" "Green"
    Write-Status "Готово!" "Green"
}
catch { Write-Status "Ошибка: $($_.Exception.Message)" "Red" }

Write-Host ""
exit 0