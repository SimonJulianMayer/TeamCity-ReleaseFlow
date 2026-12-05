# Project feature flags

Open **Edit Project → Parameters → Input Parameters → Add new parameter**. Create each flag once on the project. Use the exact spelling and lowercase checkbox values.

| Field | Value |
| --- | --- |
| Kind | Configuration parameter |
| Value type | Checkbox |
| Checked value | `true` |
| Unchecked value | `false` |
| Display | Normal |
| Initial value | `false` (unchecked) |

## Flags and initial values

Leave all flags unchecked until you finish [project setup](Setup.md#8-enable-features).

| Parameter | Initial value | When enabled |
| --- | --- | --- |
| `feature.development.DirectCommitChecks.enabled` | `false` | Report the configured checks before committing release notes to `dev`. |
| `feature.development.ReleaseNotesPlaceholder.enabled` | `false` | Restore the unreleased heading on `dev` after the first candidate merge-back. |
| `feature.distribution.GitHubRelease.enabled` | `false` | Publish production packages and release notes on GitHub. |
| `feature.distribution.Smb.enabled` | `false` | Copy packages and checksums to the SMB share. |
| `feature.hotfix.Finalization.enabled` | `false` | Tag a hotfix merge on `main` and prepare its merge-back into `dev`. |
| `feature.hotfix.ReleaseNotesMinimal.enabled` | `false` | Use only the matching hotfix subsection for a patch release on GitHub. When disabled, use the full base release section. |
| `feature.hotfix.ReleasePropagation.enabled` | `false` | Prepare and finalize reviewed backports for selected older releases. |
| `feature.mergeback.AutoMerge.enabled` | `false` | Enable auto-merge on merge-back PRs into `dev`. When disabled, merge them manually. |
| `feature.release.CandidateMergeBack.enabled` | `false` | Bring each tagged release candidate into `dev` through a PR. |
| `feature.release.CandidatePreparation.enabled` | `false` | Tag qualifying fixes merged into the release branch with the next RC number. |
| `feature.release.Finalization.enabled` | `false` | Tag the release merge on `main` with patch number `0`. |
| `feature.release.Preparation.enabled` | `false` | Finalize the notes, create `rc.1`, and open the release PR. |
| `feature.release.ProductionMergeBack.enabled` | `false` | Bring the tagged production release into `dev` through a PR. |
| `feature.release.Revalidation.enabled` | `false` | Run Release - Validate again after a candidate reaches `dev`. |
| `feature.tests.SkipPaths.enabled` | `false` | Skip test steps when all changed paths match `tests.skipPaths`. |

## Dependencies

### Which flags work together?

For each action you want to automate, enable all flags in that row. You can combine rows.

| Action | Set to `true` |
| --- | --- |
| Open a merge-back PR for `rc.1` | `feature.release.Preparation.enabled`<br>`feature.release.CandidateMergeBack.enabled` |
| Open a merge-back PR for `rc.2` and later candidates | `feature.release.CandidatePreparation.enabled`<br>`feature.release.CandidateMergeBack.enabled` |
| Open a merge-back PR for a production release | `feature.release.Finalization.enabled`<br>`feature.release.ProductionMergeBack.enabled` |
| Open a merge-back PR for a hotfix | `feature.hotfix.Finalization.enabled` |
| Restore the release notes placeholder after the `rc.1` merge-back | `feature.development.ReleaseNotesPlaceholder.enabled`<br>`feature.tests.SkipPaths.enabled` |
| Report required checks for the automatic notes commit | `feature.development.ReleaseNotesPlaceholder.enabled`<br>`feature.tests.SkipPaths.enabled`<br>`feature.development.DirectCommitChecks.enabled` |
| Publish only the hotfix section in a GitHub release | `feature.distribution.GitHubRelease.enabled`<br>`feature.hotfix.ReleaseNotesMinimal.enabled` |
| Backport hotfixes to older releases | `feature.hotfix.Finalization.enabled`<br>`feature.hotfix.ReleasePropagation.enabled` |

To merge any of the merge-back PRs automatically, also enable `feature.mergeback.AutoMerge.enabled`. Otherwise, merge the PRs manually.

### What else needs to be configured?

| Feature | Required setup |
| --- | --- |
| Later candidates | The release branch already has an `rc.1` tag. [Release - Prepare](Build-Configurations/Release-Prepare.md) creates it. |
| Auto-merge | Enable **Allow auto-merge** in the [GitHub repository settings](GitHub-Rules.md#repository-settings). |
| Automatic development notes | Include `release.notes.path` or its parent directory in [tests.skipPaths](Parameters.md#test-skipping-optional). Allow the GitHub App to [commit directly to dev](GitHub-Rules.md#ruleset-dev---require-pull-request). |
| Checks on direct commits | Set [development.directCommit.requiredChecks](Parameters.md#direct-commits-to-dev-optional) to the check names required on `dev`. |
| Release revalidation | Configure the [TeamCity token](Build-Configurations/Release-PrepareDevNotes.md#parameters) and [release.validation.buildTypeId](Parameters.md#release-revalidation-optional). Revalidation runs after a candidate merge-back when the matching release PR is ready for review. |
| SMB distribution | Configure the [SMB share and credentials](Parameters.md#smb-distribution-optional) and use a Windows agent. |
| GitHub releases | Configure **Publish GitHub release** and its [build-scoped token](Build-Configurations/Release-Distribute.md#build-features). |
| Backports | Configure [step 5](Build-Configurations/Hotfix-Finalize.md#build-steps), [Hotfix - Finalize Backport](Build-Configurations/Hotfix-FinalizeBackport.md), and the [target versions](Parameters.md#production-backports-optional). |

Flags take effect on subsequent builds. To cancel auto-merge on an open PR, disable it on GitHub. Keep referenced parameters defined so TeamCity can resolve them before the scripts run.

## References

- [TeamCity: custom parameters and checkbox values](https://www.jetbrains.com/help/teamcity/typed-parameters.html)
- [TeamCity: project settings and inherited parameters](https://www.jetbrains.com/help/teamcity/project-settings.html)
