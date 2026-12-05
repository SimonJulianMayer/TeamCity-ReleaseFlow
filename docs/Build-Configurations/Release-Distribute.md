# Release - Distribute

Downloads artifacts from the successful Publish build, generates checksums, and delivers the files to the enabled destinations.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Release - Distribute |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Deployment |
| Allow personal builds | Disabled |
| Maximum concurrent builds | 1 |

## SMB share — optional

Provide an SMB share reachable from the Windows distribution agent.

| Setting | Value |
| --- | --- |
| Destination root | Set `distribution.smb.root` to the full UNC project folder, e.g. `\\<smb-server>\<share>\ExampleApp` |
| Authentication | SMB account with the required permissions under the destination root |
| Username and password | Store in TeamCity parameters |
| Domain | Set if required by the account; otherwise leave empty |

The account needs to read, create, write, rename, and delete files/directories within the project destination, including temporary upload folders.

The upload step creates a temporary SMB connection using the configured TeamCity credentials and publishes into the project subfolder. It removes the connection during cleanup.

Use the [project parameters](../Parameters.md) for the SMB server, share, account, and domain.

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Distribution | `distribution.packagesDirectory`, `distribution.smb.candidateFolder`, `distribution.smb.domain`, `distribution.smb.password`, `distribution.smb.productionFolder`, `distribution.smb.root`, `distribution.smb.username` |
| Feature flags | `feature.distribution.GitHubRelease.enabled`, `feature.distribution.Smb.enabled`, `feature.hotfix.ReleaseNotesMinimal.enabled` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |
| Release | `release.notes.path` |

### Build configuration parameters

Open **Parameters → Input Parameters** and create the following values.

| Setting | Value |
| --- | --- |
| Display | Normal |

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `distribution.version` | Empty | Configuration | Text | Empty allowed |
| `distribution.smb.target` | Empty | Configuration | Text | Empty allowed |
| `distribution.isProduction` | `false` | Configuration | Text | Regex `^(true\|false)$` |
| `env.RELEASE_SMB_USERNAME` | `%distribution.smb.username%` | Environment | Text | Not empty |
| `env.RELEASE_SMB_PASSWORD` | `%distribution.smb.password%` | Environment | Password | Not empty |
| `env.RELEASE_SMB_DOMAIN` | `%distribution.smb.domain%` | Environment | Text | Empty allowed |

#### How the build uses these values

| Parameter | Purpose |
| --- | --- |
| `distribution.version` | Prepare distribution extracts the version from the tag for both destinations. |
| `distribution.smb.target` | Prepare distribution builds the UNC path for the selected version when SMB is enabled. |
| `distribution.isProduction` | Prepare distribution sets this to `true` for production tags, enabling the GitHub release step. |
| `env.RELEASE_SMB_USERNAME` | Account used to connect to the share. |
| `env.RELEASE_SMB_PASSWORD` | Password for the SMB account. |
| `env.RELEASE_SMB_DOMAIN` | Optional domain for the SMB account. |

## Dependencies

Snapshot dependency on **Publish**:

| Setting | Value |
| --- | --- |
| Enforce revisions synchronization | Enabled |
| Do not run new build if there is a suitable one | Enabled |
| Only use successful builds | Enabled |
| Run build on the same agent | Disabled |
| On failed dependency | Cancel build |
| On failed to start/canceled dependency | Cancel build |

Artifact dependency on **Publish**:

| Setting | Value |
| --- | --- |
| Get artifacts from | Build from the same chain |
| Artifact rules | `* => %distribution.packagesDirectory%` |
| Clean destination paths | Enabled |

Download the release files directly from the Publish artifact root. All files directly in `%distribution.packagesDirectory%` are published to each enabled destination, together with the generated `SHA256SUMS.txt`.

