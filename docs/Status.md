# Workflow verification

## Feature overview

| Feature | Configuration | Verification |
| --- | --- | --- |
| Application tests | Tests - All | All configured suites run for application changes and release tags |
| [Overlapping PR builds](Build-Configurations/Tests-All.md#cancel-older-pr-builds) | Tests - All | When a new build reaches the per-PR limit, TeamCity cancels the older test chain for that PR |
| Optional path-based test skipping | Tests - Determine Scope | PRs confined to configured skip paths skip test execution; classification failures run tests |
| Optional initial release preparation | Release - Prepare | Release notes, rc.1 tag, main PR, and dev merge-back match the selected release |
| Optional subsequent candidates | Release - Prepare Candidate | Each qualifying fix merge receives the next RC and one merge-back PR |
| Optional development notes and revalidation | Release - Prepare Dev Notes | Dev retains its placeholder; ready release PRs are revalidated after merge-back |
| Production PR validation | Release - Validate | Release RC/dev/notes checks or hotfix ancestry/patch/notes checks; unsupported sources fail |
| Production release finalization | Release - Finalize | The .0 tag identifies the exact release PR merge on main; one production helper PR integrates that commit into dev |
| Hotfix finalization | Hotfix - Finalize | Patch tag identifies the main merge; dev integration uses one tested helper PR |
| Optional production backports | Hotfix - Finalize, step 5; Hotfix - Finalize Backport | Explicit older published lines receive reviewed helper PRs into four-component branches; the reviewed merge receives a patch tag, followed by package publication |
| Package building | Publish | All application packages use the selected tag and synchronized test chain |
| Optional distribution | Release - Distribute | Published files and checksums reach the configured SMB/GitHub destinations |

## Configuration checklist

- Build configuration names, IDs, parameter names, branch filters, and status contexts match their configuration pages.
- Build-scoped tokens use your project’s GitHub App connection and have the required permissions.
- GitHub shows each required test check from the expected GitHub App.
- Release - Validate is added to the main ruleset after its first regular PR-triggered status appears, before merging that PR.
- Personal builds are disabled for configurations that mutate release branches, tags, or distribution destinations.
- Snapshot and artifact dependencies use the intended source revision and package build.
- Each merge into `main` gets its own build. Newer commits cannot replace queued builds.
- The TeamCity server URL is reachable from the agents. The SMB password uses the **Password** parameter type.

## Check the results

### PR validation

On a PR marked **Ready for review**, check that **Release - Validate** reports a result for the latest commit. The source branch determines which release or hotfix rules apply. Other source branches fail validation. Production finalizers skip unrelated main merges. Invalid titles, stale revisions, missing tags, and incomplete release notes must produce failed checks. Draft PRs must follow the configured discovery policy.

### Tags and repeat runs

Verify that a release or hotfix tag identifies the exact intended main merge. If recovery requires finalization to run again on that same revision, an identical tag is reused while a conflicting tag is rejected. Recover package failures through the affected build or distribution chain.

### Merge-backs and conflicts

Confirm that the helper contains the intended release/hotfix revision and current dev. Required checks must run on the integrated helper head. Conflicts retain the helper for manual resolution; integration proceeds after the PR is ready and its checks pass. Repeating preparation must reuse the same helper PR and preserve conflict resolutions.

### Packages and publication

Confirm that application packages match the selected production version and Publish build. Verify `SHA256SUMS.txt` against the distributed files. The GitHub release title contains only the version. The description starts with the changes for that version.

See [Release operations](Operations.md) for recovery steps.
