param(
    [string]$Root = ""
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($Root)) {
    $Root = Split-Path -Parent $PSScriptRoot
}

$Root = [IO.Path]::GetFullPath($Root)
# Run before the general content scan; this also scans untracked product source.
& (Join-Path $PSScriptRoot 'Test Product Input Safety.ps1') -Root $Root
# New data names must be registered for uninstall. Absent in the public export.
$dataLedger = Join-Path $Root 'scripts/Test StarBridge Flutter Installer Data Ledger.ps1'
if (Test-Path -LiteralPath $dataLedger -PathType Leaf) { & $dataLedger | Out-Null }
$gitDirectory = Join-Path $Root ".git"
if (-not (Test-Path -LiteralPath $gitDirectory)) {
    throw "Repository safety check requires a Git working tree."
}

$textExtensions = @(
    ".cs", ".csproj", ".props", ".targets", ".xaml", ".xml", ".json", ".dart", ".cpp", ".cc", ".h", ".cmake",
    ".md", ".txt", ".tsv", ".csv", ".html", ".css", ".js", ".ts",
    ".ps1", ".psm1", ".cmd", ".bat", ".vbs", ".sh", ".yml", ".yaml",
    ".toml", ".ini", ".config", ".example", ".iss", ".svg"
)
$blockedPathPattern =
    '(?i)(^|/)(?:\.env(?:\.|$)|[^/]+\.(?:pem|key|pfx|p12|pvk|snk|jks|keystore|kdbx|sqlite|sqlite3|db|dump|dmp|log|bak))$'
$contentPatterns = [ordered]@{
    "private key" = '-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----'
    "GitHub token" = '(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})'
    "AWS access key" = '(?:AKIA|ASIA)[A-Z0-9]{16}'
    "Slack token" = 'xox[baprs]-[A-Za-z0-9-]{10,}'
    "Stripe secret key" = 'sk_(?:live|test)_[A-Za-z0-9]{16,}'
    "JWT" = 'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'
    "credential-bearing URI" = '(?i)(?:mongodb(?:\+srv)?|postgres(?:ql)?|mysql|redis|amqp)://[^\s:@/]+:[^\s@/]+@'
    "literal server address" = '(?i)https?://(?!(?:127(?:\.[0-9]{1,3}){3}|0\.0\.0\.0|192\.0\.2\.[0-9]{1,3}|198\.51\.100\.[0-9]{1,3}|203\.0\.113\.[0-9]{1,3})(?::|/|$))(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?::[0-9]+)?'
}
$emailPattern =
    '(?i)(?<![A-Z0-9._%+\-])[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}(?![A-Z0-9.\-])'