See the [snapshot and artifact dependency diagram](../Build-Chain.md#build-dependencies).

## Build Steps

### PowerShell runner

| Setting | Value |
| --- | --- |
| Runner | PowerShell |
| Edition | Core |
| Version (minimum) | `7.6` |
| Bitness | x64 |
| Script source | Source code |
| Profile | `-NoProfile` |
| Script content | Complete contents of the linked `.ps1` file |
| Execute step | If all previous steps finished successfully |

| Order | Step name | Script | Condition parameter | Operator | Value | Feature |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Prepare distribution | [Prepare-Distribution.ps1](../Scripts/Release-Distribute/Prepare-Distribution.ps1) | — | — | — | Shared preparation for enabled distribution |
| 2 | Upload packages to SMB | [Upload-PackagesToSmb.ps1](../Scripts/Release-Distribute/Upload-PackagesToSmb.ps1) | — | — | — | Optional: SMB distribution |
| 3 | Publish GitHub release | [Publish-GitHubRelease.ps1](../Scripts/Release-Distribute/Publish-GitHubRelease.ps1) | `distribution.isProduction` | equals | `true` | Optional: GitHub publication |

## Build Features

### Build-scoped Token

| Field | Enter / select |
| --- | --- |
| Type | GitHub App installation token |
| Parameter name | `env.GITHUB_TOKEN` |
| Connection | Select the existing GitHub App connection for ExampleApp |
| Accessible repositories | `%github.repository%` |

Enter `%github.repository%` manually in **Accessible repositories**. It resolves to the repository name, for example `example-app`.

Required only for the optional GitHub publication step.

## Triggers

**Finish Build Trigger**:

| Setting | Value |
| --- | --- |
| Build configuration | Publish |
| Trigger after successful build only | Enabled |
| Branch filter | `-:*` and `+:v*`, on separate lines |

Use the finish trigger and both dependencies below to distribute artifacts from the specific completed Publish build.

For manual redistribution, use **Promote → Release - Distribute** on the desired Publish build. See [Operations](../Operations.md).

## Behavior

Both destinations use the same files. If SMB is enabled, the upload must succeed before GitHub publication starts. With SMB disabled, preparation skips the destination path check.

```mermaid
flowchart TD
    Artifacts["Publish release artifacts"] --> Prepare["Prepare distribution and SHA256SUMS.txt"]
    Prepare --> SMB["Upload and verify SMB files if enabled"]
    SMB --> Kind{"Production tag and GitHub enabled?"}
    Kind -->|"no"| Done["Distribution complete"]
    Kind -->|"yes"| Draft["Create or reuse GitHub draft"]
    Draft --> Upload["Upload files and checksums"]
    Upload --> Verified{"All assets verified?"}
    Verified -->|"yes"| Release["Publish release with Latest policy"]
    Verified -->|"no"| Failed["Fail build and retain draft"]
```

### Prepare distribution

Validates the selected version tag and nonempty artifact files, then hashes every file directly in the artifact directory. Creates `%distribution.packagesDirectory%/SHA256SUMS.txt` and sets distribution.version, distribution.smb.target, and distribution.isProduction.

Publish validates artifact names, versions, contents, and completeness. Distribution publishes every file directly in `%distribution.packagesDirectory%`, together with the generated `SHA256SUMS.txt`.

### Upload packages to SMB — optional

| Package type | Destination |
| --- | --- |
| RC | `%distribution.smb.root%\%distribution.smb.candidateFolder%\<version>` |
| Production | `%distribution.smb.root%\%distribution.smb.productionFolder%\<version>` |

Creates a temporary PowerShell connection to the server/share extracted from `distribution.smb.root`, using the credentials stored in TeamCity.

Verifies local artifact hashes against the manifest, copies all files and the manifest into a temporary sibling directory, and verifies the uploaded hashes. It then renames that directory to the version folder. Existing version folders require identical file sets and hashes; differences fail delivery.

Cleanup removes the upload’s temporary folder and mapping. After a process or agent interruption, inspect any remaining `.upload` directory during recovery.

### Publish GitHub release — optional, production only

The GitHub tag must identify the selected build revision. Release notes come from `%release.notes.path%` at that exact revision. For .0 releases, use the matching base-version section. For production patches greater than .0, `feature.hotfix.ReleaseNotesMinimal.enabled=true` selects only the matching hotfix subsection; false retains the full base section.

| Setting | Value |
| --- | --- |
| Release title | Version only, e.g. 2026.11.1.0 |
| Body | Selected release section or hotfix subsection |
| RC publication | Tag and SMB delivery |
| Assets uploaded | Every file directly in the artifact directory, plus SHA256SUMS.txt |
| Publication | Create draft, verify assets, then publish |
| Latest | true only for the numerically newest production tag; false for older production versions |

Publication verifies file size and SHA-256. For older assets lacking a digest, it downloads and hashes the asset. It reuses matching drafts and adds missing assets. An identical published release is accepted. Metadata differences, file differences, and unexpected assets require manual review.

GitHub also supplies source-code archives alongside the uploaded packages and checksum file.

## Verification

Compare the distributed files with the artifacts from the selected **Publish** build and verify `SHA256SUMS.txt`. For SMB, check the version folder. For GitHub, check the title, release notes, assets, and **Latest** label.

## References

- [Finish Build Trigger](https://www.jetbrains.com/help/teamcity/configuring-finish-build-trigger.html)
- [Artifact dependencies](https://www.jetbrains.com/help/teamcity/artifact-dependencies.html)
- [GitHub Releases API](https://docs.github.com/en/rest/releases/releases)
- [GitHub Release Assets API](https://docs.github.com/en/rest/releases/assets)
