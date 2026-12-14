# Git workflow

This workflow uses `dev` for development and `main` for published production history. Releases stabilize on a versioned branch. Tags identify the exact revisions used to build packages.

## Repository structure

| Branch | Starts from | Purpose |
| --- | --- | --- |
| `dev` | Shared development history | Ongoing development |
| `main` | Production history | Published releases and hotfixes |
| `feature/*`, `fix/*`, `chore/*` | Intended target branch | Reviewed application changes |
| `release/2026.11.1` | Selected `dev` commit | Prepare and stabilize the next release |
| `hotfix/<description>` | Current `main` | Fix the current production version |
| `merge-back/<version>` | Exact RC or production tag | Integrate the tagged revision with current development |
| `release/2026.10.0.1` | Previous production tag of an older line | Publish a patch for that older line |
| `hotfix-sync/<source>-to-<target>` | Previous production tag of the older target line | Review a cherry-picked backport |

Use merge commits for PR integration. Keep version tags immutable and retain branches after integration. Set `dev` as the default branch. Configure branch rules and required checks using [GitHub rules](GitHub-Rules.md); [Setup](Setup.md) describes VCS and PR discovery.

```mermaid
flowchart TD
    Work["Feature or fix branch"] -->|"PR"| Dev["dev"]
    Dev -->|"Create branch"| Release["2026.11.1"]
    Release -->|"Accepted release PR"| Main["main"]
    Main -->|"Create branch"| Hotfix["hotfix/description"]
    Hotfix -->|"Reviewed PR"| Main
    Release -->|"From each RC tag"| Helper["Versioned merge-back branch"]
    Main -->|"From each production tag"| Helper
    Dev -->|"Merge latest dev into helper"| Helper
    Helper -->|"Checked PR"| Dev
```

## Versions and tag placement

The release base is `Year.Month.Release`; the third component starts at `0` for each year/month. Months and counters have no leading zeroes. The fourth production component is the patch counter. RC numbering starts at `1`; the first production version uses patch `0`.

| Tag | Exact tagged commit | Meaning |
| --- | --- | --- |
| `v2026.11.1-rc.1` | Release preparation commit on `release/2026.11.1` | First candidate |
| `v2026.11.1-rc.2` | Next qualifying fix PR merge on that release branch | Subsequent candidate |
| `v2026.11.1.0` | Release PR merge commit on `main` | Initial production release |
| `v2026.11.1.1` | Hotfix PR merge commit on `main` | Next patch of current production |
| `v2026.10.0.1` | Backport PR merge commit on `release/2026.10.0.1` | Patch of an older production line |

Each version tag starts the synchronized test/Publish chain at that commit. Distribution consumes the successful Publish artifacts. The build number is a separate counter; package formats and metadata are defined by the application's [Publish implementation](Publishing-Contract.md).

## Release: development to production

Create `release/2026.11.1` from the intended development revision. Preparation changes `## XXXX.X.X` in the release notes to `## 2026.11.1`, commits it, and creates `rc.1`. It also opens the release PR into `main` as a draft and prepares the first dev merge-back.

```mermaid
flowchart TD
    Dev["Selected dev commit"] --> Branch["Create release/2026.11.1"]
    Branch --> Prep["Finalize notes and commit"]
    Prep --> RC1["Tag preparation commit: v2026.11.1-rc.1"]
    RC1 --> Back1["Merge-back rc.1 into dev"]
    Back1 --> Choice{"Fix needed?"}
    Choice -->|"Yes"| Fix["Merge reviewed fix PR into release branch"]
    Fix --> RC2["Tag fix merge: v2026.11.1-rc.2"]
    RC2 --> Back2["Merge-back rc.2 into dev"]
    Choice -->|"No"| Accept["Accept candidate"]
    Back2 --> Accept
    Accept --> Validate["Release PR ready: required checks pass"]
    Validate --> Main["Merge release PR into main"]
    Main --> Prod["Tag main merge: v2026.11.1.0"]
    Prod --> BackProd["Merge-back 2026.11.1.0 into dev"]
```

Subsequent fix PR merges receive the next RC number. Repeat stabilization until accepted. Before merging the release PR into `main`, its head must carry the latest RC, be included in `dev`, and have finalized release notes. The required release check validates these prerequisites alongside application tests.

| PR or commit | Title |
| --- | --- |
| Preparation commit | `chore: Prepare release 2026.11.1` |
| Release PR into main | `release: Merge 2026.11.1 into main` |
| Candidate merge-back PR | `merge-back: Bring release 2026.11.1-rc.2 changes into dev` |
| Production merge-back PR | `merge-back: Bring release 2026.11.1.0 changes into dev` |

