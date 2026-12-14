# Release operations

## Start a release

1. Select the commit on `dev` that you want to release. Check that the release notes contain one `## XXXX.X.X` heading.
2. Create and push a branch from that commit, for example `release/2026.11.1`.
3. In **Release - Prepare**, verify the preparation commit and its `v2026.11.1-rc.1` tag. Check the draft PR into `main` and the merge-back PR into `dev`.
4. Test the candidate packages from **Publish**. If SMB distribution is enabled, find them under `Release-Candidates`.

## Subsequent RCs

Merge each reviewed fix into the release branch using a merge commit. TeamCity tags the merge with the next RC number, builds the packages, and prepares another merge-back. Keep the production PR in draft until the candidate is accepted.

## Production approval

Confirm that the latest candidate has reached `dev`. Mark the release PR into `main` **Ready for review**. Wait for all required test checks and **Release - Validate** to pass on the latest PR commit. Choose **Create a merge commit**.

**Release - Finalize** tags the merge, for example `v2026.11.1.0`. Check the [package and merge-back results](Status.md) before merging another production PR.

## Release a hotfix

Create a branch from the latest `main` commit. It must have exactly one lightweight production tag. If the tag is missing, finish the previous release or hotfix first.

```sh
git fetch origin --tags
git tag --points-at origin/main
git switch --create hotfix/empty-file-crash origin/main
```

### Update the release notes

Increment the fourth version number. For example, if `main` is tagged `v2026.12.0.0`, the next patch is `2026.12.0.1`. In the file configured by `release.notes.path`, insert the new section directly below the base version, above any earlier patches. Keep the existing notes.

```markdown
## 2026.12.0

### Hotfix 2026.12.0.1

#### Bug Fixes

- Fixed a crash when opening an empty file.

### Improvements

- Added a preview for imported files.
```

Add at least one unindented change bullet. The heading can optionally include a date in parentheses in `YYYY-MM-DD` format. Use `####` for headings within a patch. A `###` heading starts a separate section.

### Review and merge

