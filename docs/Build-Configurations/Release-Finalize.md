# Release - Finalize

Tags the release merge on `main` with patch number `0` and prepares a merge-back PR into `dev`.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Release - Finalize |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Disabled |
| Maximum concurrent builds | 1 |

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Feature flags | `feature.mergeback.AutoMerge.enabled`, `feature.release.Finalization.enabled`, `feature.release.ProductionMergeBack.enabled` |
| Branches | `git.branch.development`, `git.branch.mergeBackPrefix`, `git.branch.production`, `git.branch.releasePrefix` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |

### Build configuration parameters

Open **Parameters → Input Parameters** and create the following values.

| Setting | Value |
| --- | --- |
| Display | Normal |

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `production.mergeback.required` | `false` | Configuration | Text | Regex `^(true\|false)$` |
| `production.version` | Empty | Configuration | Text | Empty allowed |

#### How the build uses these values

| Parameter | Purpose |
| --- | --- |
| `production.version` | Create production tag supplies the verified four-part version to the merge-back steps, including on retries. |
| `production.mergeback.required` | Step 1 enables steps 2 and 3 after verifying the release tag when production merge-back is enabled. |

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
| 1 | Create production tag | [Create-ProductionTag.ps1](../Scripts/Release-Finalize/Create-ProductionTag.ps1) | — | — | — |
| 2 | Create production merge-back pull request | [Create-ProductionMergeBackPullRequest.ps1](../Scripts/Release-Finalize/Create-ProductionMergeBackPullRequest.ps1) | `production.mergeback.required` | equals | `true` |
| 3 | Enable production merge-back auto-merge | [Enable-ProductionMergeBackAutoMerge.ps1](../Scripts/Release-Finalize/Enable-ProductionMergeBackAutoMerge.ps1) | `production.mergeback.required` | equals | `true` |

## Build Features

### Build-scoped Token

| Field | Enter / select |
| --- | --- |
| Type | GitHub App installation token |
| Parameter name | `env.GITHUB_TOKEN` |
| Connection | Select the existing GitHub App connection for ExampleApp |
| Accessible repositories | `%github.repository%` |

Enter `%github.repository%` manually in **Accessible repositories**. It resolves to the repository name, for example `example-app`.

The GitHub App needs **Contents: Read and write** and **Pull requests: Read and write**. Apply dev’s required-test ruleset to the App.

The helper PR is discovered and tested by the existing Tests - All setup.

## Triggers

### VCS Trigger

**Branch filter**

```text
-:*
+:main
```

| Setting | Value |
| --- | --- |
| Trigger a build on changes in snapshot dependencies | Disabled |
| Trigger a build on each check-in | Enabled |
| Include several check-ins in a build if they are from the same committer | Disabled |
| Quiet period | 60 seconds |
| Queued build can be replaced with a more recent build | Disabled |
| Additional Trigger rules | None |

Process consecutive release merges individually. For recovery, select main and the exact original merge revision.

## Behavior

Recognizes a merged PR from `release/<version>` into main with title `release: Merge <version> into main`. The selected commit must be a merge commit with the PR head as its second parent and belong to current main history.

Creates lightweight tag `v<version>.0` on the selected release merge. A matching tag is reused; conflicting tag contents fail validation. Classification skips other main commits.

The tag starts the Publish chain; successful Publish starts Distribute. The merge-back steps integrate the tagged production commit into dev while package building and distribution proceed independently.

### Production merge-back

1. Check whether the exact tagged main commit is already an ancestor of current dev. Skip completed integrations based on commit ancestry.
2. Create or reuse `merge-back/<four-part-version>` from that tagged commit, for example `merge-back/2026.11.1.0`.
3. Create or reuse exactly one draft PR into dev titled `merge-back: Bring release 2026.11.1.0 changes into dev`.
4. Merge current dev into the helper, preserving main and the release branch. Verify that both selected production and dev revisions are ancestors of the helper.
5. Mark the PR ready and enable merge-commit auto-merge at its verified head. The PR must pass the required checks and be up to date with `dev`.

```mermaid
flowchart TD
    Merge["Release PR merge on main"] --> Tag["Create or verify production tag"]
    Tag --> Helper["Create or reuse production helper"]
    Helper --> Draft["Create or reuse dev PR"]
    Draft --> Integrate["Merge current dev into helper"]
    Integrate --> Conflict{"Conflict?"}
    Conflict -->|"yes"| Resolve["Resolve in same helper and rerun"]
    Resolve --> Integrate
    Conflict -->|"no"| Checks["Ready PR; required checks; auto-merge"]
    Tag -.->|"existing VCS trigger"| Publish["Tests and Publish"]
```

The merge-back records the exact production merge in dev history, including changes introduced during the main merge. Preserve dev’s development placeholder and newer work when resolving conflicts.

RC merge-backs deliver stabilization changes before production acceptance. The production merge-back then integrates the exact tagged main commit into dev.

### Recovery

For recovery, select **main and the exact original production merge revision** through Run → Custom build. The tag step verifies or reuses the tag, restores the runtime flag, and resumes the helper steps.

An existing helper and manual conflict resolutions are preserved. On a merge conflict, the PR remains available and auto-merge is skipped while it is draft. Resolve and push to the same helper branch, then rerun this build at the original main merge. If dev advances after readiness, update the same helper and rerun; required rules continue to block stale integration.

For a closed unmerged helper PR, review and reopen that PR. Once dev contains the tagged commit, retries recognize the completed integration.

## Verification

Verify the production tag identifies the selected two-parent main merge. The helper starts from that commit, its PR targets dev, and its integrated head contains both production and current dev. Required tests must complete before auto-merge.

After integration, confirm the production tag's commit is an ancestor of dev, for example:

```sh
git fetch origin --tags
git merge-base --is-ancestor v2026.11.1.0 origin/dev
```

Exit code 0 confirms ancestry. Recovery at the same main merge reuses the tag and recognizes completed integration. A conflicting tag fails validation. Ordinary main commits and hotfix merges leave the release merge-back flag false.
