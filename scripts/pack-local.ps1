# Local counterpart of package.ps1 for quick KMD/UMD iterations: packs the
# binaries built into this repo's .\out\ (by scripts\local-build.ps1 / local-build.sh)
# into DroidVM-GPU-driver.zip, test-signed with a persistent local certificate.
# User-mode DLLs not present in .\out\ are reused from the newest GitHub release.
# No WSL path access is performed.
#
# usage: pwsh scripts\pack-local.ps1 [-Bin out] [-Out dist-local] [-Repo owner/repo]
param(
    [string]$Bin = 'out',
    [string]$Out = 'dist-local',
    # UMDs come from this repo's newest release when not built locally (default: origin remote)
    [string]$Repo = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

$a64 = Join-Path $root (Join-Path $Bin 'arm64')
$ecLocal = Join-Path $root (Join-Path $Bin 'arm64ec')
if (-not (Test-Path "$a64\virtio_wddm_rs.sys")) {
    throw "no KMD in ${a64}: run scripts\local-build.ps1 first"
}

$env_ = @{}
Get-Content versions.env | Where-Object { $_ -match '^\s*([A-Z_]+)=(.*)$' } | ForEach-Object {
    $env_[$Matches[1]] = $Matches[2].Trim()
}

$cache = Join-Path $env:LOCALAPPDATA 'droidvm-gpu-local'
New-Item -ItemType Directory -Force $cache | Out-Null

# ---- version: 20.15.100.N, a counter kept in the cache (install.ps1 removes every
# older virtio_wddm_rs package, so ordering against CI builds does not matter)
$counterFile = Join-Path $cache 'counter.txt'
$n = if (Test-Path $counterFile) { [int](Get-Content $counterFile) + 1 } else { 1 }
Set-Content $counterFile $n
$version = "20.15.100.$n"

# ---- tools (all resolved on Windows, no WSL access)
$inf2catDir = Join-Path $cache 'inf2cat'
if (-not (Test-Path "$inf2catDir\Inf2Cat.exe")) {
    $kitExe = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter Inf2Cat.exe -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
    if ($kitExe) {
        Copy-Item $kitExe.Directory.FullName $inf2catDir -Recurse
    } else {
        $v = $env_['NUGET_VER']
        $tmpNuget = Join-Path $cache "wdk-nuget-$v"
        $zipPath = Join-Path $cache "wdk-$v.zip"
        Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/microsoft.windows.wdk.x64/$v/microsoft.windows.wdk.x64.$v.nupkg" -OutFile $zipPath
        Expand-Archive $zipPath $tmpNuget -Force
        Remove-Item $zipPath -Force
        $exe = Get-ChildItem $tmpNuget -Recurse -Filter Inf2Cat.exe | Select-Object -First 1
        if (-not $exe) { throw "Inf2Cat.exe not found in WDK NuGet $v" }
        Copy-Item $exe.Directory.FullName $inf2catDir -Recurse
        Remove-Item -Recurse -Force $tmpNuget
    }
}
$inf2cat = Join-Path $inf2catDir 'Inf2Cat.exe'
$signtool = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter signtool.exe |
    Where-Object FullName -match '\\x64\\' | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $signtool) { throw 'signtool.exe not found (install the Windows SDK signing tools)' }

# ---- persistent local test certificate (same subject as CI builds)
$pfx = Join-Path $cache 'sign.pfx'
$pwFile = Join-Path $cache 'sign.pw'
if (-not (Test-Path $pfx)) {
    $pw = [guid]::NewGuid().ToString()
    $cert = New-SelfSignedCertificate -Subject 'CN=DroidVM GPU Test (unofficial build)' -Type CodeSigningCert `
        -KeyUsage DigitalSignature -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 `
        -NotAfter (Get-Date).AddYears(5) -CertStoreLocation Cert:\CurrentUser\My
    Export-PfxCertificate -Cert $cert -FilePath $pfx -Password (ConvertTo-SecureString $pw -AsPlainText -Force) | Out-Null
    Set-Content $pwFile $pw
}
$pw = (Get-Content $pwFile).Trim()
$cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($pfx, $pw)
function Sign($files) {
    & $signtool.FullName sign /q /fd SHA256 /f $pfx /p $pw $files
    if ($LASTEXITCODE) { throw "signtool failed on $files" }
}

# ---- stage
$stage = Join-Path $root 'stage-local'; $drv = Join-Path $stage 'driver'; $media = Join-Path $stage 'media'
Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $drv | Out-Null

# Check if we need to download the latest release for missing UMD DLLs
$umdNames = @('dx11um_virtio', 'dx12um_virtio', 'vulkan_freedreno', 'droidvm_vulkan')
$needPrev = ($umdNames | Where-Object { -not (Test-Path "$a64\$_.dll") }).Count -gt 0
$prevTag = 'local'
$prevDrv = $null
if ($needPrev) {
    if (-not $Repo) { $Repo = ((git remote get-url origin) -replace '^.*github\.com[:/]', '' -replace '\.git$', '').Trim() }
    $prevDir = Join-Path $cache 'prev'
    # Pick the newest driver release (skip host-* releases)
    $releases = (gh release list -R $Repo -L 20 --json tagName | ConvertFrom-Json)
    $prevTag = ($releases | Where-Object { $_.tagName -like 'build-*' } | Select-Object -First 1 -ExpandProperty tagName)
    if (-not $prevTag) {
        $prevTag = ($releases | Select-Object -First 1 -ExpandProperty tagName)
    }
    if (-not $prevTag) { throw "No releases found in $Repo" }
    if (-not (Test-Path "$prevDir\$prevTag\driver")) {
        Remove-Item -Recurse -Force $prevDir -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force "$prevDir\$prevTag" | Out-Null
        gh release download $prevTag -R $Repo -p DroidVM-GPU-driver.zip -D "$prevDir\$prevTag"
        Expand-Archive "$prevDir\$prevTag\DroidVM-GPU-driver.zip" "$prevDir\$prevTag"
    }
    $prevDrv = "$prevDir\$prevTag\driver"
}

