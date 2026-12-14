# Release - Validate

Checks every ready PR into `main`. The source branch determines whether release or hotfix rules apply. Other source branches fail validation.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Release - Validate |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Disabled |

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Branches | `git.branch.development`, `git.branch.hotfixPrefix`, `git.branch.production`, `git.branch.releasePrefix` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |
| Release | `release.notes.path`, `release.notes.placeholder`, `release.validation.buildTypeId` |

| Reference | Value |
| --- | --- |
| ID of this build configuration | `ExampleApp_ReleaseValidate` |
| Project parameter used by the revalidation dispatcher | `release.validation.buildTypeId` = ID of this build configuration |

### TeamCity-supplied values

| Parameter | Supplied by | Read by | Meaning / effect |
| --- | --- | --- | --- |
| `teamcity.build.branch` | TeamCity; built-in value | The validation step identifies pull/N | Selects the PR metadata to validate. The GitHub PR feature discovers these logical branches. |
| `build.vcs.number` | TeamCity; built-in value | The validation step verifies the selected PR head | Binds the result to the revision selected for this build. A changed head cannot be approved using stale metadata. |
| `env.GITHUB_TOKEN` | TeamCity Build-scoped Token feature | The validation step performs read-only GitHub requests | Uses the existing GitHub App installation. |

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

| Order | Step name | Script | Execute step | Additional conditions |
| --- | --- | --- | --- | --- |
| 1 | Validate release pull request | [Validate-ReleasePullRequest.ps1](../Scripts/Release-Validate/Validate-ReleasePullRequest.ps1) | If all previous steps finished successfully | None |

## Build Features

| Feature / Field | Value |
| --- | --- |
| Build-scoped Token → Type | GitHub App installation token |
| Build-scoped Token → Parameter name | `env.GITHUB_TOKEN` |
| Build-scoped Token → Connection | Select the existing GitHub App connection |
| Build-scoped Token → Accessible repositories | `%github.repository%` |
| Pull Requests → Provider | GitHub |
| Pull Requests → VCS Root | Project VCS Root (ExampleApp) |
| Pull Requests → Authentication | VCS Root authentication |
| By target branch | `+:refs/heads/main` |
| By source branch | **Empty** |
| Ignore Drafts | Enabled |
| PR revision | Source head, `refs/pull/*/head` |
| Commit Status Publisher → Publisher | GitHub |
| Commit Status Publisher → Authentication | Existing GitHub App / VCS Root authentication |
| Status context/name | **Release - Validate** |

Enter `%github.repository%` manually in **Accessible repositories**. It resolves to the repository name, for example `example-app`.

The validator makes GitHub GET requests only. The App's existing Contents/Pull requests read permissions permit validation; the publisher needs Commit statuses write. The publisher reports success or failure on the selected PR head.

## Triggers

### VCS Trigger

**Branch filter**

```text
-:*
+:pull/*
```

| Setting | Value |
| --- | --- |
| Trigger on changes in snapshot dependencies | Disabled |
| Trigger a build on each check-in | Disabled |
| Quiet period | 60 seconds |
| Queued build can be replaced with a more recent build | Enabled |
| Additional Trigger rules | Empty |

The PR feature restricts discovery to main-target PRs and ignores drafts. The dev-notes revalidation dispatcher also queues this same configuration after an RC merge-back when the release PR is ready.

## Behavior

Every PR must be open, Ready for review, from example-org/example-app, targeting main, and at the exact selected head revision. Personal builds are rejected. The script re-reads PR identity before success.

| Source branch | Required validation |
| --- | --- |
| `release/YYYY.M.N` | Exact release title; exactly one highest-numbered lightweight RC tag on the PR head; candidate already in dev; one nonempty section for the release and no unreleased heading |
| `hotfix/*` | Hotfix title; current production main contained in PR head; exactly one production tag on main; next patch unoccupied; one new matching hotfix subsection with at least one change bullet; finalized release notes |
| Any other source | Fail: production PRs must originate from release/* or hotfix/* |

Start the hotfix PR title with `hotfix: ` or `hotfix(<scope>): `, followed by a description or issue ID. The next patch derives from the production tag on current main. Require a new matching hotfix subsection with at least one change bullet. The script compares it with the previous production notes and checks that main stays stable during validation.

See the [hotfix release notes example](../Operations.md#update-the-release-notes).

Review the notes to confirm that they describe the fix. Hotfix - Finalize validates the actual main merge again before tagging. Process production merges sequentially; when main advances, update the hotfix branch and revalidate it.

### Release revalidation

Release validation requires the RC merge-back in dev. After a matching merge-back, Release - Prepare Dev Notes queues the validator for the current ready PR branch using `release.validation.buildTypeId`. Draft PRs use the regular Ready-for-review trigger.

## Verification

| Scenario | Expected status |
| --- | --- |
| Valid release PR with latest RC in dev | Success |
| Release head lacks its RC or dev integration | Failure |
| Valid hotfix PR with new patch notes | Success |
| Missing/empty/duplicate/previously existing hotfix notes | Failure |
| Hotfix head does not contain current production | Failure |
| Unsupported source, fork, draft, stale head, or personal patch | Failure |

Verify that GitHub shows **Release - Validate** alongside your required test checks. After an RC merge-back, confirm the dispatcher queues the same configuration successfully. Keep Release - Validate required when enabling the hotfix validation.
