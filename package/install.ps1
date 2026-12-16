# DroidVM GPU driver (unofficial build) - install helper, run elevated.
param([string]$Dir = $PSScriptRoot)
$ErrorActionPreference = 'Stop'
$log = Join-Path $env:ProgramData 'DroidVM-GPU\install.log'
New-Item -ItemType Directory -Force (Split-Path $log) | Out-Null
Start-Transcript -Path $log -Append | Out-Null
try {
    try { Checkpoint-Computer -Description 'Before DroidVM GPU driver' -RestorePointType DEVICE_DRIVER_INSTALL } catch { Write-Host "Restore point skipped: $_" }

    $cer = Join-Path $Dir 'DroidVM-GPU-Test.cer'
    foreach ($store in 'Root', 'TrustedPublisher') {
        Import-Certificate -FilePath $cer -CertStoreLocation "Cert:\LocalMachine\$store" | Out-Null
        Write-Host "Certificate imported into LocalMachine\$store"
    }

    # A test-signed kernel driver only loads with TESTSIGNING enabled.
    $bcd = (bcdedit /enum '{current}') -join "`n"
    if ($bcd -notmatch 'testsigning\s+Yes') {
        bcdedit /set testsigning on | Write-Host
        if ($LASTEXITCODE -ne 0) { throw 'bcdedit /set testsigning on failed (Secure Boot enabled?)' }
        Set-Content (Join-Path (Split-Path $log) 'testsigning-enabled-by-us') '1'
    }

    $inf = Join-Path $Dir 'driver\virtio_wddm_rs.inf'
    pnputil /add-driver "$inf" /install | Write-Host
    # 0 = ok, 3010 = ok, reboot required; 259 = no matching device (still staged)
    if ($LASTEXITCODE -notin 0, 3010, 259) { throw "pnputil failed with code $LASTEXITCODE" }

    # Register clvk OpenCL 3.0 ICD in Khronos OpenCL Vendors registry
    $storeDir = $null
    $dispClass = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    foreach ($sub in (Get-ChildItem $dispClass -ErrorAction SilentlyContinue)) {
        $p = Get-ItemProperty $sub.PSPath -ErrorAction SilentlyContinue
        if ($p.OpenCLDriverName -and (Test-Path -LiteralPath $p.OpenCLDriverName)) {
            $storeDir = Split-Path -Parent $p.OpenCLDriverName
            break
        }
    }
    if (-not $storeDir) {
        $latest = Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository" -Directory -Filter 'virtio_wddm_rs.inf_arm64_*' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($latest) { $storeDir = $latest.FullName }
    }
    if ($storeDir) {
        $clDll = Join-Path $storeDir 'clvk_virtio.dll'
        $clKey = 'HKLM:\SOFTWARE\Khronos\OpenCL\Vendors'
        if (Test-Path -LiteralPath $clDll) {
            if (-not (Test-Path $clKey)) { New-Item -Path $clKey -Force | Out-Null }
            $stale = (Get-Item $clKey).Property | Where-Object { $_ -like '*virtio_wddm_rs*' -or $_ -like '*clvk_virtio*' }
            foreach ($s in $stale) {
                if ($s -ine $clDll) { Remove-ItemProperty -Path $clKey -Name $s -ErrorAction SilentlyContinue }
            }
            New-ItemProperty -Path $clKey -Name $clDll -PropertyType DWord -Value 0 -Force | Out-Null
            Write-Host "Registered OpenCL ICD: $clKey\$clDll"
        }
    }
    Write-Host 'Done. Reboot is required.'
} finally { Stop-Transcript | Out-Null }
