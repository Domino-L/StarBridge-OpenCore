Set-StrictMode -Version 2.0

function Get-StarBridgeReleaseCatalog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root
    )

    $catalogPath = Join-Path ([IO.Path]::GetFullPath($Root)) "release-notes\catalog.json"
    if (-not (Test-Path -LiteralPath $catalogPath -PathType Leaf)) {
        throw "Release notes catalog was not found: $catalogPath"
    }

    $catalog = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -eq $catalog -or [int]$catalog.schemaVersion -ne 1) {
        throw "Unsupported release-notes catalog schema: $catalogPath"
    }

    $entries = @($catalog.entries)
    if ([string]::IsNullOrWhiteSpace([string]$catalog.currentVersion) -or $entries.Count -eq 0) {
        throw "Release-notes catalog is incomplete: $catalogPath"
    }

    $current = @($entries | Where-Object {
        [string]$_.version -eq [string]$catalog.currentVersion
    })
    if ($current.Count -ne 1) {
        throw "Release-notes catalog must contain exactly one current entry for $($catalog.currentVersion)."
    }

    return [pscustomobject]@{
        Path           = $catalogPath
        CurrentVersion = [string]$catalog.currentVersion
        Current        = $current[0]
        Entries        = $entries
    }
}

function Get-StarBridgeCurrentReleaseNotes {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root,

        [string]$ExpectedVersion = ""
    )

    $catalog = Get-StarBridgeReleaseCatalog -Root $Root
    if (-not [string]::IsNullOrWhiteSpace($ExpectedVersion) -and
        $catalog.CurrentVersion -ne $ExpectedVersion.Trim()) {
        throw "Release-notes version '$($catalog.CurrentVersion)' does not match '$ExpectedVersion'."
    }

    $entry = $catalog.Current
    $highlights = @($entry.highlights | ForEach-Object { [string]$_ })
    if ([string]::IsNullOrWhiteSpace([string]$entry.title) -or
        [string]::IsNullOrWhiteSpace([string]$entry.summary) -or
        [string]::IsNullOrWhiteSpace([string]$entry.publishedOn) -or
        $highlights.Count -eq 0 -or
        @($highlights | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
        throw "Current release-notes entry is incomplete for $($catalog.CurrentVersion)."
    }

    $body = @([string]$entry.summary) + @($highlights | ForEach-Object { "- $_" })
    # Optional poster block for the update dialog. It stays plain text so older clients show it as ordinary notes.
    $poster = if ($entry.PSObject.Properties['poster']) { $entry.poster } else { $null }
    if ($null -ne $poster) {
        if ($catalog.CurrentVersion.Split('.').Count -ne 3) {
            throw "Only a major update (three-part version) can have a poster block: $($catalog.CurrentVersion)."
        }
        $cards = @($poster.cards)
        # 3 to 4 key points: the 0.7.3+ update dialog shows at most four (user 11-22, TODO 51).
        if ([string]::IsNullOrWhiteSpace([string]$poster.headline) -or $cards.Count -lt 3 -or $cards.Count -gt 4 -or
            @($cards | Where-Object { [string]::IsNullOrWhiteSpace([string]$_.label) -or [string]::IsNullOrWhiteSpace([string]$_.text) }).Count -gt 0) {
            throw "Poster block is incomplete for $($catalog.CurrentVersion)."
        }
        $head = @("# $([string]$poster.headline)")
        if ($poster.PSObject.Properties['subline'] -and -not [string]::IsNullOrWhiteSpace([string]$poster.subline)) {
            $head += [string]$poster.subline
        }
        $head += @($cards | ForEach-Object { "- $([char]0x3010)$([string]$_.label)$([char]0x3011)$([string]$_.text)" })
        $body = $head + @('', "## $([string]$entry.title)") + $body
    }
    $heroFile = $null
    $heroSha256 = $null
    if ($null -ne $poster -and $poster.PSObject.Properties['hero']) {
        $hero = $poster.hero
        if ($null -eq $hero -or -not $hero.PSObject.Properties['file']) { throw 'Hero file is required.' }
        $relative = [string]$hero.file
        # ASCII repository-relative paths only; reject traversal and NTFS streams.
        if ($relative -cnotmatch '^release-notes/art/[A-Za-z0-9_-][A-Za-z0-9_./-]*$' -or
            @($relative.Split('/') | Where-Object { $_ -eq '.' -or $_ -eq '..' -or $_ -eq '' }).Count -gt 0) {
            throw 'Hero must be an ASCII JPEG path within release-notes/art/.'
        }
        $repoRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\')
        $artRoot = [IO.Path]::GetFullPath((Join-Path $repoRoot 'release-notes/art')).TrimEnd('\') + '\'
        $heroFile = [IO.Path]::GetFullPath((Join-Path $repoRoot $relative))
        if (-not $heroFile.StartsWith($artRoot, [StringComparison]::OrdinalIgnoreCase) -or
            -not (Test-Path -LiteralPath $heroFile -PathType Leaf)) { throw 'Hero file is missing or outside release-notes/art/.' }
        $item = Get-Item -LiteralPath $heroFile
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Redirected hero paths are not allowed.' }
        for ($node = $item.Directory; $null -ne $node; $node = $node.Parent) {
            if (($node.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Redirected hero paths are not allowed.' }
            if ($node.FullName -eq $repoRoot) { break }
        }
        if ($item.Length -lt 3 -or $item.Length -gt 3145728) { throw 'Hero must be a JPEG no larger than 3 MiB.' }
        $heroBytes = [IO.File]::ReadAllBytes($heroFile)
        if ($heroBytes.Length -lt 3 -or $heroBytes.Length -gt 3145728 -or
            $heroBytes[0] -ne 255 -or $heroBytes[1] -ne 216 -or $heroBytes[2] -ne 255) { throw 'Invalid hero JPEG.' }
        Add-Type -AssemblyName System.Drawing
        $heroStream = New-Object IO.MemoryStream(, $heroBytes)
        $heroImage = $null
        try {
            $heroImage = [Drawing.Image]::FromStream($heroStream)
            if ($heroImage.Width -lt 1280 -or $heroImage.Height -lt 1280 -or
                $heroImage.Width -gt 3840 -or $heroImage.Height -gt 3840) {
                throw 'Hero width and height must each be between 1280 and 3840 pixels.'
            }
        }
        catch { throw 'Hero must be a decodable JPEG with width and height each between 1280 and 3840 pixels.' }
        finally {
            if ($null -ne $heroImage) { $heroImage.Dispose() }
            $heroStream.Dispose()
        }
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $heroSha256 = ([BitConverter]::ToString($sha.ComputeHash($heroBytes))).Replace('-', '').ToLowerInvariant() }
        finally { $sha.Dispose() }
        $label = -join @([char]0x4e3b, [char]0x56fe, [char]0x6821, [char]0x9a8c)
        if (@($body | Where-Object { $_ -match ([regex]::Escape($label) + ' sha256=') }).Count -gt 0) { throw 'Hero checksum line is reserved for release tooling.' }
        $body += "$label sha256=$heroSha256 bytes=$($heroBytes.Length)"
    }
    $notes = $body -join [Environment]::NewLine
    if ($notes.Length -gt 16384) {
        throw "Release notes for $($catalog.CurrentVersion) exceed the update manifest limit."
    }

    $result = [pscustomobject]@{
        Version     = $catalog.CurrentVersion
        PublishedOn = [string]$entry.publishedOn
        Title       = [string]$entry.title
        Summary     = [string]$entry.summary
        Highlights  = $highlights
        Notes       = $notes
    }
    if ($null -ne $heroFile) {
        $result | Add-Member -NotePropertyName HeroFile -NotePropertyValue $heroFile
        $result | Add-Member -NotePropertyName HeroSha256 -NotePropertyValue $heroSha256
    }
    return $result
}

# TODO 51 (user 11-22): from the first three-part version after 0.7.3, every release has a summary
# for the update dialog: catalog `poster` with 3 to 4 cards, and release-notes/<version>.md starting
# with exactly that block, so the signed notes are parsed by the 0.7.3+ dialog (UpdateAnnouncement):
#   # <headline>
#   <subline, optional>
#   - [label]text            (U+3010 label U+3011 text; 3 to 4 lines, same order as the catalog)
#   ## ...                     (the full notes follow; nothing else starting with - or * before it)
# Four-part fix versions and 0.7.3 and earlier are exempt.
function Assert-StarBridgeReleaseNotesSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root
    )

    $catalog = Get-StarBridgeReleaseCatalog -Root $Root
    $version = $catalog.CurrentVersion
    $parts = $version.Split('.')
    $parsed = $null
    if ($parts.Count -ne 3 -or -not [Version]::TryParse($version, [ref]$parsed) -or $parsed -le [Version]'0.7.3') {
        return [pscustomobject]@{ Version = $version; Required = $false; Cards = 0 }
    }

    $entry = $catalog.Current
    $poster = if ($entry.PSObject.Properties['poster']) { $entry.poster } else { $null }
    if ($null -eq $poster) { throw "Release $version needs a summary (catalog poster with 3 to 4 cards)." }
    $cards = @($poster.cards)
    if ([string]::IsNullOrWhiteSpace([string]$poster.headline) -or $cards.Count -lt 3 -or $cards.Count -gt 4) {
        throw "Release $version summary must have a headline and 3 to 4 cards (has $($cards.Count))."
    }
    # The dialog strips the test-version mark from the headline; keep it at the end only (scheduler 11-22).
    $testMark = -join @([char]0xFF08, [char]0x6D4B, [char]0x8BD5, [char]0x7248, [char]0xFF09)
    $headlineText = ([string]$poster.headline).Trim()
    $markAt = $headlineText.IndexOf($testMark, [StringComparison]::Ordinal)
    if ($markAt -ge 0 -and ($markAt -ne $headlineText.Length - $testMark.Length -or $headlineText.LastIndexOf($testMark, [StringComparison]::Ordinal) -ne $markAt)) {
        throw "Release $version summary headline must carry the test-version mark only at its end."
    }
    # Review CX-NOTES-074-SUMMARY-R P1: the dialog's patterns use '.', which stops at any line separator,
    # and a headline that is only the mark would show an empty title.
    $lineBreak = '[\r\n\u000B\u000C\u0085\u2028\u2029]'
    $subText = if ($poster.PSObject.Properties['subline']) { [string]$poster.subline } else { '' }
    # Review R2: invisible characters (BOM, zero-width) are not whitespace to .NET but Dart trims some
    # of them, so an "empty" title or point could pass; they have no place in notes text at all.
    $invisible = '[\uFEFF\u200B\u200C\u200D\u2060\u00AD]'
    if ([string]$poster.headline -match $lineBreak -or $subText -match $lineBreak -or
        [string]$poster.headline -match $invisible -or $subText -match $invisible -or
        [string]::IsNullOrWhiteSpace($headlineText.Replace($testMark, ''))) {
        throw "Release $version summary headline or subline is empty or spans lines."
    }
    $open = [string][char]0x3010; $close = [string][char]0x3011
    $expected = @()
    foreach ($card in $cards) {
        $label = [string]$card.label; $text = [string]$card.text
        if ([string]::IsNullOrWhiteSpace($label) -or [string]::IsNullOrWhiteSpace($text) -or
            $label.Contains($close) -or ($label + $text) -match $lineBreak -or ($label + $text) -match $invisible) {
            throw "Release $version summary has an empty or malformed card."
        }
        # Same as the dialog: trailing spaces on a line do not count (review P1).
        $expected += ("- $open$label$close$text").TrimEnd()
    }

    $notesPath = Join-Path ([IO.Path]::GetFullPath($Root)) ("release-notes\$version.md")
    if (-not (Test-Path -LiteralPath $notesPath -PathType Leaf)) { throw "Release notes file is missing: release-notes/$version.md" }
    $lines = ([IO.File]::ReadAllText($notesPath, [Text.Encoding]::UTF8)).Replace("`r`n", "`n").Split("`n")
    $start = 0
    while ($start -lt $lines.Count -and [string]::IsNullOrWhiteSpace($lines[$start])) { $start++ }
    if ($start -ge $lines.Count -or $lines[$start].Trim() -cne ('# ' + [string]$poster.headline).Trim()) {
        throw "release-notes/$version.md must start with '# $([string]$poster.headline)'."
    }
    $bodyAt = -1
    for ($i = $start + 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim().StartsWith('## ')) { $bodyAt = $i; break } }
    $after = if ($bodyAt -ge 0 -and $bodyAt -lt $lines.Count - 1) { @($lines[($bodyAt + 1)..($lines.Count - 1)]) } else { @() }
    if ($bodyAt -lt 0 -or @($after | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -eq 0) {
        throw "release-notes/$version.md needs the full notes under a '## ' heading after the summary."
    }
    $bullets = @(); $paragraphs = @()
    $head = if ($bodyAt - 1 -ge $start + 1) { @($lines[($start + 1)..($bodyAt - 1)]) } else { @() }
    foreach ($line in @($head | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })) {
        if ($line.StartsWith('-') -or $line.StartsWith('*')) { $bullets += $line } else { $paragraphs += $line }
    }
    if (($bullets -join "`n") -cne ($expected -join "`n")) {
        throw "release-notes/$version.md summary lines differ from the catalog cards (or contain other - or * lines)."
    }
    $subline = if ($poster.PSObject.Properties['subline']) { [string]$poster.subline } else { '' }
    if (($paragraphs -join ' ') -cne $subline.Trim()) {
        throw "release-notes/$version.md summary paragraph differs from the catalog subline."
    }
    return [pscustomobject]@{ Version = $version; Required = $true; Cards = $cards.Count }
}