# Drive form with either slash, doubled backslashes in string literals, and the Git Bash form:
#   C:\Users\Example
#   C:/Users/Example
#   /c/Users/Example
$userPathPattern = '(?i)(?:[A-Z]:|/[a-z])[\\/]+Users[\\/]+([^\\/\s"''`)]+)'
# Reviewed placeholders: Example, plus test-only names (tray quick card "me",
# ApplicationSupportTests "someone-else", HangarCloudSyncTests "x").
$userPathPlaceholders = @('Example', 'me', 'someone-else', 'x')
$findings = [Collections.Generic.List[string]]::new()
$reviewedLicensePaths = @{}
foreach ($inventoryRelative in @('flutter-packages.json', 'open-core/flutter-packages.json')) {
    $inventoryPath = Join-Path $Root $inventoryRelative
    if (!(Test-Path -LiteralPath $inventoryPath)) { continue }
    $inventoryRoot = Split-Path -Parent $inventoryPath
    $inventory = Get-Content -LiteralPath $inventoryPath -Raw | ConvertFrom-Json
    foreach ($package in $inventory.packages) {
        $licensePath = [IO.Path]::GetFullPath((Join-Path $inventoryRoot $package.licenseFile))
        if (!$licensePath.StartsWith($Root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'License path escaped repository.' }
        if (!(Test-Path -LiteralPath $licensePath) -or (Get-FileHash -LiteralPath $licensePath).Hash -ne $package.licenseSha256) { throw 'Reviewed Flutter license changed.' }
        $reviewedLicensePaths[$licensePath] = $true
    }
}
# Fonts in the reviewed asset manifest keep their upstream notice verbatim.
$assetInventoryPath = Join-Path $Root 'open-core/client-assets.json'
if (!(Test-Path -LiteralPath $assetInventoryPath)) { $assetInventoryPath = Join-Path $Root 'client-assets.json' }
if (Test-Path -LiteralPath $assetInventoryPath) {
    foreach ($asset in (Get-Content -LiteralPath $assetInventoryPath -Raw | ConvertFrom-Json).files) {
        if ($asset.licenseFile -like 'StarBridge.Flutter/assets/font-licenses/*') {
            $fontLicenseRoot = [IO.Path]::GetFullPath((Join-Path $Root 'StarBridge.Flutter/assets/font-licenses')).TrimEnd('\') + '\'
            $fontLicense = [IO.Path]::GetFullPath((Join-Path $Root $asset.licenseFile))
            if (!$fontLicense.StartsWith($fontLicenseRoot, [StringComparison]::OrdinalIgnoreCase)) { throw 'Font license path escaped the reviewed directory.' }
            $reviewedLicensePaths[$fontLicense] = $true
        }
    }
}
$clientPackagingFiles = @(
    "installer/StarBridge.iss",
    "scripts/Build Star Bridge Inno Installer.ps1",
    "scripts/Package Star Bridge.ps1"
)
$serverPayloadPattern =
    '(?i)(?:MyRelaySourceDir|serverProject|serverPublishDir|DestDir:\s*"\{app\}\\RelayServer|Source:.*StarBridge\.Server|Start Star Bridge Relay Server\.cmd";\s*DestDir)'

Push-Location $Root
try {
    # Keep non-ASCII paths as real filesystem paths under both PowerShell 7 and
    # Windows PowerShell 5. Git's default quoted-path output turns them into
    # C-style octal escape sequences that Test-Path cannot inspect safely.
    $trackedFiles = @(& git -c core.quotepath=false ls-files)
    if ($LASTEXITCODE -ne 0) {
        throw "Could not enumerate tracked files."
    }

    # Private media rule (D525, user 12-02): private pictures, notification audio and the own-health model
    # may be tracked only in the private repository under private-media/ (sources the build installs from).
    # Their installed copies stay Git-ignored, .wav files live only in private-media/notification-audio/,
    # and the public export manifest may never name private-media/.
    $privateMediaInstalled = @{}
    $privateMediaManifest = Join-Path $Root 'packaging/private-media/private-media-074.json'
    if (Test-Path -LiteralPath $privateMediaManifest) {
        foreach ($entry in (Get-Content -LiteralPath $privateMediaManifest -Raw -Encoding UTF8 | ConvertFrom-Json).entries) {
            $privateMediaInstalled[([string]$entry.asset).Replace('\', '/').ToLowerInvariant()] = $true
        }
    }
    foreach ($relativePath in $trackedFiles) {
        $gitPath = $relativePath.Replace('\', '/')
        if ($privateMediaInstalled.ContainsKey($gitPath.ToLowerInvariant())) {
            $findings.Add("$relativePath [installed private media copy; keep it ignored, track the source under private-media/]")
            continue
        }
        if ($gitPath -match '(?i)\.wav$' -and $gitPath -notmatch '^private-media/notification-audio/[^/]+\.wav$') {
            $findings.Add("$relativePath [audio outside private-media/notification-audio/]")
            continue
        }
        if ($gitPath -eq 'open-core-manifest.json' -and
            [IO.File]::ReadAllText((Join-Path $Root $relativePath)) -match '(?i)private-media/') {
            $findings.Add("$relativePath [public export names private-media/]")
        }
        if ($gitPath -match $blockedPathPattern) {
            $findings.Add("$relativePath [blocked file type]")
            continue
        }

        $fullPath = Join-Path $Root $relativePath
        if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
            continue
        }

        $extension = [IO.Path]::GetExtension($relativePath).ToLowerInvariant()
        $leafName = [IO.Path]::GetFileName($relativePath)
        if ($textExtensions -notcontains $extension -and
            $leafName -notin @(".gitignore", ".gitattributes", "Dockerfile")) {
            continue
        }

        $text = [IO.File]::ReadAllText($fullPath)
        $isSafetyScanner =
            $gitPath.Equals("scripts/Test Repository Safety.ps1", [StringComparison]::OrdinalIgnoreCase)
        # Verbatim upstream LICENSE/NOTICE files may contain attribution email addresses.
        # Exempt only that signal; all credential, server-address, local-path, and file-type
        # checks below continue to apply to the legal material.
        $isThirdPartyLegalAttributionFile =
            [regex]::IsMatch(
                $gitPath,
                '(?i)^(?:open-core/)?licenses/[^/]*(?:license|notice)[^/]*\.txt$') -or
            $reviewedLicensePaths.ContainsKey([IO.Path]::GetFullPath($fullPath))
        if ($clientPackagingFiles -contains $gitPath -and
            [regex]::IsMatch($text, $serverPayloadPattern)) {
            $findings.Add("$relativePath [server content referenced by client packaging]")
        }
        if (-not $isSafetyScanner) {
            foreach ($entry in $contentPatterns.GetEnumerator()) {
                if ([regex]::IsMatch($text, $entry.Value)) {
                    $findings.Add("$relativePath [$($entry.Key)]")
                }
            }
        }

        if (-not $isThirdPartyLegalAttributionFile) {
            # Inno Setup imports join a function and DLL with an at-sign. Mask
            # only a complete import declaration for the email check; comments,
            # adjacent text and all other sensitive-content checks remain intact.
            $emailText = $text
            if ($extension -eq '.iss') {
                $emailText = [regex]::Replace($text,
                    '(?im)^[ \t]*external[ \t]+''[A-Z_][A-Z0-9_]*@[A-Z0-9_\-]+\.dll[ \t]+(?:stdcall|cdecl)[ \t]*''[ \t]*;', '')
            }
            foreach ($match in [regex]::Matches($emailText, $emailPattern)) {
                $email = $match.Value.ToLowerInvariant()
                # 11-17 用户确认团队联系邮箱可公开: exactly this one address, no domain-wide allowance.
                if ($email -ceq 'scstarbridge.app@gmail.com') { continue }
                if ($email -notmatch '@example\.(?:com|org|net)$' -and
                    $email -notmatch '@example\.(?:invalid|test)$') {
                    $findings.Add("$relativePath [non-example email]")
                    break
                }
            }
        }

        foreach ($match in [regex]::Matches($text, $userPathPattern)) {
            if (-not ($userPathPlaceholders | Where-Object { $match.Groups[1].Value.Equals($_, [StringComparison]::OrdinalIgnoreCase) })) {
                $findings.Add("$relativePath [local user path]")
                break
            }
        }
    }

    $trackedIgnored = @(& git ls-files -ci --exclude-standard)
    foreach ($relativePath in $trackedIgnored) {
        $findings.Add("$relativePath [tracked despite ignore rule]")
    }
}
finally {
    Pop-Location
}

$uniqueFindings = @($findings | Sort-Object -Unique)
if ($uniqueFindings.Count -gt 0) {
    Write-Host "Repository safety check failed:" -ForegroundColor Red
    $uniqueFindings | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
    throw "Remove or replace sensitive repository content before publishing."
}

Write-Host "Repository safety check passed." -ForegroundColor Green
