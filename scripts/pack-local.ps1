# Local counterpart of the CI package job: signs and zips the binaries built by
# scripts\local-build.ps1 with scripts\package.ps1. Files not built locally come
# from the bin-* artifacts of the newest successful CI run on main (needs gh).
# No installer is built: install the zip with package\install.ps1.
#
# usage: powershell -ExecutionPolicy Bypass -File scripts\pack-local.ps1 [-Out dist-local] [-Repo owner/repo] [-RunId N]
param(
    [string]$Out = 'dist-local',
    [string]$Repo = '',
    [string]$RunId = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
$cache = Join-Path $env:LOCALAPPDATA 'droidvm-gpu-local'
New-Item -ItemType Directory -Force $cache | Out-Null

# ---- CI artifacts for the parts that were not built locally
if (-not $Repo) { $Repo = ((git remote get-url origin) -replace '^.*github\.com[:/]', '' -replace '\.git$', '').Trim() }
if (-not $RunId) {
    $RunId = (gh run list -R $Repo -w build -b main -s success -L 1 --json databaseId | ConvertFrom-Json).databaseId
    if (-not $RunId) { throw "No successful build run on main in $Repo" }
}
$ci = Join-Path $cache "ci-$RunId"
if (-not (Test-Path (Join-Path $ci 'bin-arm64'))) {
    Remove-Item -Recurse -Force $ci -ErrorAction SilentlyContinue
    gh run download $RunId -R $Repo -p 'bin-*' -D $ci
    if ($LASTEXITCODE) { throw "gh run download $RunId failed" }
}
$bin = Join-Path $root 'bin'
Remove-Item -Recurse -Force $bin -ErrorAction SilentlyContinue
Copy-Item $ci $bin -Recurse

# ---- overlay local builds (out\local-kmd and out\arm64: the newer file wins)
function Copy-Local($arch, [string[]]$dirs) {
    $dest = Join-Path $bin "bin-$arch\out\$arch"
    $pick = @{}
    foreach ($d in $dirs) {
        if (-not (Test-Path $d)) { continue }
        foreach ($f in Get-ChildItem $d -File -Include *.dll, *.sys, *.inf, *.pdb, *.obj -Recurse) {
            if (-not $pick[$f.Name] -or $f.LastWriteTime -gt $pick[$f.Name].LastWriteTime) { $pick[$f.Name] = $f }
        }
    }
    foreach ($f in $pick.Values) { Copy-Item $f.FullName $dest -Force; "local ${arch}: $($f.Name)" }
}
Copy-Local arm64 @((Join-Path $root 'out\arm64'), (Join-Path $root 'out\local-kmd'))
Copy-Local arm64ec @((Join-Path $root 'out\arm64ec'))

# ---- persistent local test certificate and version counter (20.15.100.N)
$pfx = Join-Path $cache 'sign.pfx'
$pwFile = Join-Path $cache 'sign.pw'
if (-not (Test-Path $pfx)) {
    $pw = [guid]::NewGuid().ToString()
    $cert = New-SelfSignedCertificate -Subject 'CN=DroidVM GPU Test (unofficial build)' -Type CodeSigningCert `
        -KeyUsage DigitalSignature -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 `
        -NotBefore (Get-Date).AddDays(-7) -NotAfter (Get-Date).AddYears(5) -CertStoreLocation Cert:\CurrentUser\My
    Export-PfxCertificate -Cert $cert -FilePath $pfx -Password (ConvertTo-SecureString $pw -AsPlainText -Force) | Out-Null
    Set-Content $pwFile $pw
}
$counterFile = Join-Path $cache 'counter.txt'
$n = if (Test-Path $counterFile) { [int](Get-Content $counterFile) + 1 } else { 1 }

$saved = @{}
$vars = @{
    SIGN_PFX_BASE64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($pfx))
    SIGN_PFX_PASSWORD = (Get-Content $pwFile).Trim()
    RUN_NUMBER = "$n"
    DRIVER_VERSION = "20.15.100.$n"
    SKIP_INSTALLER = '1'
}
foreach ($k in $vars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $vars[$k]) }
try {
    & (Join-Path $PSScriptRoot 'package.ps1') | Out-Host
} finally {
    foreach ($k in $vars.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
}
Set-Content $counterFile $n

New-Item -ItemType Directory -Force $Out | Out-Null
$zip = Join-Path (Resolve-Path $Out) 'DroidVM-GPU-driver.zip'
Copy-Item (Join-Path $root 'dist\DroidVM-GPU-driver.zip') $zip -Force
"20.15.100.$n  (CI run $RunId for parts not built locally)"
"$zip  $((Get-FileHash $zip).Hash.ToLower())"
