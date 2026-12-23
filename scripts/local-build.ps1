param(
    [string]$Distro,
    [switch]$FetchOnly,
    [ValidateSet('kmd', 'd3d11', 'arm64', 'arm64ec', 'all')][string]$Target = 'kmd',
    # Sign and zip the result with scripts\pack-local.ps1 (missing parts come from the latest CI build)
    [switch]$Pack
)
$ErrorActionPreference = 'Stop'
$opts = @()
if ($Distro) { $opts += @('--distribution', $Distro) }
$root = (Split-Path $PSScriptRoot -Parent).Replace('\','/')
$linux = & wsl.exe @opts --exec wslpath -a -u $root
if ($LASTEXITCODE -ne 0 -or !$linux) { throw 'WSL path conversion failed' }
$flags = @('--target', $Target)
if ($FetchOnly) { $flags += '--fetch-only' }
# git and cargo report progress on stderr: do not let Windows PowerShell 5.1 turn it into an error.
$ErrorActionPreference = 'Continue'
& wsl.exe @opts --exec bash "$($linux.Trim())/scripts/local-build.sh" @flags
$ErrorActionPreference = 'Stop'
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if ($Pack -and -not $FetchOnly) { & (Join-Path $PSScriptRoot 'pack-local.ps1') }
