# Local counterpart of package.ps1 for quick KMD iterations: packs the KMD built
# in WSL (scripts/local-kmd.sh) into DroidVM-GPU-driver.zip, test-signed with a
# persistent local certificate. User-mode DLLs come from the newest release.
# No installers: install the zip with package\install.ps1 like a release zip.
#
# usage: pwsh scripts\pack-local.ps1 [-Distro Ubuntu-26.04] [-Out dist-local]
param(
    [string]$Distro = 'Ubuntu-26.04',
    [string]$WslRepo = '~/dvm/drv',
    [string]$Out = 'dist-local',
    # UMDs come from this repo's newest release (default: the origin remote)
    [string]$Repo = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

$home_ = (wsl -d $Distro -- bash -c 'echo $HOME').Trim()
$repoLinux = $WslRepo -replace '^~', $home_
$unc = "\\wsl.localhost\$Distro" + ($repoLinux -replace '/', '\')
$a64 = Join-Path $unc 'out\arm64'
if (-not (Test-Path "$a64\virtio_wddm_rs.sys")) { throw "no KMD in ${a64}: run scripts/local-kmd.sh in WSL first" }

$cache = Join-Path $env:LOCALAPPDATA 'droidvm-gpu-local'
New-Item -ItemType Directory -Force $cache | Out-Null

# ---- version: 20.15.100.N, a counter kept in the cache (install.ps1 removes every
# older virtio_wddm_rs package, so ordering against CI builds does not matter)
$counterFile = Join-Path $cache 'counter.txt'
$n = if (Test-Path $counterFile) { [int](Get-Content $counterFile) + 1 } else { 1 }
Set-Content $counterFile $n
$version = "20.15.100.$n"

# ---- tools
$inf2catDir = Join-Path $cache 'inf2cat'
if (-not (Test-Path "$inf2catDir\Inf2Cat.exe")) {
    $src = Join-Path $unc 'winsdk\.nuget\microsoft.windows.wdk.x64\c\bin'
    $exe = Get-ChildItem $src -Recurse -Filter Inf2Cat.exe | Select-Object -First 1
    if (-not $exe) { throw "Inf2Cat.exe not found under ${src} (run scripts/setup-winsdk.sh winsdk in WSL)" }
    Copy-Item $exe.Directory.FullName $inf2catDir -Recurse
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

if (-not $Repo) { $Repo = ((git remote get-url origin) -replace '^.*github\.com[:/]', '' -replace '\.git$', '').Trim() }
$prevDir = Join-Path $cache 'prev'
$prevTag = (gh release list -R $Repo -L 1 --json tagName -q '.[0].tagName').Trim()
if (-not (Test-Path "$prevDir\$prevTag\driver")) {
    Remove-Item -Recurse -Force $prevDir -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force "$prevDir\$prevTag" | Out-Null
    gh release download $prevTag -R $Repo -p DroidVM-GPU-driver.zip -D "$prevDir\$prevTag"
    Expand-Archive "$prevDir\$prevTag\DroidVM-GPU-driver.zip" "$prevDir\$prevTag"
}
foreach ($f in 'dx11um_virtio', 'dx12um_virtio', 'vulkan_freedreno', 'droidvm_vulkan') {
    Copy-Item "$prevDir\$prevTag\driver\$f.dll" $drv
}
Copy-Item "$a64\virtio_wddm_rs.sys" $drv
Copy-Item package\freedreno_icd.aarch64.json $drv

$inf = Get-Content package\virtio_wddm_rs.inx -Raw
$inf = $inf.Replace('%%BUILDDATE%%', (Get-Date).ToUniversalTime().ToString('MM/dd/yyyy')).Replace('%%VERSION%%', $version)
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
"$version  UMDs from $Repo $prevTag"
"$zip  $((Get-FileHash $zip).Hash.ToLower())"
