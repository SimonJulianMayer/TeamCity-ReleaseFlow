# Release - Prepare Dev Notes

Restores the unreleased heading on `dev` after the first candidate. After each candidate merge-back, it can rerun validation for the open release PR.

## General Settings

| Setting | Value |
| --- | --- |
| Name | Release - Prepare Dev Notes |
| Project version control | Project VCS Root (ExampleApp) |
| Build configuration type | Regular |
| Allow personal builds | Disabled |
| Maximum concurrent builds | 1 |

## Parameters

### Project parameters

Inherited from [Project parameters](../Parameters.md) and [Feature flags](../Feature-Flags.md).

| Group | Inherited parameters |
| --- | --- |
| Development | `development.directCommit.requiredChecks` |
| Feature flags | `feature.development.DirectCommitChecks.enabled`, `feature.development.ReleaseNotesPlaceholder.enabled`, `feature.release.Revalidation.enabled`, `feature.tests.SkipPaths.enabled` |
| Branches | `git.branch.development`, `git.branch.mergeBackPrefix`, `git.branch.production`, `git.branch.releasePrefix` |
| Repository | `github.apiVersion`, `github.owner`, `github.repository` |
| Release | `release.notes.path`, `release.notes.placeholder`, `release.validation.buildTypeId` |
| Tests | `tests.skipPaths` |

### Build configuration parameters

Open **Parameters → Input Parameters** and create the following values.

| Setting | Value |
| --- | --- |
| Display | Normal |

| Parameter | Initial value | Kind | Type | Validation |
| --- | --- | --- | --- | --- |
| `env.RELEASE_TEAMCITY_TOKEN` | TeamCity access token | Environment | Password | Not empty |

#### How the build uses these values

| Parameter | Purpose |
| --- | --- |
| `env.RELEASE_TEAMCITY_TOKEN` | Authenticates the request to queue Release - Validate in step 2. |

| Revalidation reference | Value |
| --- | --- |
| Destination configuration | Release - Validate |
| ID of destination configuration | `%release.validation.buildTypeId%` |
| Server URL | `%teamcity.serverUrl%` (HTTPS) |

### TeamCity API token for release revalidation

Required only for the second step in Release - Prepare Dev Notes.

In TeamCity, open **Profile → Access Tokens** and create a token for release revalidation. The direct link is relative to your server URL.

```text
/profile.html?item=accessTokens
```

| Token setting | Value |
| --- | --- |
| Scope | Limit per project → ExampleApp |
| View project and all parent projects | Enabled |
| View build configuration settings | Enabled |
| Run build | Enabled |

| Location | Parameter / field | Value |
| --- | --- | --- |
| Release - Prepare Dev Notes → Parameters | `env.RELEASE_TEAMCITY_TOKEN` | Token value; Environment / Password |
| Project → Parameters | `release.validation.buildTypeId` | ID of Release - Validate (`ExampleApp_ReleaseValidate` in this setup) |
| TeamCity server | Server URL | HTTPS address reachable from the agent; supplied as `%teamcity.serverUrl%` |

Track token expiration and the issuing account in your credential inventory.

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

| Order | Step name | Script | Execute step | Feature |
| --- | --- | --- | --- | --- |
| 1 | Prepare development release notes | [Prepare-DevelopmentReleaseNotes.ps1](../Scripts/Release-PrepareDevNotes/Prepare-DevelopmentReleaseNotes.ps1) | If all previous steps finished successfully | Optional: development placeholder |
| 2 | Revalidate release pull request | [Revalidate-ReleasePullRequest.ps1](../Scripts/Release-PrepareDevNotes/Revalidate-ReleasePullRequest.ps1) | Even if some of the previous steps failed | Optional: release revalidation |

Step 2 handles the completed merge-back independently of development notes preparation. A failure in step 1 still fails the overall build.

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
+:<default>
```

| Setting | Value |
| --- | --- |
| Trigger a build on changes in snapshot dependencies | Disabled |
| Trigger a build on each check-in | Enabled |
| Include several check-ins in a build if they are from the same committer | Disabled |
| Quiet period | 60 seconds |
| Queued build can be replaced with a more recent build | Disabled |
| Additional Trigger rules | None |

The shared root default is dev. Process every merge-back commit independently.

## Behavior

### Development notes

Recognizes the initial merge-back from `merge-back/<version>-rc.1` into dev. Validates target branch, merge commit, source repository, and expected PR title.

The step adds `## XXXX.X.X` to the latest `dev` commit if the heading is missing. Automatic updates require test skipping to cover the notes file. Otherwise, submit the change through a tested PR.

The script verifies that only the notes file changed. If direct commit checks are enabled, it reports each required status before advancing `dev` without a force push. A concurrent update to `dev` stops the commit. Revalidation can still run.

The placeholder commit triggers a dev build, which the classifier recognizes as an ordinary development commit.

### Release revalidation

```mermaid
sequenceDiagram
    participant GH as GitHub
    participant Notes as Dev notes build
    participant TC as TeamCity server
    participant Validate as Release - Validate
    GH->>TC: dev commit detected through VCS integration
    TC->>Notes: Start for the merge-back revision
    Notes->>GH: Read merged PR, candidate tag, dev, and main PR
    alt Main PR is ready and its head is in dev
        Notes->>TC: POST buildQueue for the current PR branch
        TC->>Validate: Run validation without test dependencies
        Validate->>GH: Read PR, RC tags, dev ancestry, and release notes
        Validate-->>TC: Build result
        TC->>GH: Commit Status Publisher reports the result
    else Draft, no matching PR, or newer head not yet in dev
        Note over Notes: Skip without queuing validation
    end
```

Recognizes merged PRs from `merge-back/<version>-rc.N`, verifies the declared candidate and dev ancestry, and locates the open PR `release/<version>` into main.

| Situation | Behavior |
| --- | --- |
| Regular dev commit | Skip |
| No matching open main PR | Skip |
| Main PR is a draft | Skip; its PR trigger applies when ready |
| PR head is not yet in dev | Skip and rely on that newer revision’s later merge-back event |
| PR is ready and its head is in dev | Queue Release - Validate on `pull/<number>` through the TeamCity REST API |

Step 2 queues Release - Validate through the TeamCity API. The validator and its publisher report the result.

The dispatcher selects the validator using `release.validation.buildTypeId` and queues the current PR branch. A recovery rerun of the same merge-back event can request another validation build.

## Verification

After the initial release merge-back, verify that dev contains one development placeholder. Subsequent candidate merge-backs should queue Release - Validate for the current ready main PR revision.
