# Data Rights and Provenance

Apache License 2.0 applies only to original StarBridge-authored code and to
data expressly identified as Apache-2.0.

Game names, internal identifiers, factual game information, third-party
database content, and official localization content remain subject to the
rights and terms of their respective owners.

Chinese ship display names in the runtime pack follow the established Star
Citizen Chinese community translations used by StarBridge. They are presented
as an unofficial, fan-maintained mapping. Public inclusion records
compatibility and display behavior; it does not represent the mapping as an
official Star Citizen localization or as original StarBridge-authored
translation.

Unknown or undocumented source material does not become Apache-2.0 merely
because it is stored in a Git repository.

| Path | Origin | StarBridge contribution | License status |
| --- | --- | --- | --- |
| `data/location-names/navigation-station-display-map.json` | Identifiers and station/system names already present in the existing StarBridge location name pack | Explicit display pairings and four gateway captions with host-system context; no raw XML or business IDs | Apache-2.0 applies to the authored pairing structure, selection, and caption composition, not to underlying game identifiers or names. Traceable source and validation limits are recorded in the adjacent provenance file |
| `data/location-names/location-aliases-unpacked.json` | Links between game identifiers from locally unpacked game data and existing catalog identifiers | Identifier links and review tiers only, without display names. Raw unpacked files stay outside the repository | Apache-2.0 covers the authored link structure, selection, and tier assignments only. StarBridge claims no license over the game identifiers |
| `data/location-names/location-aliases-unpacked.provenance.json` | Provenance for links between game identifiers | Records source builds and review methodology, without display names. Raw unpacked files stay outside the repository | Apache-2.0 covers the authored link structure, selection, and tier assignments only. StarBridge claims no license over the game identifiers |
| `data/ship-names/ship-name-pack.json` | Community Chinese ship translations compiled from the historical StarBridge compatibility table; exact per-entry upstream attribution remains pending | Complete normalized runtime-code, readable English-name, Chinese-display-name and alias mappings for the client | Apache-2.0 applies only to the StarBridge-authored schema, selection, normalization and compilation. No Apache-2.0 claim is made for community translations, underlying game identifiers, names or marks. Public or binary redistribution remains subject to documenting upstream permission |
| `data/ship-names/ship-name-pack.schema.json` | StarBridge-authored schema | Complete schema and validation contract | Apache-2.0 |
| `data/ship-names/ship-name-pack.provenance.json` | Pack-wide provenance coverage plus entry-level overrides for independently verified rows | Records the rights boundary once for the complete pack and preserves stronger evidence where available | Included in the public source package for audit, but not copied into the desktop client output |
| `StarBridge.Desktop/Data/location-names-zh.txt` | Runtime identifiers are game-derived; runtime-code pairings and field observations are independently compiled by StarBridge; Chinese display names have mixed provenance, including independently authored text and text adapted from the SC Toolbox translation data (`StarCitizenToolBox/LocalizationData`) | Mapping selection and structure, field validation, confidence handling, fallback behavior, and independently authored display text | The original StarBridge contributions may be covered by Apache-2.0, but no Apache-2.0 claim is made for third-party or provenance-pending Chinese translations; the complete file is excluded from the public source package until entry-level review is complete |
| `StarBridge.Desktop/Data/starbridge_location_catalog.json` | Generated from game-derived StarMap XML, localization data, LayerBackups object-container chains, SCM catalogue data, and community Chinese localization | Runtime normalization, alias resolution, hierarchy validation, confidence boundaries, and the generated catalogue structure | Excluded from the public source package pending source-by-source redistribution review. The public client must continue to build and fall back safely without this catalogue |
| `StarBridge.Desktop/Data/ship-names-zh.txt` | Historical compatibility table with incomplete entry-level provenance | Private migration source and optional legacy local lookup behavior | Excluded from the public source package. It does not override public pack entries and is not required by the public client |
| `StarBridge.Desktop/Data/ship-catalog.tsv` | Historical compilation; exact source records are incomplete | Selection, structure, and annotations require row-level review | Excluded from the public source package pending provenance review |
| `StarBridge.Flutter/assets/daily-sign/ships-v1.json` | Generated from `StarBridge.Desktop/Data/ship-catalog.tsv` (English and Chinese names, role) joined with the daily-sign ship keys of the server index | Key table that lets the daily-sign card and the Host name a drawn ship | Retains the source catalogue's rights boundary: Git-ignored, kept on the packaging machine only, and excluded from the public source package. The Host embeds it only when restricted game data is enabled |
| `StarBridge.Desktop/Data/ship-loaner-matrix.tsv` | Historical internal compilation; the public RSI Loaner Ship Matrix is the canonical verification reference, but row-level comparison is still pending | Chinese display names, normalization, display rules, hidden tags, and runtime integration | Excluded from the public source package until row-level verification and third-party redistribution review are complete; no Apache-2.0 claim is made for official RSI text or marks |

## Public build behavior

`StarBridge.Desktop/Data/ship-display-review-v3.json` is a private, display-only
derivative of the reviewed ship catalogue. It retains the source catalogue's
rights boundary, is Git-ignored, and is not embedded when restricted game data
is disabled. Its local integration does not approve public source or binary
redistribution. Generic overlay parsing and rendering code remains independent
of this optional data.

