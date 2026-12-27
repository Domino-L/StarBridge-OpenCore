[CmdletBinding()]
param([string]$Root = '', [string]$WindowsSdk = $env:STARBRIDGE_TARGET_PLATFORM_VERSION,
      [switch]$MenuOverlay,
      # All = everything on this machine. Client = everything but the interface tests; Interface = one share of those.
      [ValidateSet('All', 'Client', 'Interface')][string]$Part = 'All',
      [ValidateRange(1, 16)][int]$Shard = 1, [ValidateRange(1, 16)][int]$Shards = 1)
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Split-Path -Parent $PSScriptRoot }
$Root = [IO.Path]::GetFullPath($Root)
if ([string]::IsNullOrWhiteSpace($WindowsSdk)) { $WindowsSdk = '10.0.22621.0' }
if ($Part -ne 'Interface') { $Shard = $Shards = 1 }
if ($Shard -gt $Shards) { throw 'The shard number is larger than the number of shards.' }
if ($WindowsSdk -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw 'Invalid Windows SDK version.' }
$previousWindowsSdk = $env:STARBRIDGE_TARGET_PLATFORM_VERSION
$previousBrowserSdk = $env:STARBRIDGE_WEBVIEW2_SDK_ROOT
$previousSourcePresets = $env:StarBridgeEnableOverlaySourcePresets
$env:STARBRIDGE_TARGET_PLATFORM_VERSION = $WindowsSdk
if ($MenuOverlay) { $env:StarBridgeEnableOverlaySourcePresets = 'true' }
function Invoke-Checked([scriptblock]$Command) {
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "Validation command failed ($LASTEXITCODE): $Command" }
}
Push-Location $Root
try {
    & './scripts/Test StarBridge Client Source Boundary.ps1' -Root $Root -RequireStandalone
    & './scripts/Test StarBridge Public Hub.ps1' -Root $Root
    & './scripts/Test StarBridge Flutter Licenses.ps1' -Root $Root
    if ($Part -ne 'Interface') {
    & './scripts/Initialize StarBridge Browser SDK.ps1' -Root $Root
    $sdkArg = "-p:StarBridgeTargetPlatformVersion=$WindowsSdk"
    Invoke-Checked { dotnet restore StarBridge.sln $sdkArg }
    & './scripts/Test Third Party Licenses.ps1' -Root $Root
    Invoke-Checked { dotnet build StarBridge.sln --configuration Release --no-restore $sdkArg -p:StarBridgeIncludeCommercialAppearances=false -p:StarBridgeIncludeThirdPartyMedia=false -p:StarBridgeIncludeRestrictedGameData=false }
    foreach ($project in @('Core.Tests', 'HostRuntime.Tests', 'OverlayRuntime.Windows.Tests')) {
        Invoke-Checked { dotnet run --project "StarBridge.$project/StarBridge.$project.csproj" --configuration Release --no-build $sdkArg }
    }
    foreach ($check in @('Test StarBridge Wpf Cleanup Transaction.ps1', 'Test StarBridge Wpf Cleanup Files.ps1', 'Test StarBridge Wpf Shortcut Handoff.ps1')) {
        & (Join-Path $Root "scripts/$check")
    }
    }
    Set-Location (Join-Path $Root 'StarBridge.Flutter')
    Invoke-Checked { flutter pub get --enforce-lockfile }
    $menuDefine = '--dart-define=STARBRIDGE_ENABLE_MENU_OVERLAY=' + $MenuOverlay.IsPresent.ToString().ToLowerInvariant()
    if ($Part -ne 'Client') {
        if ($Shards -eq 1) {
            Invoke-Checked { flutter test --no-pub --dart-define=STARBRIDGE_PUBLIC_SOURCE=true $menuDefine }
        } else {
            # Whole files are shared out, so tests of one file stay together. flutter.bat takes about 8000 characters at a time.
            $all = @(Get-ChildItem test -Recurse -File -Filter '*_test.dart' | ForEach-Object { (Resolve-Path -Relative -LiteralPath $_.FullName).Substring(2).Replace('\', '/') } | Sort-Object -CaseSensitive -Culture '')
            $mine = @(for ($i = $Shard - 1; $i -lt $all.Count; $i += $Shards) { $all[$i] })
            if (-not $mine) { throw 'No interface tests were found.' }
            Write-Host "Interface tests: $($mine.Count) of $($all.Count) files, shard $Shard of $Shards"
            $failed = 0
            for ($i = 0; $i -lt $mine.Count;) {
                $batch = @(); $length = 0
                while ($i -lt $mine.Count -and $length + $mine[$i].Length -lt 6500) { $batch += $mine[$i]; $length += $mine[$i].Length + 3; $i++ }
                Write-Host "Files up to $i of $($mine.Count)"
                flutter test --no-pub --dart-define=STARBRIDGE_PUBLIC_SOURCE=true $menuDefine @batch
                if ($LASTEXITCODE -ne 0) { $failed++ }
            }
            if ($failed) { throw "$failed groups of interface tests failed." }
        }
    }
    if ($Part -ne 'Interface') { Invoke-Checked { flutter build windows --release --no-pub $menuDefine } }
} finally {
    Pop-Location
    $env:STARBRIDGE_TARGET_PLATFORM_VERSION = $previousWindowsSdk
    $env:STARBRIDGE_WEBVIEW2_SDK_ROOT = $previousBrowserSdk
    $env:StarBridgeEnableOverlaySourcePresets = $previousSourcePresets
}
