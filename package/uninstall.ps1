# DroidVM GPU driver (unofficial build) - rollback, run elevated.
# Removes the driver package (Windows falls back to Microsoft Basic Display
# Adapter), the test certificate and, if we enabled it, TESTSIGNING.
$ErrorActionPreference = 'Continue'
$state = Join-Path $env:ProgramData 'DroidVM-GPU'
New-Item -ItemType Directory -Force $state | Out-Null
Start-Transcript -Path (Join-Path $state 'uninstall.log') -Append | Out-Null

$drivers = Get-WindowsDriver -Online | Where-Object { $_.OriginalFileName -like '*\virtio_wddm_rs.inf' -or $_.OriginalFileName -like '*\virtio_media.inf' }
foreach ($d in $drivers) {
    Write-Host "Removing $($d.Driver) ($($d.OriginalFileName))"
    pnputil /delete-driver $d.Driver /uninstall /force | Write-Host
}
if (-not $drivers) { Write-Host 'Driver package not found (already removed?)' }

foreach ($store in 'Root', 'TrustedPublisher') {
    Get-ChildItem "Cert:\LocalMachine\$store" | Where-Object { $_.Subject -eq 'CN=DroidVM GPU Test (unofficial build)' } |
        ForEach-Object { Write-Host "Removing certificate $($_.Thumbprint) from $store"; Remove-Item $_.PSPath }
}

$flag = Join-Path $state 'testsigning-enabled-by-us'
if (Test-Path $flag) {
    bcdedit /set testsigning off | Write-Host
    Remove-Item $flag
}

foreach ($vkDll in @(
    (Join-Path $env:SystemRoot 'System32\vulkan-1.dll'),
    (Join-Path $env:SystemRoot 'System32\droidvm_vulkan_arm64.dll'),
    (Join-Path $env:SystemRoot 'System32\droidvm_vulkan_arm64ec.dll'),
    (Join-Path $env:SystemRoot 'System32\vulkan_freedreno_arm64.dll'),
    (Join-Path $env:SystemRoot 'System32\vulkan_freedreno_arm64ec.dll'),
    (Join-Path $env:SystemRoot 'SysWOW64\vulkan-1.dll')
)) {
    if (Test-Path -LiteralPath $vkDll) {
        Remove-Item -LiteralPath $vkDll -Force -ErrorAction SilentlyContinue
        Write-Host "Removed $vkDll"
    }
}

foreach ($clKey in @(
    'HKLM:\SOFTWARE\Khronos\OpenCL\Vendors',
    'HKLM:\SOFTWARE\WOW6432Node\Khronos\OpenCL\Vendors'
)) {
    if (Test-Path $clKey) {
        $props = (Get-Item $clKey).Property | Where-Object { $_ -like '*virtio_wddm_rs*' -or $_ -like '*clvk_virtio*' }
        foreach ($p in $props) {
            Remove-ItemProperty -Path $clKey -Name $p -ErrorAction SilentlyContinue
            Write-Host "Removed OpenCL ICD entry: $clKey\$p"
        }
    }
}

Write-Host 'Rollback finished. Reboot is required.'
Stop-Transcript | Out-Null
