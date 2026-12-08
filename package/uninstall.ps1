# Qualcomm Adreno GPU driver rollback (run elevated).
$ErrorActionPreference = 'Continue'
$state = Join-Path $env:ProgramData 'Qualcomm-Adreno'
New-Item -ItemType Directory -Force $state | Out-Null
Start-Transcript -Path (Join-Path $state 'uninstall.log') -Append | Out-Null

$drivers = Get-WindowsDriver -Online | Where-Object {
    $_.OriginalFileName -like '*\qcdx8650.inf' -or $_.OriginalFileName -like '*\qcvenus8650.inf' -or
    $_.OriginalFileName -like '*\qcadreno_wddm.inf' -or $_.OriginalFileName -like '*\qcvenus_media.inf' -or
    $_.OriginalFileName -like '*\virtio_wddm_rs.inf' -or $_.OriginalFileName -like '*\virtio_media.inf'
}
foreach ($d in $drivers) {
    Write-Host "Removing $($d.Driver) ($($d.OriginalFileName))"
    pnputil /delete-driver $d.Driver /uninstall /force | Write-Host
}

foreach ($vkDll in @(
    (Join-Path $env:SystemRoot 'System32\vulkan-1.dll'),
    (Join-Path $env:SystemRoot 'System32\qcvulkan_loader_arm64.dll'),
    (Join-Path $env:SystemRoot 'System32\qcvulkan_loader_arm64ec.dll'),
    (Join-Path $env:SystemRoot 'SysWOW64\vulkan-1.dll')
)) {
    if (Test-Path -LiteralPath $vkDll) {
        Remove-Item -LiteralPath $vkDll -Force -ErrorAction SilentlyContinue
    }
}

Write-Host 'Rollback finished. Reboot is required.'
Stop-Transcript | Out-Null
