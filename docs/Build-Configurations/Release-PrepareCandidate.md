# Release - Prepare Candidate

Tags each qualifying fix merged into a release branch and opens a merge-back PR into `dev`.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Release - Prepare Candidate |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Disabled |
| Maximum concurrent builds | 1 |

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Feature flags | `feature.mergeback.AutoMerge.enabled`, `feature.release.CandidateMergeBack.enabled`, `feature.release.CandidatePreparation.enabled` |
| Branches | `git.branch.development`, `git.branch.mergeBackPrefix`, `git.branch.releasePrefix` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |

### Build configuration parameters

Open **Parameters → Input Parameters** and create the following values.

| Setting | Value |
| --- | --- |
| Display | Normal |

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `candidate.version` | Empty | Configuration | Text | Empty allowed |
| `candidate.mergeback.required` | `false` | Configuration | Text | Regex `^(true\|false)$` |

#### How the build uses these values

| Parameter | Purpose |
| --- | --- |
| `candidate.version` | Step 1 reads or creates the RC tag and passes its version to the merge-back steps. |
| `candidate.mergeback.required` | Step 1 enables steps 2 and 3 once it verifies the candidate. |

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
| 1 | Determine and tag release candidate | [Determine-AndTagReleaseCandidate.ps1](../Scripts/Release-PrepareCandidate/Determine-AndTagReleaseCandidate.ps1) | — | — | — |
| 2 | Create candidate merge-back pull request | [Create-CandidateMergeBackPullRequest.ps1](../Scripts/Release-PrepareCandidate/Create-CandidateMergeBackPullRequest.ps1) | `candidate.mergeback.required` | equals | `true` |
| 3 | Enable candidate merge-back auto-merge | [Enable-CandidateMergeBackAutoMerge.ps1](../Scripts/Release-PrepareCandidate/Enable-CandidateMergeBackAutoMerge.ps1) | `candidate.mergeback.required` | equals | `true` |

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
| Trigger a build on each check-in | Enabled |
| Include several check-ins in a build if they are from the same committer | Disabled |
| Quiet period | Use default value (60 seconds) |
| Queued build can be replaced with a more recent build | Disabled |
| Additional Trigger rules | None |

Process every relevant merge separately.

## Behavior

Four-component branches such as `release/2026.11.1.1` use [Hotfix - Finalize Backport](Hotfix-FinalizeBackport.md). This classifier resets its decision flags and skips those branches.

See [how the merge-back PR integrates the tagged revision](../GitWorkflow.md#merge-back-process).

The first step processes explicit merged-PR commits on a release branch. It requires at least two parents, exactly one associated merged PR targeting that release branch, and membership in the current release history.

Exactly one RC1 tag must exist. Candidate tags are lightweight and sorted numerically. A matching tag is reused; otherwise, the selected merge must advance the latest candidate to receive the next RC number. An existing production tag for the base version ends candidate preparation.

The subsequent steps create or reuse `merge-back/<candidate>` and a draft PR into dev, merge current dev into the helper, mark the PR ready, and enable merge-commit auto-merge. Resolve conflicts in that same helper and PR.

After the merge-back PR merges, Release - Prepare Dev Notes requests optional release revalidation through Release - Validate.

## Verification

On the next actual fix-PR merge into a release branch, observe the next RC tag, its package chain, and the dev helper PR. Required checks precede auto-merge. If recovery requires a rerun, the existing tag and helper PR must be reused; observe retry behavior during recovery.