1. Commit the fix and release notes together. Push the branch and open a PR into `main`, using `hotfix: <description>` or a scoped title such as `hotfix(import): Prevent crashes when opening empty files`. An issue ID can serve as the description, for example `hotfix(translation): APP-8`.
2. If [backports](#backport-a-hotfix) are enabled, select the older versions **before merging**. Use `[]` for a fix that applies only to current production.
3. Mark the PR **Ready for review**. Check the patch number reported by **Release - Validate** and wait for all required checks. If `main` advances, update your branch and recheck the patch number and notes.
4. Select **Create a merge commit**. Verify that **Hotfix - Finalize** tags the merge on `main` and opens a merge-back PR into `dev`. Check the packages from **Publish**.

## Backport a hotfix

Before merging the hotfix into `main`, set [hotfix.activeReleaseBranches](Parameters.md#production-backports-optional) to the older versions that need the fix. Complete any pending backport for those versions first.

For example, with `["2026.11.1"]` and an existing tag of `v2026.11.1.0`, the hotfix from `2026.12.0.1` produces a draft PR into `release/2026.11.1.1`.

1. Review the cherry-picked changes and the patch notes in the draft PR. Keep the older release’s notes and the original fix date. Preserve the `Hotfix-Commit` and `Backport-Base` lines in the commit history.
2. Mark the PR **Ready for review**. After the required checks pass, select **Create a merge commit**.
3. Verify that **Hotfix - Finalize Backport** tags the reviewed merge with `v2026.11.1.1` and that **Publish** builds that revision. Remove targets that no longer need future patches.

If the cherry-pick fails before a PR opens, [resolve the backport conflict](#backport-conflict).

## Redistribute existing packages

Open the successful **Publish** build and select **Actions → Promote → Release - Distribute**. Confirm the original Publish build in the dialog. This reuses the exact artifacts and checksums expected by the destination.

## Merge-back conflict

Merge the latest `dev` into the existing `merge-back/<version>` branch. Resolve conflicts there, keep the development notes and released changes, and push the result. Rerun the build for the affected revision.

For example, resolve a conflict on the hotfix merge-back branch from the build log.

```sh
git fetch origin
git switch --create resolve-hotfix-dev origin/merge-back/2026.12.0.1
git merge origin/dev
# Resolve conflicts and preserve dev's unreleased notes and the hotfix notes.
git add <resolved-files>
git commit
git push origin HEAD:merge-back/2026.12.0.1
```

| Merge-back | Configuration | Revision to select |
| --- | --- | --- |
| First candidate | Release - Prepare | Preparation commit at the release branch tip |
| Later candidate | Release - Prepare Candidate | Tagged fix merge on the release branch |
| Production release | Release - Finalize | Original release merge on `main` |
| Production hotfix | Hotfix - Finalize | Original hotfix merge on `main` |

The build reuses the tagged revision and helper PR. Check that the PR is ready and its latest commit passes the required checks.

## Retry a hotfix

In **Hotfix - Finalize → Run custom build → Changes**, select `main` and the original hotfix merge. Keep the default parameters. The build reuses a matching tag and merge-back PR. If the PR was closed without merging, review and reopen it first.

If the tag is annotated or points to a different commit, review the tag and merge history before retrying. If only publication failed, rerun the failed build or [redistribute the existing packages](#redistribute-existing-packages).

## Backport conflict

Both branches remain at the previous production tag. Use the helper branch and source merge SHA from the build log. Resolve the code conflicts and update the older version’s release notes before committing.

```sh
git fetch origin --tags
git switch --create resolve-backport origin/hotfix-sync/2026.12.0.1-to-2026.11.1.1
git cherry-pick --no-commit -m 1 <original-main-hotfix-merge-sha>
# Resolve code conflicts. Restore/adapt the old line's notes, preserving its history.
# Add ### Hotfix 2026.11.1.1 beneath ## 2026.11.1.
git add <resolved-files>
git commit -m "hotfix: Backport 2026.12.0.1 to 2026.11.1.1" \
  -m "Hotfix-Commit: <original-main-hotfix-merge-sha>" \
  -m "Backport-Base: v2026.11.1.0"
git push origin HEAD:hotfix-sync/2026.12.0.1-to-2026.11.1.1
```

Rerun [Hotfix - Finalize on the original merge](#retry-a-hotfix). It verifies the resolved commit and opens or reuses the draft PR. If the backport PR has already merged and only its tag is missing, rerun **Hotfix - Finalize Backport** on the target branch’s PR merge commit.

## Release validation initially fails

If a fix reaches the release branch while the production PR is open, validation may start before the new tag or merge-back exists. Check the tag and the merge-back PR first. When revalidation is enabled, **Release - Prepare Dev Notes** queues another check once the candidate reaches `dev`. Draft PRs are checked when marked ready.

## Aborted PR tests

Check the canceled build log and resolve the cause. Run the checks for the latest PR head and wait for them to pass before merging.

## Partially failed distribution

| Failure point | Behavior / Recovery |
| --- | --- |
| SMB copy interrupted | The version folder is published only after verification. Normal cleanup removes the upload's temporary folder. A hard process interruption can leave an .upload folder behind. |
| SMB destination already exists | Requires identical file sets and hashes; differences fail delivery. |
| GitHub upload interrupted | The draft remains. Rerun with the same Publish build to add missing assets. |
| GitHub release already published | Identical metadata and assets are accepted. Differences require manual review. |
| Tag already exists | The same commit is accepted; a different commit fails. |

## Replace an agent

Connect the agent to TeamCity, install the [required tools](Setup.md#1-infrastructure-requirements), and verify access to GitHub and TeamCity. The SMB upload script requires Windows and access to the destination share.
