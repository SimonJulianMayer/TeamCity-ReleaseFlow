# Publish contract and templates

Use [Publish](Build-Configurations/Publish.md) to build and validate your application. [Release - Distribute](Build-Configurations/Release-Distribute.md) takes the files from that successful build.

## Required inputs and outputs

| Item | Contract |
| --- | --- |
| Source revision | Publish and its test dependencies use the selected tag's commit |
| RC version | `2030.2.0-rc.1` from tag `v2030.2.0-rc.1` |
| Production version | `2030.2.0.0` from tag `v2030.2.0.0` |
| Publish responsibility | Check the version, filenames, and contents of every expected package |
| Artifact publication | Successful builds only; distributable files directly at the artifact root |
| Distribution download | `* => %distribution.packagesDirectory%`, from the same chain, clean destination |
| Files distributed | Every file directly in `%distribution.packagesDirectory%`, regardless of prefix or extension |
| Checksums | Distribution generates `SHA256SUMS.txt` for those files and publishes it alongside them |
| Directories | Package directories into archives before artifact publication |
| Release notes | Available at `%release.notes.path%` in the tagged commit |

For example, a library might publish `library.tar.gz` and `api-docs.zip`. **Publish** exposes both files at the artifact root. **Release - Distribute** downloads them into `packages` and uploads them to each enabled destination. Reserve `SHA256SUMS.txt` for the generated manifest.

Preparation requires a nonempty file set, verifies nonempty files, and calculates SHA-256 hashes. SMB delivery and GitHub publication verify those hashes against the manifest. The same-chain artifact dependency binds the files to the selected Publish build.

## Shared version resolution

Use [Resolve-PublishVersion.ps1](Scripts/Publish/Resolve-PublishVersion.ps1) as the first Publish step. It resolves the workflow version from the selected tag and sets `app.version` for the following application steps.

## Application-specific Publish code

| Step | Template | Replace the marked regions |
| --- | --- | --- |
| Validate publish configuration | [Validate-PublishConfiguration.ps1](Scripts/Publish/Validate-PublishConfiguration.ps1) | `BEGIN YOUR VALIDATION CODE` through `END YOUR VALIDATION CODE` |
| Build, publish, and package | [Publish-ApplicationVariants.ps1](Scripts/Publish/Publish-ApplicationVariants.ps1) | `BEGIN YOUR BUILD / PUBLISH CODE` and `BEGIN YOUR PACKAGING CODE`, each through its matching END marker |

Replace every marked `throw` with working code. An unfilled section fails the build. Build in `$workRoot` and write the final packages to `$artifactRoot` during packaging. The script clears the artifact directory before packaging, checks for output files, and removes the temporary workspace when it finishes.

If you use another TeamCity runner, pass it the resolved version and publish the same output directory.

## Shared Publish inputs

Create these on **Publish → Parameters**:

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `app.version` | `0.0.0-ci.1` | Configuration | Text | Not empty |
| `teamcity.vcsTrigger.runBuildInNewEmptyBranch` | `true` | Configuration | Text | Regex `^(true\|false)$` |

Resolve publish version supplies `app.version`. Create any further inputs required by your own implementation on the appropriate configuration or project.

## Artifact output

| Setting | Example value |
| --- | --- |
| Application artifact output directory | `artifacts/app-publish` |
| Publish → General Settings → Artifact paths | `artifacts/app-publish/*` |
| Distribute → Publish artifact dependency → Artifact rules | `* => %distribution.packagesDirectory%` |

Match the artifact rule to the directory your code actually writes. Publish validates the version, complete file set, filenames, and contents before succeeding. Distribution transfers the downloaded files and verifies their checksums.