# ---- Native ARM64 UMDs (local out\arm64 takes priority over release)
foreach ($f in $umdNames) {
    if (Test-Path "$a64\$f.dll") {
        Copy-Item "$a64\$f.dll" (Join-Path $drv "$f.dll")
    } elseif ($prevDrv -and ($f -in 'dx11um_virtio', 'dx12um_virtio') -and (Test-Path "$prevDrv\${f}_arm64.dll")) {
        # Release already uses ARM64X forwarders: native ARM64 UMD is *_arm64.dll
        Copy-Item "$prevDrv\${f}_arm64.dll" (Join-Path $drv "$f.dll")
    } elseif ($prevDrv -and (Test-Path "$prevDrv\$f.dll")) {
        Copy-Item "$prevDrv\$f.dll" (Join-Path $drv "$f.dll")
    } else {
        throw "missing UMD $f.dll in both $a64 and $prevDrv"
    }
}
Copy-Item "$a64\virtio_wddm_rs.sys" $drv
Copy-Item package\freedreno_icd.aarch64.json $drv

$inf = Get-Content package\virtio_wddm_rs.inx -Raw
$inf = $inf.Replace('%%BUILDDATE%%', (Get-Date).ToUniversalTime().ToString('MM/dd/yyyy')).Replace('%%VERSION%%', $version)

# ---- ARM64EC + ARM64X forwarders (local out\arm64ec takes priority; otherwise reuse from release)
$ecSource = $null
if (Test-Path "$ecLocal\dx11um_virtio_arm64x.dll") {
    $ecSource = $ecLocal
} elseif ($prevDrv -and (Test-Path "$prevDrv\dx11um_virtio_arm64ec.dll")) {
    $ecStage = Join-Path $stage 'ec-from-prev'
    New-Item -ItemType Directory -Force $ecStage | Out-Null
    foreach ($f in $umdNames) {
        Copy-Item "$prevDrv\${f}_arm64ec.dll" $ecStage
    }
    foreach ($f in 'dx11um_virtio', 'dx12um_virtio') {
        Copy-Item "$prevDrv\$f.dll" (Join-Path $ecStage "${f}_arm64x.dll")
    }
    $ecSource = $ecStage
}
if ($ecSource -and (Test-Path 'package\bin-arm64ec.ps1')) {
    $inf = & 'package\bin-arm64ec.ps1' -Inf $inf -Bin $ecSource -Driver $drv
}

[IO.File]::WriteAllText((Join-Path $drv 'virtio_wddm_rs.inf'), $inf.Replace("`r`n", "`n").Replace("`n", "`r`n"), [Text.Encoding]::ASCII)

Sign (Get-ChildItem $drv -Include *.sys, *.dll -Recurse).FullName
& $inf2cat /driver:$drv /os:10_GE_ARM64 /uselocaltime | Out-Null
if ($LASTEXITCODE) { throw 'Inf2Cat failed' }
Sign (Join-Path $drv 'virtio_wddm_rs.cat')

if (Test-Path "$a64\virtio_media.sys") {
    New-Item -ItemType Directory -Force $media | Out-Null
    Copy-Item "$a64\virtio_media.sys" $media
    $minf = (Get-Content "$a64\virtio_media.inf") |
        Where-Object { $_ -notmatch '^\s*mft_\w+\.dll' } |
        ForEach-Object { $_ -replace ',\s*VirtioMedia_Mft_AddReg', '' }
    [IO.File]::WriteAllText((Join-Path $media 'virtio_media.inf'), (($minf -join "`r`n") + "`r`n"), [Text.Encoding]::ASCII)
    Sign (Join-Path $media 'virtio_media.sys')
    & $inf2cat /driver:$media /os:10_GE_ARM64 /uselocaltime | Out-Null
    if ($LASTEXITCODE) { throw 'Inf2Cat (media) failed' }
    Sign (Join-Path $media 'virtio_media.cat')
}

$cer = Join-Path $stage 'DroidVM-GPU-Test.cer'
[IO.File]::WriteAllBytes($cer, $cert.Export([Security.Cryptography.X509Certificates.X509ContentType]::Cert))

New-Item -ItemType Directory -Force $Out | Out-Null
$zip = Join-Path (Resolve-Path $Out) 'DroidVM-GPU-driver.zip'
Remove-Item $zip -ErrorAction SilentlyContinue
$items = @($drv, $cer, 'package\install.ps1', 'package\uninstall.ps1')
if (Test-Path $media) { $items += $media }
Compress-Archive -Path $items -DestinationPath $zip
Remove-Item -Recurse -Force $stage
if ($needPrev) {
    "$version  UMDs from $Repo $prevTag"
} else {
    "$version  UMDs from local $Bin"
}
"$zip  $((Get-FileHash $zip).Hash.ToLower())"
