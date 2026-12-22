#Requires -Version 5.1
# Copyright (c) Heiko Panjas
# SPDX-License-Identifier: MIT

$ErrorActionPreference = 'Stop'

function Stop-PoolBuild([string]$Message) {
    [Console]::Error.WriteLine("build.ps1: $Message")
    exit 2
}

function Initialize-PoolCompiler {
    if (Get-Command cl.exe -CommandType Application -ErrorAction SilentlyContinue) { return }

    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (${env:ProgramFiles(x86)} -and (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
        $installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($installation) {
            & (Join-Path $installation 'Common7\Tools\Launch-VsDevShell.ps1') -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
        }
    }
    if (-not (Get-Command cl.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        Stop-PoolBuild 'Install Visual Studio C++ Build Tools and run from Developer PowerShell.'
    }
}

$action = $configuration = $linkage = $jobs = $null
$testing = $verboseOutput = $false
for ($index = 0; $index -lt $args.Count; $index++) {
    $option = [string]$args[$index]
    switch -Regex ($option) {
        '^(build|rebuild|clean|cleanall)$' {
            if ($action) { Stop-PoolBuild 'Choose one of build, rebuild, clean or cleanall.' }
            $action = $option.ToLowerInvariant()
        }
        '^(test|-t|--test)$' { $testing = $true }
        '^(debug|-d|--debug|release|-r|--release)$' {
            if ($configuration) { Stop-PoolBuild 'Choose either debug or release.' }
            $configuration = if ($option -match '^-*d') { 'debug' } else { 'release' }
        }
        '^--(static|shared)$' {
            if ($linkage) { Stop-PoolBuild 'Choose either --static or --shared.' }
            $linkage = $option.Substring(2).ToLowerInvariant()
        }
        '^(-j.*|--jobs(?:=.*)?)$' {
            if ($option -in '-j', '--jobs') {
                $index++
                if ($index -ge $args.Count) { Stop-PoolBuild 'Provide a job count.' }
                $jobs = [string]$args[$index]
            } else {
                $jobs = $option -replace '^(-j|--jobs=)', ''
            }
            if ($jobs -notmatch '^[1-9][0-9]*$') { Stop-PoolBuild 'Job count must be a positive integer.' }
        }
        '^(-v|--verbose)$' { $verboseOutput = $true }
        '^(-h|--help)$' {
            @'
Usage: .\build.ps1 [build|test|clean|rebuild] [debug|release] [options]
       .\build.ps1 cleanall

  build             Configure and build with MSVC and Ninja (default)
  test              Build and run CTest
  clean             Remove the selected build directory
  cleanall          Remove all four managed build directories
  rebuild           Clean and build from scratch

  -d, --debug       Build with debug information (default)
  -r, --release     Build with release optimizations
      --static      Build a static library (default)
      --shared      Build a DLL
  -t, --test        Run tests after build or rebuild
  -j, --jobs N      Override Ninja's automatic job count
  -v, --verbose     Show compiler commands and test output
  -h, --help        Show this help

Examples:
  .\build.ps1 test release
  .\build.ps1 rebuild --shared --test -j 4
  .\build.ps1 clean release

Outputs go to build/{debug,release}-{static,shared} beside this script.
Set FETCHCONTENT_SOURCE_DIR_GOOGLETEST to an unpacked GoogleTest source
directory to run tests offline.
'@
            exit 0
        }
        default { Stop-PoolBuild "Unknown argument '$option'. Run .\build.ps1 --help for usage." }
    }
}

if ($action -eq 'cleanall' -and ($configuration -or $linkage -or $testing)) {
    Stop-PoolBuild 'Use cleanall without configuration, linkage or test options.'
}
if (-not $configuration) { $configuration = 'debug' }
if (-not $linkage) { $linkage = 'static' }
$buildRoot = Join-Path $PSScriptRoot 'build'
$output = Join-Path $buildRoot "$configuration-$linkage"
$directories = @($output)
if ($action -eq 'cleanall') {
    $directories = foreach ($name in 'debug-static', 'debug-shared', 'release-static', 'release-shared') {
        Join-Path $buildRoot $name
    }
}

# Check every path before removing anything, including junctions and symlinks.
$reparsePoint = [IO.FileAttributes]::ReparsePoint
$rootItem = Get-Item -LiteralPath $buildRoot -Force -ErrorAction SilentlyContinue
if ($rootItem -and ($rootItem.Attributes -band $reparsePoint)) {
    Stop-PoolBuild "Refusing to follow a linked build root: $buildRoot"
}
foreach ($directory in $directories) {
    $item = Get-Item -LiteralPath $directory -Force -ErrorAction SilentlyContinue
    if ($item) {
        $marker = Get-Item -LiteralPath (Join-Path $directory '.the-pool-build') -Force -ErrorAction SilentlyContinue
        if (($item.Attributes -band $reparsePoint) -or -not $item.PSIsContainer -or
            -not $marker -or $marker.PSIsContainer -or ($marker.Attributes -band $reparsePoint)) {
            Stop-PoolBuild "Refusing to modify an unmanaged build directory: $directory"
        }
    }
}

$cleanOnly = $action -in 'clean', 'cleanall'
if ($cleanOnly) {
    if ($testing) { Stop-PoolBuild 'Use rebuild --test to clean, build and run tests.' }
} else {
    Initialize-PoolCompiler
    $tools = @('cmake', 'ninja')
    if ($testing) { $tools += 'ctest' }
    foreach ($tool in $tools) {
        if (-not (Get-Command $tool -CommandType Application -ErrorAction SilentlyContinue)) {
            Stop-PoolBuild "Missing required tool: $tool"
        }
    }
}

if ($cleanOnly -or $action -eq 'rebuild') {
    foreach ($directory in $directories) {
        if (Test-Path -LiteralPath $directory) {
            Write-Host "Cleaning $directory"
            Remove-Item -LiteralPath $directory -Recurse -Force
        }
    }
    if ($cleanOnly) { exit 0 }
}

if (-not (Test-Path -LiteralPath $output)) {
    [void][IO.Directory]::CreateDirectory($output)
    [IO.File]::WriteAllText((Join-Path $output '.the-pool-build'), '')
}

$buildType = if ($configuration -eq 'release') { 'Release' } else { 'Debug' }
$shared = if ($linkage -eq 'shared') { 'ON' } else { 'OFF' }
$tests = if ($testing) { 'ON' } else { 'OFF' }
$configureArgs = @(
    '-S', $PSScriptRoot, '-B', $output, '-G', 'Ninja',
    '-DCMAKE_CXX_COMPILER=cl.exe', "-DCMAKE_BUILD_TYPE=$buildType",
    "-DBUILD_SHARED_LIBS=$shared", "-DBUILD_TESTING=$tests"
)
if ($testing) {
    # GoogleTest enables C as well as C++. Keep both on the same toolchain.
    $configureArgs += '-DCMAKE_C_COMPILER=cl.exe'
    if ($env:FETCHCONTENT_SOURCE_DIR_GOOGLETEST) {
        $configureArgs += "-DFETCHCONTENT_SOURCE_DIR_GOOGLETEST:PATH=$env:FETCHCONTENT_SOURCE_DIR_GOOGLETEST"
    }
}
$buildArgs = @('--build', $output, '--parallel')
$testArgs = @('--test-dir', $output, '--output-on-failure', '--no-tests=error')
if ($jobs) { $buildArgs += $jobs }
if ($verboseOutput) {
    $buildArgs += '--verbose'
    $testArgs += '--verbose'
}

Write-Host "Building $buildType $linkage library in $output"
& cmake @configureArgs
if ($LASTEXITCODE) { exit $LASTEXITCODE }
& cmake @buildArgs
if ($LASTEXITCODE) { exit $LASTEXITCODE }
if ($testing) {
    & ctest @testArgs
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
}
