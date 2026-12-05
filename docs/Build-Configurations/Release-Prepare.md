# Release - Prepare

Finalizes the release notes, tags the first candidate, and opens PRs into `main` and `dev`.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Release - Prepare |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Disabled |
| Maximum concurrent builds | 1 |

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Feature flags | `feature.mergeback.AutoMerge.enabled`, `feature.release.CandidateMergeBack.enabled`, `feature.release.Preparation.enabled` |
| Branches | `git.branch.development`, `git.branch.mergeBackPrefix`, `git.branch.production`, `git.branch.releasePrefix` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |
| Release | `release.notes.path`, `release.notes.placeholder` |

### Build configuration parameters

Open **Parameters → Input Parameters** and create the following values.

| Setting | Value |
| --- | --- |
| Display | Normal |

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `release.prepare.required` | `false` | Configuration | Text | Regex `^(true\|false)$` |
| `release.pr.required` | `false` | Configuration | Text | Regex `^(true\|false)$` |
| `teamcity.vcsTrigger.runBuildInNewEmptyBranch` | `true` | Configuration | Text | Regex `^(true\|false)$` |

#### How the build uses these values

| Parameter | Purpose |
| --- | --- |
| `release.prepare.required` | Step 1 enables step 2 when the preparation commit or first tag still needs to be created. |
| `release.pr.required` | Step 1 enables steps 3 and 4 for a new release or a retry while `rc.1` is still the branch tip. |
| `teamcity.vcsTrigger.runBuildInNewEmptyBranch` | Lets a new branch or tag trigger a build even if TeamCity already knows the commit. |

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
| 1 | Validate release preparation | [Validate-ReleasePreparation.ps1](../Scripts/Release-Prepare/Validate-ReleasePreparation.ps1) | — | — | — |
| 2 | Prepare release commit and tag | [Prepare-ReleaseCommitAndTag.ps1](../Scripts/Release-Prepare/Prepare-ReleaseCommitAndTag.ps1) | `release.prepare.required` | equals | `true` |
| 3 | Create release pull requests | [Create-ReleasePullRequests.ps1](../Scripts/Release-Prepare/Create-ReleasePullRequests.ps1) | `release.pr.required` | equals | `true` |
| 4 | Enable auto-merge into dev | [Enable-AutoMergeIntoDev.ps1](../Scripts/Release-Prepare/Enable-AutoMergeIntoDev.ps1) | `release.pr.required` | equals | `true` |

## Build Features

### Build-scoped Token

| Field | Enter / select |
| --- | --- |
| Type | GitHub App installation token |
| Parameter name | `env.GITHUB_TOKEN` |
| Connection | Select the existing GitHub App connection for ExampleApp |
| Accessible repositories | `%github.repository%` |

Enter `%github.repository%` manually in **Accessible repositories**. It resolves to the repository name, for example `example-app`.

## Triggers

### VCS Trigger

**Branch filter**

```text
-:*
+:release/*
```

| Setting | Value |
| --- | --- |
| Trigger a build on changes in snapshot dependencies | Disabled |
| Trigger a build on each check-in | Disabled |
| Include several check-ins in a build if they are from the same committer | Disabled |
| Quiet period | Use default value (60 seconds) |
| Queued build can be replaced with a more recent build | Enabled |
| Additional Trigger rules | None |

Reruns reuse the preparation commit and its candidate tag.

## Behavior

Four-component branches such as `release/2026.11.1.1` use [Hotfix - Finalize Backport](Hotfix-FinalizeBackport.md). This classifier resets its decision flags and skips those branches.

See [how the merge-back PR integrates the tagged revision](../GitWorkflow.md#merge-back-process).

Validation resets both flags to false and requires the selected revision to be the current release branch head. An existing RC1 tag must belong to that history. At RC1 HEAD, PR setup can recover missing PRs; later revisions skip initial setup. Initial preparation requires exactly one development placeholder or an already finalized matching heading.

The preparation step finalizes `Documentation/ReleaseNotes.md`, creates the preparation commit through GitHub, and tags it `v<version>-rc.1`. Branch updates use `force=false`. For recovery after notes finalization, HEAD must carry the expected preparation commit message. Conflicting existing tags fail validation.

Step 3 reads the candidate SHA from the RC1 tag because the preparation commit is created during this build. It opens or verifies the draft PR into `main` and prepares the merge-back through `merge-back/<version>-rc.1`. It marks the dev PR ready only after merging current dev into that branch successfully. Conflicts remain in the same draft PR.

Step 4 enables auto-merge using a merge commit. Draft merge-back PRs are skipped. After resolving conflicts manually, rerun preparation so the auto-merge step also executes.

## Verification

On a normal release-branch event, observe the finalized notes, one rc.1 tag, a draft main PR, and one helper PR into dev. The helper must include current dev before its required checks and auto-merge. If recovery is needed, the same candidate and helper PR must be reused.
