param([string]$Distro, [switch]$FetchOnly)
$ErrorActionPreference = 'Stop'
$opts = @()
if ($Distro) { $opts += @('--distribution', $Distro) }
$root = (Split-Path $PSScriptRoot -Parent).Replace('\','/')
$linux = & wsl.exe @opts --exec wslpath -a -u $root
if ($LASTEXITCODE -ne 0 -or !$linux) { throw 'WSL path conversion failed' }
$flags = @()
if ($FetchOnly) { $flags += '--fetch-only' }
& wsl.exe @opts --exec bash "$($linux.Trim())/scripts/local-build.sh" @flags
exit $LASTEXITCODE
