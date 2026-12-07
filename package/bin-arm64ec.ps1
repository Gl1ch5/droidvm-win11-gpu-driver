# Package hook for ARM64EC (x64 emulation on Windows 11 ARM64) + ARM64X pure-forwarder DLLs.
# Invoked automatically by scripts/package.ps1 when bin-arm64ec artifact is present.
param(
    [Parameter(Mandatory = $true)][string]$Inf,
    [Parameter(Mandatory = $true)][string]$Bin,
    [Parameter(Mandatory = $true)][string]$Driver
)
$ErrorActionPreference = 'Stop'

$ecOut = Join-Path $Bin 'out\arm64ec'
$ecMap = [ordered]@{
    'dx11um_virtio_arm64ec.dll'    = 'qcdx11um_arm64ec.dll'
    'dx12um_virtio_arm64ec.dll'    = 'qcdx12um_arm64ec.dll'
    'vulkan_freedreno_arm64ec.dll' = 'qcvulkan_icd_arm64ec.dll'
    'droidvm_vulkan_arm64ec.dll'   = 'qcvulkan_loader_arm64ec.dll'
    'glum_virtio_arm64ec.dll'      = 'qcglum_arm64ec.dll'
}
$ecDlls = @($ecMap.Values)
foreach ($srcName in $ecMap.Keys) {
    $src = Join-Path $ecOut $srcName
    if (-not (Test-Path -LiteralPath $src)) { throw "Missing ARM64EC binary: $src" }
    Copy-Item -LiteralPath $src -Destination (Join-Path $Driver $ecMap[$srcName]) -Force
}

# Locate MSVC Hostx64\arm64 (for /MACHINE:ARM64 and /MACHINE:ARM64X) and Hostx64\x64 (for /MACHINE:X64)
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path -LiteralPath $vswhere)) { throw "vswhere.exe not found at $vswhere" }
$vsRoot = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vsRoot) { throw "Visual Studio VC tools not found" }
$msvcVer = Get-ChildItem "$vsRoot\VC\Tools\MSVC" -Directory | Sort-Object Name -Descending | Select-Object -First 1
$binArm64 = Join-Path $msvcVer.FullName 'bin\Hostx64\arm64'
$binX64   = Join-Path $msvcVer.FullName 'bin\Hostx64\x64'
$libArm64  = Join-Path $binArm64 'lib.exe'
$libX64    = Join-Path $binX64   'lib.exe'
$linkArm64 = Join-Path $binArm64 'link.exe'
$dumpbin   = Join-Path $binX64   'dumpbin.exe'
if (-not (Test-Path -LiteralPath $libArm64))  { throw "MSVC Hostx64\arm64\lib.exe not found at $libArm64" }
if (-not (Test-Path -LiteralPath $libX64))    { throw "MSVC Hostx64\x64\lib.exe not found at $libX64" }
if (-not (Test-Path -LiteralPath $linkArm64)) { throw "MSVC Hostx64\arm64\link.exe not found at $linkArm64" }

$savedEnv = @{
    PATH    = $env:PATH
    LIB     = $env:LIB
    LIBPATH = $env:LIBPATH
    INCLUDE = $env:INCLUDE
}

# Initialize Visual Studio ARM64 Developer environment (sets LIB to MSVC ARM64/ARM64X + Windows SDK um/ucrt)
$work = Join-Path (Split-Path $Driver -Parent) 'arm64x-work'
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $work | Out-Null

