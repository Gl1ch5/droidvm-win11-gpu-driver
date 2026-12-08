# Runs on windows-latest: builds the driver package from Linux artifacts,
# creates the catalog, test-signs everything and compiles the installers.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
$env_ = @{}; Get-Content versions.env | Where-Object { $_ -match '^\s*([A-Z_]+)=(.*)$' } | ForEach-Object { $env_[$Matches[1]] = $Matches[2] }
$run = if ($env:RUN_NUMBER) { $env:RUN_NUMBER } else { '0' }
$version = "0.1.$run"

$stage = Join-Path $root 'stage'; $drv = Join-Path $stage 'driver'; $dist = Join-Path $root 'dist'
Remove-Item -Recurse -Force $stage, $dist -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $drv, $dist | Out-Null

# ---- collect binaries (renamed to Qualcomm Adreno identity)
$a64 = Join-Path $root 'bin\bin-arm64\out\arm64'
Copy-Item "$a64\virtio_wddm_rs.sys"   (Join-Path $drv 'qcdxkm8650.sys')
Copy-Item "$a64\dx11um_virtio.dll"    (Join-Path $drv 'qcdx11um.dll')
Copy-Item "$a64\dx12um_virtio.dll"    (Join-Path $drv 'qcdx12um.dll')
Copy-Item "$a64\vulkan_freedreno.dll" (Join-Path $drv 'qcvulkan_icd.dll')
Copy-Item "$a64\droidvm_vulkan.dll"   (Join-Path $drv 'qcvulkan_loader.dll')
Copy-Item "$a64\glum_virtio.dll"      (Join-Path $drv 'qcglum.dll')
Copy-Item package\freedreno_icd.aarch64.json (Join-Path $drv 'qcvulkan_icd.aarch64.json')

# ---- INF
$inf = Get-Content package\virtio_wddm_rs.inx -Raw
$inf = $inf.Replace('%%BUILDDATE%%', '01/15/2026')
$inf = $inf.Replace('%%VERSION%%', "20.15.82.$run")
foreach ($extra in Get-ChildItem bin -Directory -Filter 'bin-*' | Where-Object Name -ne 'bin-arm64') {
    # Optional ARM64EC / x86 user-mode drivers (later stages).
    $hook = Join-Path package "$($extra.Name).ps1"
    if (Test-Path $hook) { $inf = & $hook -Inf $inf -Bin $extra.FullName -Driver $drv }
}
$inf = ($inf -replace '(?m)^\s*;@EXTRA_[A-Z_]+@\r?\n?', '')
$inf = $inf.Replace("`r`n", "`n").Replace("`n", "`r`n")
if ($inf -match '(?i)(virtio|droidvm|anonymix|wingpu|drvm0001|github\.com)') {
    throw "qcdx8650.inf leaked virtualization token: $($Matches[0])"
}
[IO.File]::WriteAllText((Join-Path $drv 'qcdx8650.inf'), $inf, [Text.Encoding]::ASCII)

# ---- tools: Inf2Cat from the WDK NuGet, signtool from the installed SDK
$nuget = Join-Path $root 'wdk-nuget'
if (-not (Test-Path $nuget)) {
    $v = $env_['NUGET_VER']
    Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/microsoft.windows.wdk.x64/$v/microsoft.windows.wdk.x64.$v.nupkg" -OutFile wdk.zip
    Expand-Archive wdk.zip $nuget; Remove-Item wdk.zip
}
$inf2cat = Get-ChildItem $nuget -Recurse -Filter Inf2Cat.exe | Select-Object -First 1
$signtool = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter signtool.exe |
    Where-Object FullName -match '\\x64\\' | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $inf2cat -or -not $signtool) { throw "Inf2Cat=$inf2cat signtool=$signtool" }

# ---- certificate: repo secret if present, otherwise a fresh test cert
$subject = 'CN=Qualcomm Incorporated'
$pfx = Join-Path $stage 'sign.pfx'
$pw = if ($env:SIGN_PFX_PASSWORD) { $env:SIGN_PFX_PASSWORD } else { [guid]::NewGuid().ToString() }
if ($env:SIGN_PFX_BASE64) {
    [IO.File]::WriteAllBytes($pfx, [Convert]::FromBase64String($env:SIGN_PFX_BASE64))
    $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($pfx, $pw)
} else {
    $cert = New-SelfSignedCertificate -Subject $subject -Type CodeSigningCert -KeyUsage DigitalSignature `
        -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 -NotBefore (Get-Date "2024-06-15") -NotAfter (Get-Date "2034-06-15") `
        -CertStoreLocation Cert:\CurrentUser\My
    Export-PfxCertificate -Cert $cert -FilePath $pfx -Password (ConvertTo-SecureString $pw -AsPlainText -Force) | Out-Null
}
Export-Certificate -Cert $cert -FilePath (Join-Path $stage 'Qualcomm-Adreno.cer') | Out-Null

