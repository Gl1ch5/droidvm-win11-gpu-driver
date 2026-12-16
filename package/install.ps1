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

    # A test-signed kernel driver only loads with TESTSIGNING enabled.
    $bcd = (bcdedit /enum '{current}') -join "`n"
    if ($bcd -notmatch 'testsigning\s+Yes') {
        bcdedit /set testsigning on | Write-Host
        if ($LASTEXITCODE -ne 0) { throw 'bcdedit /set testsigning on failed (Secure Boot enabled?)' }
        Set-Content (Join-Path (Split-Path $log) 'testsigning-enabled-by-us') '1'
        $needReboot = $true
    }

    # Install VirtIO-Media VPU driver FIRST (before swapping the live WDDM GPU driver,
    # which can interrupt the hidden installer session on some builds).
    $mediaInf = Join-Path $Dir 'media\virtio_media.inf'
    if (Test-Path $mediaInf) {
        $oldMedia = @()
        $enumM = (pnputil /enum-drivers) -join "`n"
        foreach ($block in ($enumM -split "(?m)^\s*$")) {
            if ($block -match 'Original Name:\s+virtio_media\.inf' -and $block -match 'Published Name:\s+(oem\d+\.inf)') {
                $oldMedia += $Matches[1]
            }
        }
        Write-Host "Installing VirtIO-Media VPU driver ($mediaInf)..."
        pnputil /add-driver "$mediaInf" /install | Write-Host
        if ($LASTEXITCODE -notin 0, 3010, 259) { throw "pnputil (virtio_media) failed with code $LASTEXITCODE" }
        foreach ($oldM in $oldMedia) {
            Write-Host "Removing superseded media driver package $oldM ..."
            pnputil /delete-driver $oldM /force | Write-Host
        }
        if ($oldMedia.Count -gt 0) {
            pnputil /add-driver "$mediaInf" /install | Write-Host
            pnputil /scan-devices | Write-Host
        }
    }

    # Clear stale DXVK/Mesa shader caches across user & system profiles (including DWM)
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

    # Prevent 2s Windows TDR from resetting GPU during shader compilation
    reg add "HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" /v TdrDelay /t REG_DWORD /d 10 /f | Out-Null
    reg add "HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" /v TdrDdiDelay /t REG_DWORD /d 20 /f | Out-Null
    [Environment]::SetEnvironmentVariable('VDRM_WDDM_VIRTUAL_TIMEOUT_MS', '20000', 'Machine')
    # Optimize DXVK + Mesa/Turnip for Adreno tile-based GPU (GMEM tiler mode, GPL precompile,
    # cached dynamic constant/vertex/index buffers, 2-frame latency pipelining, single-file shader cache)
    $dxvkCacheDir = Join-Path $env:ProgramData 'DroidVM\dxvk-cache'
    New-Item -ItemType Directory -Force $dxvkCacheDir | Out-Null
    [Environment]::SetEnvironmentVariable('DXVK_STATE_CACHE', '1', 'Machine')
    [Environment]::SetEnvironmentVariable('DXVK_STATE_CACHE_PATH', $dxvkCacheDir, 'Machine')
    [Environment]::SetEnvironmentVariable('MESA_DISK_CACHE_SINGLE_FILE', '1', 'Machine')
    [Environment]::SetEnvironmentVariable('MESA_SHADER_CACHE_MAX_SIZE', '4G', 'Machine')
    [Environment]::SetEnvironmentVariable('DXVK_CONFIG', 'dxvk.tilerMode = True; dxvk.enableGraphicsPipelineLibrary = True; d3d11.cachedDynamicResources = cvi; dxgi.maxFrameLatency = 2', 'Machine')
    Write-Host 'Applied TDR timeout and Adreno DXVK/Mesa performance defaults.'

    # Record existing virtio_wddm_rs.inf packages BEFORE adding the new one.
    # Never /uninstall the live device first (which can leave PCI\VEN_1AF4&DEV_1050
    # unbound across reboot); stage & install the new INF first, then prune old
    # driver-store entries and re-install so Windows binds the new version cleanly.
    $oldInfs = @()
    $enum = (pnputil /enum-drivers) -join "`n"
    foreach ($block in ($enum -split "(?m)^\s*$")) {
        if ($block -match 'Original Name:\s+virtio_wddm_rs\.inf' -and $block -match 'Published Name:\s+(oem\d+\.inf)') {
            $oldInfs += $Matches[1]
        }
    }

    $inf = Join-Path $Dir 'driver\virtio_wddm_rs.inf'
    # Install once without /delete-driver /force or double /install:
    # force-deleting the old INF while DWM is mid-transition breaks live hot-reload.
    pnputil /add-driver "$inf" /install | Write-Host
    $gpuRc = $LASTEXITCODE
    # 0 = ok (live hot-swapped), 3010 = ok (reboot required), 259 = staged (no matching device)
    if ($gpuRc -notin 0, 3010, 259) { throw "pnputil failed with code $gpuRc" }
    if ($gpuRc -eq 3010) { $needReboot = $true }

    # Install Khronos Vulkan Loader (vulkan-1.dll) system-wide:
    # - System32\vulkan-1.dll (ARM64X pure forwarder -> droidvm_vulkan_arm64.dll / droidvm_vulkan_arm64ec.dll)
    #   serves both native ARM64 and emulated x64 Vulkan apps (plus Zink OpenGL-on-Vulkan).
    # - SysWOW64\vulkan-1.dll (x86) serves 32-bit x86 Vulkan apps.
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
    Install-SystemDll (Join-Path $drvDir 'droidvm_vulkan_arm64.dll')   (Join-Path $sys32 'droidvm_vulkan_arm64.dll')
    Install-SystemDll (Join-Path $drvDir 'droidvm_vulkan_arm64ec.dll') (Join-Path $sys32 'droidvm_vulkan_arm64ec.dll')
    Install-SystemDll (Join-Path $drvDir 'droidvm_vulkan.dll')         (Join-Path $sys32 'vulkan-1.dll')
    Install-SystemDll (Join-Path $drvDir 'droidvm_vulkan_x86.dll')     (Join-Path $wow64 'vulkan-1.dll')
    # Vulkan-Loader calls LoadLibrary without LOAD_WITH_ALTERED_SEARCH_PATH on the DriverStore
    # ARM64X forwarder vulkan_freedreno.dll, so its forwarded targets must be discoverable in System32
    # for both native ARM64 and x64 (ARM64EC) Vulkan & OpenCL (clvk) apps.
    Install-SystemDll (Join-Path $drvDir 'vulkan_freedreno_arm64.dll')   (Join-Path $sys32 'vulkan_freedreno_arm64.dll')
    Install-SystemDll (Join-Path $drvDir 'vulkan_freedreno_arm64ec.dll') (Join-Path $sys32 'vulkan_freedreno_arm64ec.dll')

    # Clean stale manual Khronos\Vulkan\Drivers entries pointing at superseded virtio_wddm_rs packages
    # so WDDM VulkanDriverName / VulkanDriverNameWow stay the single clean source (no duplicate GPUs).
    foreach ($vkKey in @(
        'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers',
        'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers'
    )) {
        if (Test-Path $vkKey) {
            $props = (Get-Item $vkKey).Property | Where-Object { $_ -like '*virtio_wddm_rs*' -or $_ -like '*freedreno_icd*' }
            foreach ($p in $props) {
                Remove-ItemProperty -Path $vkKey -Name $p -ErrorAction SilentlyContinue
                Write-Host "Pruned stale Vulkan registry entry: $vkKey\$p"
            }
        }
    }

    # Register clvk OpenCL 3.0 ICD (ARM64 + ARM64EC/x64 via ARM64X forwarder, plus x86 WoW64)
    # pointing at the active DriverStore package directory.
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
        foreach ($pair in @(
            @{ Key = 'HKLM:\SOFTWARE\Khronos\OpenCL\Vendors';            Dll = (Join-Path $storeDir 'clvk_virtio.dll') },
            @{ Key = 'HKLM:\SOFTWARE\WOW6432Node\Khronos\OpenCL\Vendors'; Dll = (Join-Path $storeDir 'clvk_virtio_x86.dll') }
        )) {
            if (-not (Test-Path -LiteralPath $pair.Dll)) { continue }
            if (-not (Test-Path $pair.Key)) { New-Item -Path $pair.Key -Force | Out-Null }
            $stale = (Get-Item $pair.Key).Property | Where-Object { $_ -like '*virtio_wddm_rs*' -or $_ -like '*clvk_virtio*' }
            foreach ($s in $stale) {
                if ($s -ine $pair.Dll) { Remove-ItemProperty -Path $pair.Key -Name $s -ErrorAction SilentlyContinue }
            }
            New-ItemProperty -Path $pair.Key -Name $pair.Dll -PropertyType DWord -Value 0 -Force | Out-Null
            Write-Host "Registered OpenCL ICD: $($pair.Key)\$($pair.Dll)"
        }
    }

    # Live GPU hot-restart recovery: spawn a fresh dwm.exe so Windows drops any cached
    # UMD modules from the superseded DriverStore directory and re-issues SET_SCANOUT
    # on the newly started WDDM driver.
    if (-not $needReboot -and $gpuRc -eq 0) {
        Start-Sleep -Milliseconds 600
        $dwm = Get-Process -Name dwm -ErrorAction SilentlyContinue
        if ($dwm) {
            Write-Host 'Restarting Desktop Window Manager (dwm.exe) to bind new GPU UMD...'
            $dwm | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2
        }
        $disp = Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\VEN_1AF4&DEV_1050*' }
        if ($disp -and $disp.Status -eq 'OK') {
            Write-Host 'Live GPU hot-restart succeeded (Display Status = OK). No reboot required.'
        } else {
            Write-Host "Display status after live swap: $($disp.Status) - requesting reboot."
            $needReboot = $true
        }
    }

    # Prune superseded OEM INFs WITHOUT /force (only removes truly unused packages).
    foreach ($oldInf in $oldInfs) {
        Write-Host "Pruning unused superseded driver package $oldInf ..."
        pnputil /delete-driver $oldInf | Write-Host
    }

    if ($needReboot) {
        Set-Content -Path $rebootFlag -Value '1' -Encoding ASCII
        Write-Host 'Done. Reboot is required.'
    } else {
        Write-Host 'Done. GPU driver restarted cleanly without reboot.'
    }
} finally { Stop-Transcript | Out-Null }