After the initial candidate merge-back, development-note preparation restores `## XXXX.X.X` on `dev` when needed. Its path-based skip policy and direct-commit checks are described in [Release - Prepare Dev Notes](Build-Configurations/Release-PrepareDevNotes.md).

Setup: [Release - Prepare](Build-Configurations/Release-Prepare.md), [Prepare Candidate](Build-Configurations/Release-PrepareCandidate.md), [Validate](Build-Configurations/Release-Validate.md), and [Finalize](Build-Configurations/Release-Finalize.md).

## Merge-back process

Use the same process for every RC, production release, and current-production hotfix. The helper starts at the tag, then incorporates current `dev` so tests cover the combined result. Production merge-back also brings the exact main merge into development history.

```mermaid
flowchart TD
    Tag["RC or production tag"] --> Helper["Create Versioned merge-back branch at tag"]
    Dev["Current dev"] --> Integrate["Merge dev into helper"]
    Helper --> Draft["Open draft PR into dev"]
    Draft --> Integrate
    Integrate --> Result{"Conflicts?"}
    Result -->|"Yes"| Resolve["Resolve and push on helper"]
    Resolve --> Ready["Mark PR ready for review"]
    Result -->|"No"| Ready
    Ready --> Checks["Required checks on integrated helper head"]
    Checks -->|"Checks and review satisfied"| Merge["Merge PR into dev"]
```

Preparation creates or reuses one draft PR for the version. After successful integration, it marks the PR ready and can enable auto-merge. Resolve conflicts on the same helper and rerun preparation. Preserve development entries and the placeholder while integrating finalized release notes.

PR title: `merge-back: Bring release <version> changes into dev`. A dev-to-helper integration commit uses `merge: Bring dev into <helper-branch>`.

## Hotfix: current production

The latest production release is on `main`. Start the hotfix there and add the expected next patch subsection to the release notes. After review and required checks, merge the hotfix PR into `main`. Finalization tags that merge and prepares its dev merge-back.

```mermaid
flowchart TD
    Base["main: v2026.11.1.0"] --> Branch["Create hotfix/description"]
    Branch --> Fix["Implement fix and notes for 2026.11.1.1"]
    Fix --> Checks["PR into main: review and required checks"]
    Checks --> Merge["Merge PR into main"]
    Merge --> Tag["Tag main merge: v2026.11.1.1"]
    Tag --> Publish["Tests, Publish, and distribution"]
    Tag --> Helper["merge-back/2026.11.1.1"]
    Helper --> Dev["Integrate current dev, then checked PR into dev"]
```

Start the PR title with `hotfix: ` or `hotfix(<scope>): `, followed by a description or issue ID. Finalization derives the next patch from the production tag on the merge's first parent. Process production merges sequentially; if main advances while a PR is open, update the hotfix branch and rerun its checks.

For an upcoming, unreleased `release/<three-part-version>`, integrate any needed hotfix correction through a reviewed fix PR into that release branch. Its merge follows the normal next-RC process for that upcoming release.

[Release a hotfix](Operations.md#release-a-hotfix)

## Optional backport: older production line

With backports enabled, set `hotfix.activeReleaseBranches` to `["2026.10.0"]` to backport the fix from `2026.11.1.1` to the `2026.10.0` line.

```mermaid
flowchart TD
    Source["main hotfix: v2026.11.1.1"] --> Pick["Cherry-pick hotfix into helper"]
    Base["Older production tag: v2026.10.0.0"] --> Target["Create release/2026.10.0.1"]
    Base --> Helper["Create hotfix-sync/2026.11.1.1-to-2026.10.0.1"]
    Helper --> Pick
    Pick --> Review["Adapt old-line notes, resolve conflicts, review PR"]
    Target --> Merge["Merge PR into release/2026.10.0.1"]
    Review --> Merge
    Merge --> Tag["Tag target merge: v2026.10.0.1"]
    Tag --> Publish["Tests, Publish, and distribution for older version"]
```

Preparation uses the older line's highest production tag to allocate the next patch. Review the changes and release notes, mark the PR ready, and merge it after the checks pass. The backport PR title is `hotfix: Backport 2026.11.1.1 to 2026.10.0.1`. The main hotfix already supplies dev integration; the backport publishes the older line independently.

[Backport a hotfix](Operations.md#backport-a-hotfix)
