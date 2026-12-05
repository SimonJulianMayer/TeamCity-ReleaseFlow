# Project parameters

Open **Edit Project → Parameters → Input Parameters → Add new parameter**. Build configurations inherit these values. Set the [feature flags](Feature-Flags.md) on the same project.

| Setting | Default |
| --- | --- |
| Kind | Configuration parameter |
| Type | Text |
| Display | Normal |
| Validation | Not empty |

Use the defaults unless a row specifies another type or validation rule. Enter branch prefixes and directory names without a trailing `/`. Keep parameters defined when an installed step references them, even if its feature is disabled.

## GitHub repository

| Parameter | Example value | Purpose |
| --- | --- | --- |
| `github.owner` | `example-org` | Account or organization that owns the repository |
| `github.repository` | `example-app` | Repository name without the owner or URL |
| `github.apiVersion` | `2022-11-28` | Value of the `X-GitHub-Api-Version` header for REST requests |

## Branches

| Parameter | Default | Purpose |
| --- | --- | --- |
| `git.branch.development` | `dev` | Default branch and target of merge-back PRs |
| `git.branch.production` | `main` | Target of release and hotfix PRs |
| `git.branch.releasePrefix` | `release` | Prefix for release branches and backport targets |
| `git.branch.hotfixPrefix` | `hotfix` | Prefix for fixes based on current production |
| `git.branch.mergeBackPrefix` | `merge-back` | Prefix for branches that bring a tagged revision into development |

Use distinct branch names and prefixes. If you change them, update the VCS root, trigger filters, PR discovery filters, and GitHub rules together. Finish pending merge-backs before renaming their branches.

## Release notes

| Parameter | Default | Purpose |
| --- | --- | --- |
| `release.notes.path` | `Documentation/ReleaseNotes.md` | Path from the repository root, with matching capitalization |
| `release.notes.placeholder` | `XXXX.X.X` | Unreleased heading text without the leading `## ` |

On `dev`, start the unreleased section with `## XXXX.X.X`. Release preparation replaces the placeholder with the release version. After the first merge-back, the development notes step restores the placeholder on `dev`.

## Test skipping (optional)

| Parameter | Default | Purpose |
| --- | --- | --- |
| `tests.skipPaths` | `["Documentation"]` | JSON array of repository-relative files and directories |

When `feature.tests.SkipPaths.enabled` is `true`, TeamCity skips tests only if every changed path matches an entry. Matching is case-sensitive. A directory covers its descendants. For a rename, both paths must qualify. An empty list runs the tests.

To skip changes to one specific file and a separate directory, use this value.

```json
["Documentation/ReleaseNotes.md", "Tests/IntegrationTests"]
```

## Direct commits to dev (optional)

| Parameter | Default | Purpose |
| --- | --- | --- |
| `development.directCommit.requiredChecks` | `["TestsA", "TestsB"]` | GitHub checks required for the automatic release notes commit |

Replace `TestsA` and `TestsB` with the exact check names required on `dev`. Use the names from each [Commit Status Publisher](Build-Configurations/Tests-All.md#commit-status-publisher). The notes step can commit directly only when test skipping is enabled and covers the notes file. When `feature.development.DirectCommitChecks.enabled` is `true`, the step verifies the one-file change and reports the configured checks before updating `dev`.

## Release revalidation (optional)

| Parameter | Example value | Purpose |
| --- | --- | --- |
| `release.validation.buildTypeId` | `ExampleApp_ReleaseValidate` | ID of [Release - Validate](Build-Configurations/Release-Validate.md) |

Copy the ID from the configuration’s **General Settings** once you create it. [Release - Prepare Dev Notes](Build-Configurations/Release-PrepareDevNotes.md) uses this ID to rerun validation after a candidate reaches `dev`.

## Distribution

| Parameter | Default | Purpose |
| --- | --- | --- |
| `distribution.packagesDirectory` | `packages` | Directory under the checkout where Release - Distribute downloads the Publish artifacts |

## SMB distribution (optional)

| Parameter | Example value | Type | Validation |
| --- | --- | --- | --- |
| `distribution.smb.root` | `\\<smb-server>\<share>\ExampleApp` | Text | Not empty |
| `distribution.smb.candidateFolder` | `Release-Candidates` | Text | Not empty |
| `distribution.smb.productionFolder` | `Releases` | Text | Not empty |
| `distribution.smb.username` | `<smb-username>` | Text | Not empty |
| `distribution.smb.password` | SMB account password | Password | Not empty |
| `distribution.smb.domain` | Account domain or leave empty | Text | Empty allowed |

Use a single folder name for each category. The [SMB upload step](Build-Configurations/Release-Distribute.md#build-steps) creates a version folder under the appropriate category.

## Production backports (optional)

| Parameter | Example value | Purpose |
| --- | --- | --- |
| `hotfix.activeReleaseBranches` | `[]` | JSON array of three-part versions of older published releases |
| `git.branch.hotfixSyncPrefix` | `hotfix-sync` | Prefix for branches containing cherry-picked fixes |

Use `[]` to skip backports or list the versions to patch, for example `["2026.11.1", "2026.10.0"]`. The [backport step](Build-Configurations/Hotfix-Finalize.md#optional-backports) adds the branch prefix from `git.branch.releasePrefix`.

### Update backport targets through the TeamCity API

To update the stored project value through an external integration, use a TeamCity token authorized to edit the project. Use your TeamCity server URL and project ID.

```http
PUT https://<teamcity-server>/app/rest/projects/id:ExampleApp/parameters/hotfix.activeReleaseBranches/value
Authorization: Bearer <project-settings-token>
Content-Type: text/plain

["2026.11.1"]
```

Send the JSON array as plain text before merging the hotfix into `main`. The new value applies to subsequent builds.

References: [TeamCity project parameter values](https://www.jetbrains.com/help/teamcity/rest/projectapi.html#updateBuildParameterValue) and [editing project settings](https://www.jetbrains.com/help/teamcity/rest/edit-project-settings.html).

## References

- [TeamCity: parameter references in VCS settings](https://www.jetbrains.com/help/teamcity/configuring-vcs-settings.html)
- [TeamCity: parameter references in branch filters](https://www.jetbrains.com/help/teamcity/branch-filter.html)
- [TeamCity: build parameters](https://www.jetbrains.com/help/teamcity/configuring-build-parameters.html)
