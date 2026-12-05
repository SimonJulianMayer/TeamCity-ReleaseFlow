# GitHub settings

## Repository settings

| Setting | Value |
| --- | --- |
| Allow auto-merge | Enabled; required for automatic merge-backs |
| Automatically delete head branches | Disabled; retain branches |
| Release PR into main | Manual merge after approval |
| Merge method for central branch integration | Merge commit |
| GitHub Releases | Production versions only |
| RCs on GitHub | RC tags |

Replace `TestsA` and `TestsB` with the checks published by your [test builds](Build-Configurations/Tests-All.md#commit-status-publisher). Select the installed GitHub App as the expected source for each check.

## Ruleset Main

| Rule | Setting |
| --- | --- |
| Target branch | `main` |
| Enforcement | Active |
| Restrict creations | Disabled |
| Restrict updates | Disabled |
| Restrict deletions | Enabled |
| Require linear history | Disabled |
| Require deployments to succeed | Disabled |
| Require signed commits | Disabled |
| Require a pull request before merging | Enabled |
| Required approvals | 0 |
| Require conversation resolution before merging | Recommended; enable if conversation resolution is required |
| Allowed merge methods | Merge |
| Require status checks to pass | Enabled |
| Required check | `TestsA` |
| Required check | `TestsB` |
| Required check | Release - Validate |
| Require branches to be up to date | Disabled |
| Do not require status checks on creation | Disabled |
| Block force pushes | Enabled |

`Restrict updates` is disabled because otherwise PR merges would be limited to actors with bypass permission. The mandatory PR and test checks protect regular changes.

Leaving the up-to-date requirement disabled avoids merging main into the release branch. After the merge into main, the Publish chain tests the exact production commit again.

Add [Release - Validate](Build-Configurations/Release-Validate.md) as soon as its first result appears and before merging that PR. Leave the source branch filter empty so every ready PR into `main` receives a result. The validator checks releases and hotfixes separately and rejects other sources.

## Ruleset dev - Required tests

| Rule | Setting |
| --- | --- |
| Target branch | `dev` |
| Enforcement | Active |
| Required checks | `TestsA` and `TestsB` |
| Expected source | the installed GitHub App |
| Require branches to be up to date | Enabled |
| Restrict deletions | Enabled |
| Block force pushes | Enabled |
| Require pull request | Configure in the separate PR ruleset below |

The GitHub App must also satisfy these checks. For the automatic release-notes commit, the script requires path-based skipping to be enabled and the notes file covered by `tests.skipPaths`. Keep `feature.development.DirectCommitChecks.enabled=true` for these rules and list all required test check names in `development.directCommit.requiredChecks`. It reports success for each check only after verifying that exactly that file changed. If the policy excludes this file, the update must use a regular tested PR.

## Ruleset dev - Require pull request

| Rule | Setting |
| --- | --- |
| Target branch | `dev` |
| Enforcement | Active |
| Require a pull request | Enabled |
| Required approvals | 0 |
| Require conversation resolution | Enabled |
| Allowed merge methods | Merge |
| Bypass | Installed GitHub App, Always |
| Required status checks in this ruleset | None; separate test ruleset |

The App bypass permits the direct development notes commit. The separate required-test ruleset applies to that commit. Merge-back helpers contain current dev and pass their required checks before integration.

## Ruleset production backport branches

For optional production backports, add an active ruleset targeting branch pattern **`release/*.*.*.*`** (adapt the prefix if changed). It matches four-component target branches and excludes normal three-component release branches.

| Rule | Setting |
| --- | --- |
| Require a pull request before merging | Enabled |
| Allowed merge methods | Merge |
| Required checks | `TestsA`, `TestsB`; installed App as expected source |
| Require branches to be up to date | Enabled |
| Do not require status checks on creation | Enabled, to allow a target to start from its old production tag |
| Block force pushes | Enabled |
| Restrict deletions | Enabled |

Review the backport code and notes, mark its draft ready, and merge after the required checks pass. The backport finalizer validates that merge and creates its production tag.

## Release and tag protection

Allow the GitHub App to create preparation commits and lightweight tags. If an existing tag points to another commit, validation fails.

## Reference

[GitHub: Available rules for rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets)
