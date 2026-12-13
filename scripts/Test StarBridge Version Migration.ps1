[CmdletBinding()]
param(
    [string]$Root = "",
    [string]$ExpectedVersion = "",
    [string[]]$LegacyPublicTestVersions = @("0.4.8.2", "0.4.8.3", "0.5.0", "0.5.1"),
    # Before signing: version sources and the release record only. The default
    # full check also needs the download docs and website, so it runs before the
    # public push, once they carry the signed installer's identity.
    [switch]$SourceOnly
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($Root)) {
    $Root = Split-Path -Parent $PSScriptRoot
}

$Root = [IO.Path]::GetFullPath($Root)
$versionSourcePath = Join-Path $Root "Directory.Build.props"
if (-not (Test-Path -LiteralPath $versionSourcePath -PathType Leaf)) {
    throw "StarBridge version source was not found: $versionSourcePath"
}

[xml]$versionSource = Get-Content -LiteralPath $versionSourcePath -Raw -Encoding UTF8
$authoredVersionNode = $versionSource.SelectSingleNode("/Project/PropertyGroup/StarBridgeVersion")
if ($null -eq $authoredVersionNode) {
    $authoredVersionNode = $versionSource.SelectSingleNode("/Project/PropertyGroup/Version")
}
if ($null -eq $authoredVersionNode) {
    throw "The authored StarBridge version is missing in $versionSourcePath."
}
$authoredVersion = [string]$authoredVersionNode.InnerText
$authoredVersion = $authoredVersion.Trim()
if ($authoredVersion -notmatch '^\d+\.\d+\.\d+(?:\.\d+)?$') {
    throw "The authored StarBridge version is missing or invalid in $versionSourcePath."
}
if (-not [string]::IsNullOrWhiteSpace($ExpectedVersion) -and
    $authoredVersion -ne $ExpectedVersion.Trim()) {
    throw "The authored version '$authoredVersion' does not match expected version '$ExpectedVersion'."
}

$releaseNotesScript = Join-Path $Root "scripts\StarBridge.ReleaseNotes.ps1"
if (-not (Test-Path -LiteralPath $releaseNotesScript -PathType Leaf)) {
    throw "Release-notes helper was not found: $releaseNotesScript"
}
. $releaseNotesScript
$currentRelease = Get-StarBridgeCurrentReleaseNotes -Root $Root -ExpectedVersion $authoredVersion

function Assert-CurrentReleaseSurface {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath,

        [Parameter(Mandatory = $true)]
        [string]$CurrentVersion,

        [Parameter(Mandatory = $true)]
        [string[]]$LegacyVersions
    )

    $fullPath = Join-Path $Root $RelativePath
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Current release surface is missing: $RelativePath"
    }

    $text = [IO.File]::ReadAllText($fullPath)
    if ($text.IndexOf([string][char]0x3010 + [char]0x53D1 + [char]0x5E03 + [char]0x65F6, [StringComparison]::Ordinal) -ge 0) {
        throw "Current release surface '$RelativePath' still has a value to fill at release."
    }
    if ($text.IndexOf($CurrentVersion, [StringComparison]::Ordinal) -lt 0) {
        throw "Current release surface '$RelativePath' does not mention version $CurrentVersion."
    }
    foreach ($legacyVersion in $LegacyVersions) {
        if ($CurrentVersion -ne $legacyVersion -and
            $text.IndexOf($legacyVersion, [StringComparison]::Ordinal) -ge 0) {
            throw "Current release surface '$RelativePath' still presents legacy test version $legacyVersion."
        }
    }
}

