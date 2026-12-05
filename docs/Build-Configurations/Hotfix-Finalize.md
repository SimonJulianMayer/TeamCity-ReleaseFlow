# Hotfix - Finalize

Tags a hotfix merged into `main` and opens a merge-back PR into `dev`. Add step 5 only for [backports to older releases](../Operations.md#backport-a-hotfix).

## General Settings

| Setting | Value |
| --- | --- |
| Name | Hotfix - Finalize |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Disabled |
| Maximum concurrent builds | **1** |

Process production merges one at a time across Release - Finalize and Hotfix - Finalize.

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Feature flags | `feature.hotfix.Finalization.enabled`, `feature.hotfix.ReleasePropagation.enabled`, `feature.mergeback.AutoMerge.enabled` |
| Branches | `git.branch.development`, `git.branch.hotfixPrefix`, `git.branch.hotfixSyncPrefix`, `git.branch.mergeBackPrefix`, `git.branch.production`, `git.branch.releasePrefix` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |
| Backports | `hotfix.activeReleaseBranches` |
| Release | `release.notes.path`, `release.notes.placeholder` |

Set [hotfix.activeReleaseBranches](../Parameters.md#production-backports-optional) to the base versions to patch, for example `["2026.11.1"]`.

### Build configuration parameters

Open **Parameters → Input Parameters** and create the following values.

| Setting | Value |
| --- | --- |
| Display | Normal |

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `hotfix.required` | `false` | Configuration | Text | Regex `^(true\|false)$` |
| `hotfix.version` | Empty | Configuration | Text | Empty allowed |

#### How the build uses these values

| Parameter | Purpose |
| --- | --- |
| `hotfix.required` | Inspect hotfix sets this to `true` for a verified hotfix merge. Steps 2–5 use it as their condition. |
| `hotfix.version` | Inspect hotfix derives the next patch version for tagging, merge-back, and optional backports. |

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
| 1 | Inspect hotfix | [Inspect-Hotfix.ps1](../Scripts/Hotfix-Finalize/Inspect-Hotfix.ps1) | — | — | — |
| 2 | Create hotfix tag | [Create-HotfixTag.ps1](../Scripts/Hotfix-Finalize/Create-HotfixTag.ps1) | `hotfix.required` | equals | `true` |
| 3 | Create hotfix merge-back pull request | [Create-HotfixMergeBackPullRequest.ps1](../Scripts/Hotfix-Finalize/Create-HotfixMergeBackPullRequest.ps1) | `hotfix.required` | equals | `true` |
| 4 | Enable hotfix merge-back auto-merge | [Enable-HotfixMergeBackAutoMerge.ps1](../Scripts/Hotfix-Finalize/Enable-HotfixMergeBackAutoMerge.ps1) | `hotfix.required` | equals | `true` |
| 5 — optional | Prepare hotfix backport pull requests | [Prepare-BackportPullRequests.ps1](../Scripts/Hotfix-Finalize/Prepare-BackportPullRequests.ps1) | `hotfix.required` | equals | `true` |

For optional step 5, configure the [target versions](../Parameters.md#production-backports-optional) and [backport finalizer](Hotfix-FinalizeBackport.md). The agent needs Git on its path, writable temporary storage, and HTTPS access to the repository and GitHub API.

## Build Features

### Build-scoped Token

| Field | Enter / select |
| --- | --- |
| Type | GitHub App installation token |
| Parameter name | `env.GITHUB_TOKEN` |
| Connection | Select the existing GitHub App connection for ExampleApp |
| Accessible repositories | `%github.repository%` |

Enter `%github.repository%` manually in **Accessible repositories**. It resolves to the repository name, for example `example-app`.

Use the [GitHub App permissions](../Setup.md#3-github-app-and-installation) for both finalizers.

## Triggers

### VCS Trigger

**Branch filter**

```text
-:*
+:%git.branch.production%
```

| Setting | Value |
| --- | --- |
| Trigger a build on changes in snapshot dependencies | Disabled |
| Trigger a build on each check-in | **Enabled** |
| Include several check-ins from the same committer | Disabled |
| Quiet period | Use default value, 60 seconds |
| Queued build can be replaced with a more recent build | **Disabled** |
| Additional Trigger rules | Empty |

Handle each main commit individually. The inspector identifies hotfix merges through associated PR metadata.

## Behavior

**Inspect hotfix** checks that the selected commit merged a `hotfix/*` PR from the same repository into `main`. It skips unrelated commits. For a hotfix, it validates the PR title, merge parents, production history, and release notes.

The first parent must carry exactly one lightweight production tag. For example, `v2026.11.1.0` yields `v2026.11.1.1`. The build reuses a matching lightweight tag and fails if the tag is annotated or points to another commit.

```mermaid
flowchart TD
    Tag["Tag the hotfix merge"] --> Publish["Test and publish the tagged commit"]
    Tag --> Branch["Create merge-back branch from the tag"]
    Branch --> PR["Open draft PR into dev"]
    PR --> Sync["Merge dev into the branch"]
    Sync --> Conflict{"Conflict?"}
    Conflict -->|"Yes"| Resolve["Resolve on the same branch and retry"]
    Resolve --> Sync
    Conflict -->|"No"| Ready["Mark PR ready for review"]
    Ready --> Checks["Run required checks"]
```

### Merge-back into dev

Step 3 preserves any conflict resolutions on `merge-back/<version>`. A conflict leaves the PR in draft. Step 4 skips auto-merge and step 5 can still prepare backports.

With auto-merge enabled, step 4 requests a merge commit for the verified PR revision. If GitHub already allows the merge, the script can merge that revision immediately. Apply the required checks on `dev` to the GitHub App.

### Optional backports

Step 5 uses the build-scoped token to query GitHub GraphQL for the App bot’s login and numeric ID. If either is missing or invalid, the step stops before creating branches. The bot commits each backport with its GitHub noreply address. The author and author date come from the hotfix merge commit on `main`.

Step 5 creates `release/<target-version>` and `hotfix-sync/<source-version>-to-<target-version>` from the previous production tag of each selected line. It cherry-picks the fix, updates the patch notes, and opens a draft PR into the new release branch. If the cherry-pick conflicts, both branches remain available for [manual resolution](../Operations.md#backport-conflict).

## Verification

Check that the patch tag points to the selected merge on `main` and that **Publish** builds that revision. Confirm that the merge-back PR passes the required checks on `dev`. For each backport, review the draft PR before merging it.

## Recovery

Rerun the build on the original merge while it is still in the history of `main`. The build reuses the tag and PR and recognizes completed merge-backs. If someone closed the PR without merging it, review and reopen it first. See [Merge-back conflict](../Operations.md#merge-back-conflict) for commands.