$vcvars = Join-Path $vsRoot 'VC\Auxiliary\Build\vcvarsall.bat'
if (-not (Test-Path -LiteralPath $vcvars)) { throw "vcvarsall.bat not found at $vcvars" }
$vcWrap = Join-Path $work 'init-vc.cmd'
Set-Content -Path $vcWrap -Value "@call `"$vcvars`" amd64_arm64 >nul || exit /b %errorlevel%`r`n@set" -Encoding ASCII
$vcOut = & cmd.exe /d /c $vcWrap
if ($LASTEXITCODE) { throw "vcvarsall.bat amd64_arm64 failed with exit code $LASTEXITCODE" }
foreach ($line in $vcOut) {
    if ($line -match '^(PATH|LIB|LIBPATH|INCLUDE)=(.*)$') {
        Set-Item -Path "Env:$($Matches[1])" -Value $Matches[2]
    }
}
$env:PATH = "$binArm64;$binX64;$env:PATH"
Write-Host "Initialized vcvarsall amd64_arm64; LIB=$($env:LIB)"

try {
    # Prefer MSVC cl.exe (Hostx64\arm64) for empty objs if installed; otherwise use clang-built objs from build-linux.
    $arm64Cl = Join-Path $binArm64 'cl.exe'
    $emptyArm64 = Join-Path $work 'empty_arm64.obj'
    $emptyEc    = Join-Path $work 'empty_arm64ec.obj'
    if (Test-Path -LiteralPath $arm64Cl) {
        $emptyC = Join-Path $work 'empty.c'
        Set-Content -Path $emptyC -Value '/* arm64x pure forwarder placeholder */' -Encoding ASCII
        & $arm64Cl /nologo /c "/Fo$emptyArm64" $emptyC 2>&1 | Out-Host
        if ($LASTEXITCODE) { throw "cl.exe empty_arm64.obj failed" }
        & $arm64Cl /nologo /c /arm64EC "/Fo$emptyEc" $emptyC 2>&1 | Out-Host
        if ($LASTEXITCODE) { throw "cl.exe empty_arm64ec.obj failed" }
        Write-Host "Built ARM64X placeholder objs with MSVC cl.exe"
    } else {
        $binRoot = Split-Path $Bin -Parent
        $srcObjA64 = Join-Path $binRoot 'bin-arm64\out\arm64\empty_arm64.obj'
        $srcObjEc  = Join-Path $ecOut 'empty_arm64ec.obj'
        if (-not (Test-Path -LiteralPath $srcObjA64) -or -not (Test-Path -LiteralPath $srcObjEc)) {
            throw "Missing empty_arm64.obj ($srcObjA64) or empty_arm64ec.obj ($srcObjEc)"
        }
        Copy-Item -LiteralPath $srcObjA64 -Destination $emptyArm64 -Force
        Copy-Item -LiteralPath $srcObjEc  -Destination $emptyEc    -Force
        Write-Host "Using clang-built ARM64X placeholder objs"
    }

    $forwardBases = @(
        'qcdx11um',
        'qcdx12um',
        'qcvulkan_icd',
        'qcvulkan_loader',
        'qcglum'
    )

    $extraFiles = New-Object System.Collections.Generic.List[string]
    foreach ($d in $ecDlls) { $extraFiles.Add($d) }

    function Get-Exports([string]$dllPath) {
        $lines = & $dumpbin /NOLOGO /EXPORTS $dllPath
        if ($LASTEXITCODE) { throw "dumpbin /EXPORTS failed on $dllPath" }
        $syms = New-Object System.Collections.Generic.List[string]
        foreach ($l in $lines) {
            if ($l -match '^\s+\d+\s+[0-9A-Fa-f]+\s+[0-9A-Fa-f]+\s+([A-Za-z0-9_@?$]+)') {
                $syms.Add($Matches[1])
            }
        }
        return $syms
    }

    foreach ($base in $forwardBases) {
        $origDll   = Join-Path $Driver "$base.dll"
        $arm64Name = "${base}_arm64.dll"
        $ecName    = "${base}_arm64ec.dll"
        $arm64Dll  = Join-Path $Driver $arm64Name
        $ecDll     = Join-Path $Driver $ecName

        if (-not (Test-Path -LiteralPath $origDll)) { throw "Missing native ARM64 DLL: $origDll" }
        Move-Item -LiteralPath $origDll -Destination $arm64Dll -Force
        $extraFiles.Add($arm64Name)

        $expA64 = Get-Exports $arm64Dll
        $expEc  = Get-Exports $ecDll
        if ($expA64.Count -eq 0) { throw "No exports found in $arm64Dll" }
        if ($expEc.Count -eq 0)  { throw "No exports found in $ecDll" }

        $tA64Def = Join-Path $work "${base}_arm64_target.def"
        $tEcDef  = Join-Path $work "${base}_arm64ec_target.def"
        $fA64Def = Join-Path $work "${base}_arm64_fwd.def"
        $fEcDef  = Join-Path $work "${base}_arm64ec_fwd.def"
        $libA64  = Join-Path $work "${base}_arm64.lib"
        $libEc   = Join-Path $work "${base}_arm64ec.lib"

        @("LIBRARY ${base}_arm64", "EXPORTS") + ($expA64 | ForEach-Object { "    $_" }) |
            Set-Content -Path $tA64Def -Encoding ASCII
        @("LIBRARY ${base}_arm64ec", "EXPORTS") + ($expEc | ForEach-Object { "    $_" }) |
            Set-Content -Path $tEcDef -Encoding ASCII
        @("EXPORTS") + ($expA64 | ForEach-Object { "    $_ = ${base}_arm64.$_" }) |
            Set-Content -Path $fA64Def -Encoding ASCII
        @("EXPORTS") + ($expEc | ForEach-Object { "    $_ = ${base}_arm64ec.$_" }) |
            Set-Content -Path $fEcDef -Encoding ASCII

        & $libArm64 /NOLOGO /MACHINE:ARM64 "/DEF:$tA64Def" "/OUT:$libA64" 2>&1 | Out-Host
        if ($LASTEXITCODE) { throw "lib.exe ARM64 failed for $base" }
        & $libX64 /NOLOGO /MACHINE:X64 "/DEF:$tEcDef" "/OUT:$libEc" 2>&1 | Out-Host
        if ($LASTEXITCODE) { throw "lib.exe X64 failed for $base" }

        $fwdImp = Join-Path $work "${base}_fwd.lib"
        & $linkArm64 /NOLOGO /DLL /NOENTRY /MACHINE:ARM64X `
            "/DEFARM64NATIVE:$fA64Def" "/DEF:$fEcDef" `
            $emptyArm64 $emptyEc $libA64 $libEc `
            "/IMPLIB:$fwdImp" "/OUT:$origDll" 2>&1 | Out-Host
        if ($LASTEXITCODE) { throw "link /MACHINE:ARM64X failed for $base" }

        $hdrs = & $dumpbin /NOLOGO /HEADERS $origDll | Select-String -Pattern "ARM64X|Dynamic value|machine"
        $deps = (& $dumpbin /NOLOGO /DEPENDENTS $origDll | Select-String -Pattern '\.dll$') -join ', '
        Write-Host "Built ARM64X forwarder $base.dll ($($expA64.Count) ARM64 / $($expEc.Count) EC exports): $($hdrs -join ' | ') | deps=[$deps]"
    }
} finally {
    foreach ($k in $savedEnv.Keys) {
        if ($null -eq $savedEnv[$k]) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
        else { Set-Item -Path "Env:$k" -Value $savedEnv[$k] }
    }
}

$srcDiskLines = ($extraFiles | ForEach-Object { "$_ = 1,," }) -join "`n"
$copyLines    = ($extraFiles | ForEach-Object { "$_,,,0" }) -join "`n"

$Inf = $Inf.Replace(';@EXTRA_SOURCEDISKSFILES@', "$srcDiskLines`n;@EXTRA_SOURCEDISKSFILES@")
$Inf = $Inf.Replace(';@EXTRA_USERMODE_FILES@',   "$copyLines`n;@EXTRA_USERMODE_FILES@")
return $Inf
