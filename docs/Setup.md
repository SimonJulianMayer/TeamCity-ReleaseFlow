# Setup

## 1. Infrastructure requirements

| Component | Requirement |
| --- | --- |
| TeamCity | On-Premises with GitHub App connections, build-scoped tokens, Pull Requests, Commit Status Publisher, and PowerShell runners available |
| Build agents | Tools and dependencies needed for your application’s tests, builds, and publishing commands |
| PowerShell | Core, minimum version 7.6, x64, on agents running the release scripts |
| Git | Available for agent-side source checkout |
| Network access | Agents can reach GitHub and the TeamCity server over HTTPS |
| SMB distribution | Windows agent with access to the configured share, when enabled |
| TeamCity server URL | Agent-reachable HTTPS URL under Administration → Global Settings → Server URL |
| GitHub repository | Your application repository, shown here as `example-org/example-app` |

## 2. Create the TeamCity project

In TeamCity, open `<Root project>` and select **Create subproject → Manually**.

| Setting | Value |
| --- | --- |
| Parent project | `<Root project>` |
| Name | Your application name, for example `ExampleApp` |

Select **Create**.

Open **Edit Project → Connections → Add Connection** and select **GitHub App**. Keep the connection dialog open so you can copy its callback and webhook URLs into GitHub.

## 3. GitHub App and installation

In GitHub, open **Settings → Developer settings → GitHub Apps**. Select your integration or create an app. Enter the callback and webhook URLs from TeamCity.

| Repository permission | Access |
| --- | --- |
| Contents | Read and write |
| Pull requests | Read and write |
| Commit statuses | Read and write |
| Metadata | Read-only |

| Webhook event | Value |
| --- | --- |
| Pull request | Enabled |
| Push | Enabled |

Install the App on the GitHub account or organization that owns the repository and grant it access to that repository. Accept permission changes on the installation when updating an existing App.

Return to TeamCity and finish authorizing the connection.

| Connection setting | Value |
| --- | --- |
| App | The GitHub App you installed |
| Installation | Account or organization with access to the application repository |
| Build-scoped tokens | Enabled |

## 4. Project parameters

Under **Edit Project → Parameters → Input Parameters**, create the [project parameters](Parameters.md) and [feature flags](Feature-Flags.md). Set every feature flag to `false`. Use your repository name, owner, and branch names. Set the revalidation ID once you create **Release - Validate**.

## 5. Shared VCS Root

Open **ExampleApp → Edit Project → VCS Roots → Create VCS root**.

| Setting | Value |
| --- | --- |
| VCS Root name | ExampleApp |
| Project | ExampleApp |
| Fetch URL | `https://github.com/%github.owner%/%github.repository%` |
| Push URL | Empty; uses the Fetch URL |
| Default branch | `refs/heads/%git.branch.development%` |
| Authentication | Refreshable access token, non-personal token from the GitHub App connection |
| Username | oauth2 |
| Use tags as branches | Enabled |

**Branch specification**

```text
+:refs/heads/*
+:refs/tags/(v*)
```

**Checkout and change detection**

| Setting | Value |
| --- | --- |
| Username style | UserId |
| Submodules | Checkout |
| Username for tags/merge | Empty |
| Convert line-endings to CRLF | Disabled |
| Path to Git | Empty; uses the agent's Git path configuration |
| Checkout policy | Auto |
| Clean policy | Always |
| Clean files policy | All untracked files |
| Changes checking | Commit hook configured |
| Minimum polling interval | Global server setting: 60 seconds |

Keep the development branch as the default. Each build’s trigger selects the branches or tags it needs.

## 6. Build configurations

Create the builds in the order shown. For each build, add its local parameters before setting step conditions. Copy the linked [PowerShell scripts](Scripts/README.md) into their corresponding inline steps.

| Build configuration | Purpose |
| --- | --- |
| [Tests - Determine Scope](Build-Configurations/Tests-DetermineScope.md) | Optional. Skip tests for changes limited to configured paths |
| [Tests - All](Build-Configurations/Tests-All.md) | Configure your test builds and combine their results |
| [Publish](Build-Configurations/Publish.md) | Run your [build and packaging commands](Publishing-Contract.md) |
| [Release - Prepare](Build-Configurations/Release-Prepare.md) | Prepare the first release candidate and tag `rc.1` |
| [Release - Prepare Candidate](Build-Configurations/Release-PrepareCandidate.md) | Tag subsequent RCs and prepare merge-backs |
| [Release - Validate](Build-Configurations/Release-Validate.md) | Validate release and hotfix PRs into `main` |
| [Release - Prepare Dev Notes](Build-Configurations/Release-PrepareDevNotes.md) | Prepare development notes and request revalidation |
| [Release - Finalize](Build-Configurations/Release-Finalize.md) | Tag the production merge and prepare its dev merge-back |
| [Release - Distribute](Build-Configurations/Release-Distribute.md) | Distribute finished packages to SMB and GitHub |
| [Hotfix - Finalize](Build-Configurations/Hotfix-Finalize.md) | Optional. Tag hotfix merges and prepare merge-backs |
| [Hotfix - Finalize Backport](Build-Configurations/Hotfix-FinalizeBackport.md) | Optional. Tag reviewed patches for older versions |

For current production, configure steps 1–4 of **Hotfix - Finalize**. To backport fixes to older releases, also configure step 5, **Hotfix - Finalize Backport**, and the [backport branch rules](GitHub-Rules.md#ruleset-production-backport-branches).

## 7. Configure GitHub rules

Set up [branch protection and required checks](GitHub-Rules.md). Select each check as soon as it reports its first result, before merging the PR.

## 8. Enable features

Review the [feature dependencies](Feature-Flags.md#dependencies). Under **Edit Project → Parameters → Input Parameters**, check the flags for the features you want to use. Save the changes before [starting your first release](Operations.md#start-a-release).
