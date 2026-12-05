# Tests - All

**Tests - All** is the entry point for pull requests and [Publish](Publish.md). This composite build combines the results of your test builds. Each test build publishes its own GitHub check.

## Test builds

Create one regular build configuration for each test suite you want to report separately. Use your own check names throughout the setup. The examples use `TestsA` and `TestsB`.

| Setting | Value |
| --- | --- |
| Name | Your test suite name |
| Project version control | Project VCS Root |
| Build configuration type | Regular |
| Runner | Your project’s test runner |
| Command | The command that runs this suite and fails the build on test failure |
| Execute step | If all previous steps finished successfully |

### Optional path-based test skipping

Add a snapshot dependency on [Tests - Determine Scope](Tests-DetermineScope.md) to each test build that supports skipping.

| Setting | Value |
| --- | --- |
| Enforce revisions synchronization | Enabled |
| Do not run new build if there is a suitable one | Disabled; classify scope again |
| Run build on the same agent | Disabled |
| On failed dependency | Cancel build |
| On failed to start/canceled dependency | Cancel build |

Add this execution condition to each test step you want to skip. Replace `ExampleApp_TestsDetermineScope` with the ID of **Tests - Determine Scope**.

| Condition parameter | Operator | Value |
| --- | --- | --- |
| `dep.ExampleApp_TestsDetermineScope.tests.run.required` | equals | `true` |

### Commit Status Publisher

Add this feature to each test build. Use the same status names in [GitHub rules](../GitHub-Rules.md) and, for automatic commits to `dev`, in [development.directCommit.requiredChecks](../Parameters.md#direct-commits-to-dev-optional).

| Setting | Value |
| --- | --- |
| Publisher | GitHub |
| VCS Root | Project VCS Root |
| Authentication | VCS Root authentication through the GitHub App |
| Status name | The unique check name for this suite, for example `TestsA` |

## General Settings

| Setting | Value |
| --- | --- |
| Name | Tests - All |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Composite |
| Allow personal builds | Enabled — optional feature |

## Dependencies

In **Tests - All**, add a snapshot dependency on each test build.

| Setting | Value |
| --- | --- |
| Enforce revisions synchronization | Enabled |
| Do not run new build if there is a suitable one | Enabled |
| Only use successful builds | Enabled |
| Run build on the same agent | Disabled |
| On failed dependency | Cancel build |
| On failed to start/canceled dependency | Cancel build |

See the [dependency diagram](../Build-Chain.md#build-dependencies) for the full chain.

## Build Features

Apply the following **Pull Requests** settings to **Tests - All** and each test build.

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

## Triggers

Add the VCS trigger only to **Tests - All**.

**Branch filter**

```text
-:*
+:pull/*
```

| Setting | Value |
| --- | --- |
| Quiet period | 60 seconds |
| Trigger a build on each check-in | Disabled |
| Queued build can be replaced with a more recent build | Enabled |

## Verification

On a ready PR, check that **Tests - All** combines results for the same revision and GitHub shows each configured check. When every changed path qualifies for skipping, the affected builds still publish their results. Version tags run the tests.