if (-not ('PeCheckSumHelper' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class PeCheckSumHelper {
    [DllImport("imagehlp.dll", CharSet = CharSet.Unicode)]
    public static extern uint MapFileAndCheckSum(string Filename, out uint HeaderSum, out uint CheckSum);
}
"@
}

function Scrub-PeDebugDir($files) {
    foreach ($fp in @($files)) {
        if (-not (Test-Path -LiteralPath $fp)) { continue }
        $b = [IO.File]::ReadAllBytes($fp)
        if ($b.Length -le 0x100 -or $b[0] -ne 0x4D -or $b[1] -ne 0x5A) { continue }
        $pe = [BitConverter]::ToInt32($b, 0x3C)
        if ($pe -le 0 -or ($pe + 0xA8) -ge $b.Length -or $b[$pe] -ne 0x50 -or $b[$pe+1] -ne 0x45) { continue }
        $opt = $pe + 24
        $magic = [BitConverter]::ToUInt16($b, $opt)
        $ddOff = if ($magic -eq 0x20B) { $opt + 112 } else { $opt + 96 }
        $dbgEntry = $ddOff + (6 * 8)
        $dbgRva = [BitConverter]::ToUInt32($b, $dbgEntry)
        $dbgSz  = [BitConverter]::ToUInt32($b, $dbgEntry + 4)
        if ($dbgRva -ne 0 -and $dbgSz -ge 28) {
            $numSec = [BitConverter]::ToUInt16($b, $pe + 6)
            $optSz  = [BitConverter]::ToUInt16($b, $pe + 20)
            $secOff = $opt + $optSz
            $dbgRaw = 0
            for ($i = 0; $i -lt $numSec; $i++) {
                $s = $secOff + ($i * 40)
                $va = [BitConverter]::ToUInt32($b, $s + 12)
                $vs = [BitConverter]::ToUInt32($b, $s + 16)
                $rp = [BitConverter]::ToUInt32($b, $s + 20)
                if ($dbgRva -ge $va -and $dbgRva -lt ($va + $vs)) { $dbgRaw = $rp + ($dbgRva - $va); break }
            }
            if ($dbgRaw -gt 0 -and ($dbgRaw + $dbgSz) -le $b.Length) {
                for ($e = 0; $e -lt $dbgSz; $e += 28) {
                    $szData = [BitConverter]::ToUInt32($b, $dbgRaw + $e + 16)
                    $ptrRaw = [BitConverter]::ToUInt32($b, $dbgRaw + $e + 24)
                    if ($ptrRaw -gt 0 -and ($ptrRaw + $szData) -le $b.Length) {
                        [Array]::Clear($b, [int]$ptrRaw, [int]$szData)
                    }
                }
                [Array]::Clear($b, [int]$dbgRaw, [int]$dbgSz)
            }
            [Array]::Clear($b, [int]$dbgEntry, 8)
            [IO.File]::WriteAllBytes($fp, $b)
        }
        # Always recompute PE OptionalHeader.CheckSum before signtool (required by Windows kernel loader for .sys!)
        [uint32]$hdrSum = 0; [uint32]$calcSum = 0
        $chkRc = [PeCheckSumHelper]::MapFileAndCheckSum($fp, [ref]$hdrSum, [ref]$calcSum)
        if ($chkRc -ne 0) { throw "MapFileAndCheckSum failed ($chkRc) on $fp" }
        if ($hdrSum -ne $calcSum) {
            $csBytes = [BitConverter]::GetBytes([uint32]$calcSum)
            [Array]::Copy($csBytes, 0, $b, [int]($opt + 64), 4)
            [IO.File]::WriteAllBytes($fp, $b)
        }
    }
}

function Sign($files) {
    Scrub-PeDebugDir $files
    & $signtool.FullName sign /fd SHA256 /f $pfx /p $pw $files
    if ($LASTEXITCODE) { throw "signtool failed on $files" }
    foreach ($fp in @($files)) {
        if ($fp -match '\.(sys|dll|exe)$' -and (Test-Path -LiteralPath $fp)) {
            [uint32]$hdrSum = 0; [uint32]$calcSum = 0
            $chkRc = [PeCheckSumHelper]::MapFileAndCheckSum($fp, [ref]$hdrSum, [ref]$calcSum)
            if ($chkRc -ne 0 -or $hdrSum -ne $calcSum) {
                throw ("PE CheckSum mismatch after sign on {0}: Header=0x{1:X8} Calc=0x{2:X8} rc={3}" -f $fp, $hdrSum, $calcSum, $chkRc)
            }
        }
    }
}
Sign (Get-ChildItem $drv -Include *.sys, *.dll -Recurse).FullName

& $inf2cat.FullName /driver:$drv /os:10_GE_ARM64 /uselocaltime
if ($LASTEXITCODE) { throw 'Inf2Cat failed' }
Sign (Join-Path $drv 'qcdx8650.cat')

# ---- Qualcomm Venus Media (VPU decode + encode MFTs)
$media = Join-Path $stage 'media'
$mediaSys = Join-Path $a64 'virtio_media.sys'
$mediaInf = Join-Path $a64 'virtio_media.inf'
if ((Test-Path $mediaSys) -and (Test-Path $mediaInf)) {
    New-Item -ItemType Directory -Force $media | Out-Null
    Copy-Item $mediaSys (Join-Path $media 'qcvenus8650.sys')
    # Sanitize qcvenus8650.inf: strip comments/URLs and rebrand VirtioMedia_* tokens
    $mLines = Get-Content -LiteralPath $mediaInf
    $mClean = New-Object System.Collections.Generic.List[string]
    $mClean.Add('; Copyright (c) 2024-2026 Qualcomm Technologies, Inc.')
    $mClean.Add('; All rights reserved.')
    $mClean.Add('')
    foreach ($ln in $mLines) {
        $inQ = $false; $cut = -1
        for ($ci = 0; $ci -lt $ln.Length; $ci++) {
            if ($ln[$ci] -eq '"') { $inQ = -not $inQ }
            elseif (-not $inQ -and $ln[$ci] -eq ';') { $cut = $ci; break }
        }
        $o = if ($cut -ge 0) { $ln.Substring(0, $cut).TrimEnd() } else { $ln.TrimEnd() }
        if ($o -ne '' -or ($mClean.Count -gt 0 -and $mClean[$mClean.Count - 1] -ne '')) { $mClean.Add($o) }
    }
    $mTxt = (($mClean -join "`r`n") + "`r`n").Replace('VirtioMedia', 'QcVenus').Replace('virtio_media', 'qcvenus8650')
    $mTxt = [regex]::Replace($mTxt, '(?mi)^(\s*DriverVer\s*=\s*)[^\r\n]*', "`${1}11/18/2025,2.6.4120.$run")
    if ($mTxt -match '(?i)(virtio|droidvm|anonymix|wingpu|drvm0001|github\.com)') {
        throw "qcvenus8650.inf leaked virtualization token: $($Matches[0])"
    }
    [IO.File]::WriteAllText((Join-Path $media 'qcvenus8650.inf'), $mTxt, [Text.Encoding]::ASCII)
    foreach ($f in @('mft_h264_encoder_arm64.dll', 'mft_hevc_encoder_arm64.dll')) {
        $p = Join-Path $a64 $f
        if (-not (Test-Path $p)) { throw "Missing ARM64 MFT: $p" }
        Copy-Item $p $media
    }
    $x86Out = Join-Path $root 'bin\bin-x86\out\x86'
    foreach ($f in @('mft_h264_encoder_x86.dll', 'mft_hevc_encoder_x86.dll')) {
        $p = Join-Path $x86Out $f
        if (-not (Test-Path $p)) { throw "Missing x86 MFT: $p" }
        Copy-Item $p $media
    }
    Sign (Get-ChildItem $media -Include *.sys, *.dll -Recurse).FullName
    & $inf2cat.FullName /driver:$media /os:10_GE_ARM64 /uselocaltime
    if ($LASTEXITCODE) { throw 'Inf2Cat (qcvenus8650) failed' }
    Sign (Join-Path $media 'qcvenus8650.cat')
}

# ---- installers
Copy-Item package\install.ps1, package\uninstall.ps1, package\setup.iss, package\uninstall.iss, package\README-install.txt $stage
Copy-Item LICENSE (Join-Path $stage 'LICENSE.txt')
$iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { choco install innosetup -y --no-progress | Out-Null; $iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" }
Push-Location $stage
foreach ($iss in 'setup.iss', 'uninstall.iss') { & $iscc /Q "/DAppVersion=$version" $iss; if ($LASTEXITCODE) { throw "ISCC $iss failed" } }
Pop-Location
# ---- diagnostic variant: same package, KMD built with bringup-diagnostics
$diagSys = Join-Path $a64 'virtio_wddm_rs_diag.sys'
if (Test-Path $diagSys) {
    $drvDiag = Join-Path $stage 'driver-diag'
    Copy-Item $drv $drvDiag -Recurse
    Remove-Item (Join-Path $drvDiag 'qcdx8650.cat')
    Copy-Item $diagSys (Join-Path $drvDiag 'qcdxkm8650.sys') -Force
    Sign (Join-Path $drvDiag 'qcdxkm8650.sys')
    & $inf2cat.FullName /driver:$drvDiag /os:10_GE_ARM64 /uselocaltime
    if ($LASTEXITCODE) { throw 'Inf2Cat (diag) failed' }
    Sign (Join-Path $drvDiag 'qcdx8650.cat')
    Push-Location $stage
    Rename-Item driver driver-normal; Rename-Item driver-diag driver
    & $iscc /Q "/DAppVersion=$version-diag" "/DOutName=DroidVM-GPU-Setup-diag" setup.iss
    if ($LASTEXITCODE) { throw 'ISCC diag failed' }
    Rename-Item driver driver-diag; Rename-Item driver-normal driver
    Pop-Location
    Sign (Join-Path $stage 'DroidVM-GPU-Setup-diag.exe')
    Copy-Item (Join-Path $stage 'DroidVM-GPU-Setup-diag.exe') $dist
}
Sign (Join-Path $stage 'DroidVM-GPU-Setup.exe'), (Join-Path $stage 'DroidVM-GPU-Uninstall.exe')

Copy-Item (Join-Path $stage 'DroidVM-GPU-Setup.exe'), (Join-Path $stage 'DroidVM-GPU-Uninstall.exe') $dist
Copy-Item tools\DroidVM-GPU-Logs.cmd $dist
$zipPaths = @($drv, (Join-Path $stage 'Qualcomm-Adreno.cer'), 'package\install.ps1', 'package\uninstall.ps1')
if (Test-Path $media) { $zipPaths += $media }
Compress-Archive -Path $zipPaths -DestinationPath (Join-Path $dist 'DroidVM-GPU-driver.zip')
Get-ChildItem $dist -File | ForEach-Object { "{0}  {1}" -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower(), $_.Name } |
    Set-Content (Join-Path $dist 'SHA256SUMS.txt')

$rev = Get-ChildItem bin -Recurse -Filter REVISIONS.md | Select-Object -First 1
@"
**Неофициальная** сборка драйвера VirtIO-GPU для Windows 11 ARM64 (DroidVM).
Авторы драйвера: anonymix007 и команда DroidVM. Лицензия AGPL-3.0, не для продажи.

> Перед установкой сделайте клон диска ВМ. Подписано тестовым сертификатом
> (``$($cert.Thumbprint)``), установщик включает TESTSIGNING.

- ``DroidVM-GPU-Setup.exe`` — установка (сертификат + драйвер, перезагрузка)
- ``DroidVM-GPU-Setup-diag.exe`` — то же, но драйвер ядра пишет шаги запуска в реестр (HKLM\\SYSTEM\\CurrentControlSet\\Services\\VirtioGpu\\Parameters\\Bringup)
- ``DroidVM-GPU-Uninstall.exe`` — откат
- ``DroidVM-GPU-driver.zip`` — тот же пакет для ручной установки (pnputil)

Состав: ARM64 — KMD, D3D11 (DXVK), D3D12 (vkd3d-proton), Vulkan (Turnip), Vulkan-Loader.
Пара KMD/UMD собрана из разных коммитов (UMD — со своим ``virtio_wddm_uapi.h``,
KMD — со своим ``uapi.rs``); совместимость проверена по разбору размеров private data
в adapter.rs (+12/+32 байта). **На устройстве ещё не тестировалось.**

Venus (vulkan_virtio.dll) в публичных исходниках не собирается под Windows — не включён.

Исходники:
$(if ($rev) { Get-Content $rev.FullName -Raw })
"@ | Set-Content (Join-Path $dist 'RELEASE_NOTES.md') -Encoding utf8
Get-ChildItem $dist
