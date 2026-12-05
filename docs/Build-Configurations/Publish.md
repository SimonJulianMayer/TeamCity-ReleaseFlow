# Publish

Builds and packages the selected revision after the synchronized test builds succeed.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Publish |
| Build number format | `%build.counter%` |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Disabled |
| Publish artifacts | Only if build status is successful |
| Artifact paths | `artifacts/app-publish/*` |

## Parameters

### Build configuration parameters

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `app.version` | `0.0.0-ci.1` | Configuration | Text | Not empty |
| `teamcity.vcsTrigger.runBuildInNewEmptyBranch` | `true` | Configuration | Text | Regex `^(true\|false)$` |

Resolve publish version sets `app.version` from the selected tag. Later steps consume that value using their own application's versioning mechanism. Define further application inputs as needed; see the [Publish contract](../Publishing-Contract.md#shared-publish-inputs).

## Dependencies

Snapshot dependency:

| Setting | Value |
| --- | --- |
| Build configuration | Tests - All |
| Enforce revisions synchronization | Enabled |
| Do not run new build if there is a suitable one | Enabled |
| Only use successful builds | Enabled |
| Run build on the same agent | Disabled |
| On failed dependency | Cancel build |
| On failed to start/canceled dependency | Cancel build |

Publish exposes release files **directly at the artifact root**. Downstream artifact rules must therefore use `* => %distribution.packagesDirectory%`.

See the [snapshot and artifact dependency diagram](../Build-Chain.md#build-dependencies).

## Build Steps

Run **Resolve publish version** first. In steps 2 and 3, replace each marked `throw` with your own validation, build, or packaging code. Each placeholder fails the step until you implement it.

Settings for **Resolve publish version** and for either PowerShell template:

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

| Order | Step name | Implementation |
| --- | --- | --- |
| 1 | Resolve publish version | [Resolve-PublishVersion.ps1](../Scripts/Publish/Resolve-PublishVersion.ps1) |
| 2 | Validate publish configuration (application-specific) | [Validate-PublishConfiguration.ps1](../Scripts/Publish/Validate-PublishConfiguration.ps1) |
| 3 | Build, publish, and package (application-specific) | [Publish-ApplicationVariants.ps1](../Scripts/Publish/Publish-ApplicationVariants.ps1) |

## Triggers

### VCS Trigger

**Branch filter**

```text
-:*
+:v*
```

| Setting | Value |
| --- | --- |
| Trigger a build on changes in snapshot dependencies | Disabled |
| Trigger a build on each check-in | Disabled |
| Include several check-ins in a build if they are from the same committer | Disabled |
| Quiet period | Do not use |
| Queued build can be replaced with a more recent build | Disabled |
| Additional Trigger rules | None |

## Behavior

A version tag starts Publish and its synchronized test chain. Successful application steps produce the release artifacts required by the [Publish contract](../Publishing-Contract.md). The finish trigger starts distribution for that completed Publish build.

## Verification

During the next application release, verify the selected revision, version, integer build number, complete package contents, and artifact paths against the Publish contract.
