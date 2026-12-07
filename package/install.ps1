# Qualcomm Adreno GPU & Venus Media Driver Installer (run elevated).
param([string]$Dir = $PSScriptRoot)
$ErrorActionPreference = 'Stop'
$log = Join-Path $env:ProgramData 'Qualcomm-Adreno\install.log'
New-Item -ItemType Directory -Force (Split-Path $log) | Out-Null
Start-Transcript -Path $log -Append | Out-Null
try {
    try { Checkpoint-Computer -Description 'Before Qualcomm Adreno GPU driver' -RestorePointType DEVICE_DRIVER_INSTALL } catch { Write-Host "Restore point skipped: $_" }

    $cer = Join-Path $Dir 'Qualcomm-Adreno.cer'
    foreach ($store in 'Root', 'TrustedPublisher') {
        $cuOut = & certutil.exe -addstore -f $store $cer 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Certificate imported into LocalMachine\$store (certutil)"
        } else {
            try {
                Import-Certificate -FilePath $cer -CertStoreLocation "Cert:\LocalMachine\$store" | Out-Null
                Write-Host "Certificate imported into LocalMachine\$store (Import-Certificate)"
            } catch {
                Write-Host "Warning: cert import into $store returned error (may already exist): $_"
            }
        }
    }

    $rebootFlag = Join-Path (Split-Path $log) 'reboot-required'
    Remove-Item -LiteralPath $rebootFlag -Force -ErrorAction SilentlyContinue
    $needReboot = $false

    $bcd = (bcdedit /enum '{current}') -join "`n"
    if ($bcd -notmatch 'testsigning\s+Yes') {
        bcdedit /set testsigning on | Write-Host
        if ($LASTEXITCODE -ne 0) { throw 'bcdedit /set testsigning on failed (Secure Boot enabled?)' }
        Set-Content (Join-Path (Split-Path $log) 'testsigning-enabled-by-us') '1'
        $needReboot = $true
    }

    # Clear any legacy Mesa/vDRM env vars (timeout 20000ms is now built into driver)
    foreach ($varName in @('VDRM_WDDM_DEBUG', 'VDRM_WDDM_VIRTUAL_TIMEOUT_MS')) {
        foreach ($scope in 'Machine', 'User', 'Process') {
            if ([Environment]::GetEnvironmentVariable($varName, $scope)) {
                [Environment]::SetEnvironmentVariable($varName, $null, $scope)
            }
        }
    }

    # Install Qualcomm Venus Media driver FIRST
    $mediaInf = Join-Path $Dir 'media\qcvenus8650.inf'
    if (Test-Path $mediaInf) {
        $oldMedia = @()
        $enumM = (pnputil /enum-drivers) -join "`n"
        foreach ($block in ($enumM -split "(?m)^\s*$")) {
            if ($block -match 'Original Name:\s+qcvenus8650\.inf' -and $block -match 'Published Name:\s+(oem\d+\.inf)') {
                $oldMedia += $Matches[1]
            }
        }
        Write-Host "Installing Qualcomm Video Accelerator driver ($mediaInf)..."
        pnputil /add-driver "$mediaInf" /install | Write-Host
        if ($LASTEXITCODE -notin 0, 3010, 259) { throw "pnputil (qcvenus8650) failed with code $LASTEXITCODE" }
        foreach ($oldM in $oldMedia) {
            Write-Host "Removing superseded media driver package $oldM ..."
            pnputil /delete-driver $oldM | Write-Host
        }
    }

    # Clear stale shader caches across user & system profiles (including DWM)
    foreach ($cacheRoot in @(
        "$env:LOCALAPPDATA\dxvk",
        "$env:LOCALAPPDATA\mesa_shader_cache",
        "$env:LOCALAPPDATA\mesa_shader_cache_sf",
        "$env:SystemRoot\System32\config\systemprofile\AppData\Local\dxvk",
        "$env:SystemRoot\ServiceProfiles\LocalService\AppData\Local\dxvk",
        "$env:SystemRoot\ServiceProfiles\NetworkService\AppData\Local\dxvk"
    )) {
        if (Test-Path $cacheRoot) {
            Remove-Item "$cacheRoot\*" -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    reg add "HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" /v TdrDelay /t REG_DWORD /d 10 /f | Out-Null
    reg add "HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" /v TdrDdiDelay /t REG_DWORD /d 20 /f | Out-Null

    $oldInfs = @()
    $enum = (pnputil /enum-drivers) -join "`n"
    foreach ($block in ($enum -split "(?m)^\s*$")) {
        if ($block -match 'Original Name:\s+qcdx8650\.inf' -and $block -match 'Published Name:\s+(oem\d+\.inf)') {
            $oldInfs += $Matches[1]
        }
    }

    $inf = Join-Path $Dir 'driver\qcdx8650.inf'
    pnputil /add-driver "$inf" /install | Write-Host
    $gpuRc = $LASTEXITCODE
    if ($gpuRc -notin 0, 3010, 259) { throw "pnputil failed with code $gpuRc" }
    if ($gpuRc -eq 3010) { $needReboot = $true }

    function Install-SystemDll([string]$src, [string]$dst) {
        if (-not (Test-Path -LiteralPath $src)) { return }
        if (Test-Path -LiteralPath $dst) {
            try {
                Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop
                Write-Host "Installed $dst"
                return
            } catch {
                $bak = "$dst.old"
                Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue
                Move-Item -LiteralPath $dst -Destination $bak -Force -ErrorAction SilentlyContinue
            }
        }
        Copy-Item -LiteralPath $src -Destination $dst -Force
        Write-Host "Installed $dst"
    }

    $drvDir = Join-Path $Dir 'driver'
    $sys32  = Join-Path $env:SystemRoot 'System32'
    $wow64  = Join-Path $env:SystemRoot 'SysWOW64'
    Install-SystemDll (Join-Path $drvDir 'qcvulkan_loader_arm64.dll')   (Join-Path $sys32 'qcvulkan_loader_arm64.dll')
    Install-SystemDll (Join-Path $drvDir 'qcvulkan_loader_arm64ec.dll') (Join-Path $sys32 'qcvulkan_loader_arm64ec.dll')
    Install-SystemDll (Join-Path $drvDir 'qcvulkan_loader.dll')         (Join-Path $sys32 'vulkan-1.dll')
    Install-SystemDll (Join-Path $drvDir 'qcvulkan_loader_x86.dll')     (Join-Path $wow64 'vulkan-1.dll')

    foreach ($stale in @('droidvm_vulkan_arm64.dll', 'droidvm_vulkan_arm64ec.dll')) {
        Remove-Item -LiteralPath (Join-Path $sys32 $stale) -Force -ErrorAction SilentlyContinue
    }

    foreach ($vkKey in @(
        'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers',
        'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers'
    )) {
        if (Test-Path $vkKey) {
            $props = (Get-Item $vkKey).Property | Where-Object {
                $_ -like '*virtio_wddm_rs*' -or $_ -like '*freedreno_icd*' -or $_ -like '*qcadreno_wddm*' -or $_ -like '*qcdx8650*' -or $_ -like '*qcvulkan_icd*'
            }
            foreach ($p in $props) {
                Remove-ItemProperty -Path $vkKey -Name $p -ErrorAction SilentlyContinue
            }
        }
    }

    if (-not $needReboot -and $gpuRc -eq 0) {
        Start-Sleep -Milliseconds 600
        $dwm = Get-Process -Name dwm -ErrorAction SilentlyContinue
        if ($dwm) {
            $dwm | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2
        }
        $disp = Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\VEN_17CB&DEV_8650*' }
        if ($disp -and $disp.Status -eq 'OK') {
            Write-Host 'Live GPU hot-restart succeeded (Display Status = OK). No reboot required.'
        } else {
            $needReboot = $true
        }
    }

    foreach ($oldInf in $oldInfs) {
        pnputil /delete-driver $oldInf | Write-Host
    }

    if ($needReboot) {
        Set-Content -Path $rebootFlag -Value '1' -Encoding ASCII
        Write-Host 'Done. Reboot is required.'
    } else {
        Write-Host 'Done. GPU driver restarted cleanly without reboot.'
    }
} finally { Stop-Transcript | Out-Null }
