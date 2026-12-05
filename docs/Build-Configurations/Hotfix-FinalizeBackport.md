# Hotfix - Finalize Backport

Tags the reviewed backport merge on a four-part release branch such as `release/2026.11.1.1`. Set up [step 5 of Hotfix - Finalize](Hotfix-Finalize.md#build-steps) first.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Hotfix - Finalize Backport |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Disabled |
| Maximum concurrent builds | `1` |

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Feature flags | `feature.hotfix.Finalization.enabled`, `feature.hotfix.ReleasePropagation.enabled` |
| Branches | `git.branch.hotfixSyncPrefix`, `git.branch.production`, `git.branch.releasePrefix` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |
| Release | `release.notes.path`, `release.notes.placeholder` |

### TeamCity-supplied values

| Parameter | Supplied by | Read by | Meaning / effect |
| --- | --- | --- | --- |
| `teamcity.build.branch` | TeamCity | Validation/tagging step | Supplies the exact four-component target version |
| `build.vcs.number` | TeamCity | Validation/tagging step | Identifies the selected PR merge to validate and tag |
| `env.GITHUB_TOKEN` | Token feature | Validation/tagging step | Authorizes read-only validation and the final tag creation |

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

| Order | Step name | Script | Condition parameter | Operator | Value |
| --- | --- | --- | --- | --- | --- |
| 1 | Validate and tag backport | [Validate-AndTagBackport.ps1](../Scripts/Hotfix-FinalizeBackport/Validate-AndTagBackport.ps1) | — | — | — |

## Build Features

### Build-scoped Token

| Field | Enter / select |
| --- | --- |
| Type | GitHub App installation token |
| Parameter name | `env.GITHUB_TOKEN` |
| Connection | Existing GitHub App connection |
| Accessible repositories | `%github.repository%` |

Enter `%github.repository%` manually in **Accessible repositories**. It resolves to the repository name, for example `example-app`.

## Triggers

### VCS Trigger

**Branch filter**

```text
-:*
+:%git.branch.releasePrefix%/*
```

| Setting | Value |
| --- | --- |
| Trigger a build on each check-in | Enabled |
| Queued build can be replaced with a more recent build | Disabled |

The trigger selects release branches. The script processes four-component production patch branches and skips other release branches. A matching merged backport PR authorizes tagging.

## Behavior

```mermaid
flowchart TD
    Main["Original main hotfix"] --> Prepare["Create target and helper from old production tag"]
    Prepare --> PR["Draft PR into release/Base.Patch"]
    PR --> Review["Adapt, check, and merge"]
    Review --> Validate["Validate exact backport merge"]
    Validate --> Tag["vBase.Patch on reviewed merge"]
    Tag --> Packages["Existing tests, Publish, Distribute"]
```

The target's first parent must be its previous production tag. The second parent must be the reviewed helper head. The PR source/title, source hotfix tag, provenance trailers, ancestry, and new notes subsection must all agree. The helper's bounded commit history must retain the prepared `Hotfix-Commit` and `Backport-Base` trailers; later review commits are allowed. Merging newer main history into this helper is rejected.

After validation, the finalizer creates the tag on the reviewed merge and starts the package chain. A matching existing tag is reused; a tag at another revision fails. Classification skips branch creation and direct commits. GitHub publication assigns Latest to the numerically highest production version.

## Verification

After merging a backport PR, check that the production tag points to the reviewed merge and triggers **Publish**. During recovery, preserve both trailers and reuse the same branches, PR, and immutable tag.