$privatePublicRoot = Join-Path $Root "open-core"
$isPrivateProductTree = Test-Path -LiteralPath $privatePublicRoot -PathType Container
if ($isPrivateProductTree) {
    # TODO 51: release summary (3 to 4 key points) must exist and match release-notes/<version>.md.
    # Only the private tree has release-notes/<version>.md at this path; the public export renames it.
    $summary = Assert-StarBridgeReleaseNotesSummary -Root $Root
    if ($summary.Required) { Write-Host "Release summary checked for $($summary.Version): $($summary.Cards) key points." }
    $publicBuildPropsPath = Join-Path $privatePublicRoot "Directory.Build.props"
    [xml]$publicBuildProps = Get-Content -LiteralPath $publicBuildPropsPath -Raw -Encoding UTF8
    $publicVersion = [string]$publicBuildProps.SelectSingleNode("/Project/PropertyGroup/StarBridgeVersion").InnerText
    if ($publicVersion.Trim() -ne $authoredVersion) {
        throw "open-core/Directory.Build.props StarBridgeVersion '$publicVersion' does not match $authoredVersion."
    }
    foreach ($propertyName in @("Version", "FileVersion", "AssemblyVersion")) {
        $propertyNode = $publicBuildProps.SelectSingleNode("/Project/PropertyGroup/$propertyName")
        if ($null -eq $propertyNode) {
            throw "open-core/Directory.Build.props is missing $propertyName."
        }
        $value = ([string]$propertyNode.InnerText).Replace('$(StarBridgeVersion)', $publicVersion)
        if ($value.Trim() -ne $authoredVersion) {
            throw "open-core/Directory.Build.props $propertyName '$value' does not match $authoredVersion."
        }
    }

    $currentReleaseSurfaces = @(
        "StarBridge.Web/index.html",
        "StarBridge.Web/app.js",
        "README.md",
        "open-core/README.md",
        "open-core/DOWNLOADS.md",
        "open-core/RELEASE-VERIFICATION.md",
        "open-core/BINARY-DISTRIBUTION-NOTICE.md",
        "open-core/THIRD-PARTY-MEDIA-NOTICE.md",
        "open-core/bug-report.yml"
    )
}
else {
    $currentReleaseSurfaces = @(
        "README.md",
        "docs/DOWNLOADS.md",
        "docs/RELEASE-VERIFICATION.md",
        "BINARY-DISTRIBUTION-NOTICE.md",
        "THIRD-PARTY-MEDIA-NOTICE.md",
        ".github/ISSUE_TEMPLATE/bug-report.yml"
    )
}

if ($SourceOnly) {
    Write-Host "Version source checks passed for StarBridge $authoredVersion; download docs and website are checked before the public push."
    return
}

foreach ($relativePath in $currentReleaseSurfaces) {
    Assert-CurrentReleaseSurface `
        -RelativePath $relativePath `
        -CurrentVersion $authoredVersion `
        -LegacyVersions $LegacyPublicTestVersions
}

$websitePath = Join-Path $Root "StarBridge.Web\index.html"
if (Test-Path -LiteralPath $websitePath -PathType Leaf) {
    $website = [IO.File]::ReadAllText($websitePath)
    foreach ($requiredReleaseText in @(
        $currentRelease.PublishedOn,
        $currentRelease.Title,
        $currentRelease.Summary
    )) {
        if ($website.IndexOf($requiredReleaseText, [StringComparison]::Ordinal) -lt 0) {
            throw "Website release notes do not match release-notes/catalog.json: $requiredReleaseText"
        }
    }

    $websiteStylesPath = Join-Path $Root "StarBridge.Web\styles.css"
    if (-not (Test-Path -LiteralPath $websiteStylesPath -PathType Leaf)) {
        throw "Website stylesheet was not found: $websiteStylesPath"
    }

    $styleVersionMatch = [Text.RegularExpressions.Regex]::Match(
        $website,
        'styles\.css\?v=(?<version>[a-f0-9]{12})',
        [Text.RegularExpressions.RegexOptions]::CultureInvariant)
    if (-not $styleVersionMatch.Success) {
        throw "Website stylesheet reference must use the first 12 characters of its SHA-256 as the cache version."
    }

    $normalizedStyles = [IO.File]::ReadAllText(
        $websiteStylesPath,
        [Text.Encoding]::UTF8).Replace("`r`n", "`n")
    $styleHasher = [Security.Cryptography.SHA256]::Create()
    try {
        $styleHash = [BitConverter]::ToString(
            $styleHasher.ComputeHash(
                [Text.UTF8Encoding]::new($false).GetBytes($normalizedStyles))).Replace("-", "")
        $expectedStyleVersion = $styleHash.Substring(0, 12).ToLowerInvariant()
    }
    finally {
        $styleHasher.Dispose()
    }
    $actualStyleVersion = $styleVersionMatch.Groups["version"].Value
    if ($actualStyleVersion -ne $expectedStyleVersion) {
        throw "Website stylesheet cache version '$actualStyleVersion' does not match styles.css SHA-256 prefix '$expectedStyleVersion'."
    }
}

Write-Host "Version migration checks passed for StarBridge $authoredVersion across $($currentReleaseSurfaces.Count) current release surfaces."
