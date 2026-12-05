# Tests - Determine Scope

Checks whether every changed path in a PR qualifies for test skipping. Test builds use the result to decide whether to run their test steps.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Tests - Determine Scope |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Enabled, for optional personal test chains |

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Feature flags | `feature.tests.SkipPaths.enabled` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |
| Tests | `tests.skipPaths` |

### Build configuration parameters

Open **Parameters → Input Parameters** and create the following values.

| Setting | Value |
| --- | --- |
| Display | Normal |

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `tests.run.required` | `true` | Configuration | Text | Regex `^(true\|false)$` |

#### How the build uses these values

| Parameter | Purpose |
| --- | --- |
| `tests.run.required` | Defaults to `true`. The script sets it to `false` only after verifying all changed paths. Each participating test build reads this output. |

### Output parameters

| Setting | Value |
| --- | --- |
| Action | Share existing parameter |
| Parameter | `tests.run.required` |

Use this configuration’s ID in the [test step condition](Tests-All.md#optional-path-based-test-skipping).

| Reference | Value |
| --- | --- |
| ID of this build configuration | `ExampleApp_TestsDetermineScope` |
| Dependency parameter for test steps | `dep.ExampleApp_TestsDetermineScope.tests.run.required` |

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

| Setting | Value |
| --- | --- |
| Step name | Determine whether tests are required |
| Script | [Determine-TestsRequired.ps1](../Scripts/Tests-DetermineScope/Determine-TestsRequired.ps1) |
| Additional execution conditions | None |

## Build Features

### Pull Requests

| Setting | Value |
| --- | --- |
| Provider | GitHub |
| VCS Root | Project VCS Root (ExampleApp) |
| Authentication | VCS Root authentication |
| PR revision | Source head, `refs/pull/*/head` |
| Ignore Drafts | Enabled |
| By source branch | Empty |
| By author | Members of the organization |

**By target branch:**

```text
+:refs/heads/dev
+:refs/heads/main
+:refs/heads/release/*
+:refs/heads/release-candidate/*
```

### Build-scoped Token

| Field | Enter / select |
| --- | --- |
| Type | GitHub App installation token |
| Parameter name | `env.GITHUB_TOKEN` |
| Connection | Select the existing GitHub App connection for ExampleApp |
| Accessible repositories | `%github.repository%` |

Enter `%github.repository%` manually in **Accessible repositories**. It resolves to the repository name, for example `example-app`.

## Behavior

| Situation | Output |
| --- | --- |
| Tag or other non-PR branch | `true` |
| Personal build | `true`, including the local patch in test coverage |
| Feature disabled or empty skip list | `true` |
| Any change outside `tests.skipPaths` | `true` |
| Every changed path covered by `tests.skipPaths` | `false` |
| Rename | Check both paths; `true` if either is outside the list |
| Invalid skip-path configuration | Build fails |
| API error, incomplete list, or PR changed during classification | `true` |

The script requests up to 100 files per page from GitHub. It can skip tests for 1–2,999 changed files if the list is complete and the PR head, base, and file count remain stable. For a rename, it checks both paths against the [skip list](../Parameters.md#test-skipping-optional).

## Verification

With `["Documentation"]` configured, a PR changing only `Documentation/ReleaseNotes.md` skips the configured test steps. Adding a change under `src/` or moving a file from there into `Documentation/` runs the tests.