`StarBridge.Flutter/assets/daily-sign/ships-v1.json` follows the same rule. It is
Git-ignored and present only on the packaging machine; an official package is
not built without it. Without it, the daily-sign card shows a generic line in
place of the ship name and the draw itself is unchanged.

The public desktop build sets `StarBridgeIncludeRestrictedGameData=false`.
Missing restricted catalogues are treated as optional data. The client first
uses the complete public `ship-name-pack.json`, then any explicitly enabled
local compatibility table, and finally manufacturer-aware English inference
plus a readable runtime-identifier fallback. The public client therefore keeps
its complete Chinese ship-name display without shipping the private migration
source or silently relicensing the historical table as a whole.

The SC Toolbox application repository is GPL-3.0, but its translation data is
maintained in a separate repository. The translation data repository did not
contain an explicit redistribution license when reviewed on 2026-07-25
(snapshot `01a2a3f75eb893265a3ed7c6f47612db5dac9f99`). The application
repository's GPL-3.0 license is therefore not treated as permission to
redistribute or relicense the separate translation data.

Official binary distributions are a separate distribution. Exclusion from the
public repository does not by itself make binary redistribution lawful, and
presence in an official binary does not place that data under Apache-2.0.

## Official binary media evidence

The public registry uses a controlled `rightsBasisType` vocabulary:

- `unverified`
- `rights-holder-owned`
- `redistribution-license`
- `written-permission`
- `official-policy`
- `public-domain`
- `maintainer-recording-no-written-license`

`maintainer-recording-no-written-license` states exactly what it says: the
maintainer recorded the media in the game, holds no written license from the
rights holder, and personally decided to ship it in the official binary. It is
a recorded decision, not a grant of rights, and it never covers public source.

`unverified` means the source and redistribution permission are not verified.
It is not a claim of permission. The repository media audit
(`scripts/Test StarBridge Third Party Media.ps1`) refuses an `unverified` group
in the packaging paths that run it, which are the WPF-era installer and update
scripts. **The Flutter official binary does not run this audit.**

From 0.7.3 the ship pictures in the Flutter official binary come from the
official ship pictures of Roberts Space Industries (from its ship data and
store pages) for 257 of the 258 catalog ships. Constellation Phoenix
Emerald uses the official picture of the Constellation Phoenix, as no
separate one exists. The pictures are only
resized. No source has granted StarBridge a licence: shipping them is the
maintainer's decision for a non-commercial release, and they are not in the
public source. The system maps are unchanged and remain `unverified`. The
home scene videos ship in that binary only, under
`maintainer-recording-no-written-license`. None of this media is authorized by
the rights holder, and none of it is in the public source package.

The 0.7.3 Flutter official binary also shows ship makers' marks from the Star
Citizen Fan Kit, unchanged, in `assets/ships/catalog-maker-*.png`, under the Fan
Kit agreement and with its notice. They are not in the public source. Without
them the client names each maker in words.

The 0.7.3 Flutter official binary also embeds a table of default key bindings in
the Host, with the game's English action names. It was converted from the game's
`defaultProfile.xml` and English `global.ini`, and those bindings and names belong
to Cloud Imperium. This is the maintainer's own
decision for a non-commercial release, recorded on 2026-11-03. It is not a grant
of rights. The table is not in the public source package, whose key bindings page
lists only the keys a player changed. If the rights holder objects, the table is
withdrawn from the next release, and the page falls back to that same list with
no other change. At runtime the client reads only the player's own
`actionmaps.xml` and, in the official binary, action names from the `global.ini`
for the selected language under the game's `data\Localization` folder, when there
is one. It never opens the game's data archive, and no community translation is
bundled in any package.

The 0.7.3 Flutter official binary also ships ship silhouettes in
`assets/ships/catalog-silhouettes.bin`. StarBridge generated these outlines from
ship 3D models, and the outlines follow Cloud Imperium's ship designs. This
is the maintainer's own decision for a non-commercial release, recorded on
2026-11-02. It is not a grant of rights. The silhouettes are not in the public
source package, which keeps the category icons. If the rights holder objects,
the silhouettes are withdrawn from the next release, and the client falls back to
the category icons with no other change. The model files themselves are not kept
in any repository or package.

A group approved for the audited paths must register a repository-relative `evidencePath` below
`.private-ops/third-party-media-rights/`, the evidence file's SHA-256 in
`evidenceSha256`, and an optional `permissionExpiresAt`. A null expiry means
that the recorded grant does not state an expiry; it is not a substitute for
reviewing revocation or policy changes.

Private evidence files are deliberately ignored by Git and are not distributed
in source archives, installers, update payloads, or public audit reports. The
repository-mode audit verifies that each evidence file exists, is not reached
through a reparse point, matches its registered SHA-256, and is not expired.
The payload-mode audit validates the public registration fields and expiry
without requiring the private evidence file to be bundled.

## Adding or restoring data

Before adding a data file to the public source package, record:

- `SourceType`
- `SourceName`
- `SourceReference`
- `SnapshotDate`
- `VerifiedDate`
- `LicenseOrPermission`
- `Maintainer`

For row-based catalogues, record these fields per row or provide a traceable
source manifest covering every row. Prices and live game status must include a
snapshot date.
