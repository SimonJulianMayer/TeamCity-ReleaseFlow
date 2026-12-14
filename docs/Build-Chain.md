# TeamCity build chain

## Workflow overview

Release tags start the test and Publish chain. Successful packages are then distributed to the enabled destinations.

```mermaid
flowchart TD
    Dev["dev"] --> Release["Release branch"]
    Release --> Candidate["RC tag"]
    Release -->|"accepted PR, manual merge"| Main["main"]
    Main -->|"Release - Finalize"| Production["Production tag"]
    Candidate --> Build["Tests and Publish"]
    Production --> Build
    Build -->|"successful Publish"| Distribute["Release - Distribute"]
    Distribute --> SMB["SMB version folders"]
    Distribute -->|"production only"| GitHub["GitHub Release"]
```

With SMB enabled, candidate packages go to `Release-Candidates` and production packages to `Releases`. GitHub publication applies to production versions. Each tagged candidate and each production merge on `main` also starts a [merge-back into dev](GitWorkflow.md#merge-back-process) when enabled.

## Build dependencies

Arrows point **from an upstream build to the build that depends on it**. See [Trigger routing](#trigger-routing).

```mermaid
flowchart TD
    Scope["Tests - Determine Scope"] -->|"optional snapshot"| Suites["Your test builds"]
    Suites -->|"snapshot per build"| All["Tests - All"]
    All -->|"snapshot"| Publish["Publish"]
    Publish -->|"snapshot"| Distribute["Release - Distribute"]
    Publish -.->|"release artifacts: same chain"| Distribute
```

| Relationship | Meaning |
| --- | --- |
| Snapshot dependency | The downstream build uses the synchronized source revision and waits for the required upstream result. Suitable successful builds may be reused where enabled. |
| Artifact dependency | Distribute downloads the release files from its Publish build in the same chain, using `* => %distribution.packagesDirectory%`. |
| Finish Build Trigger | A successful Publish build starts Distribute. This trigger is separate from the dependency edges above. |

Scope implements optional path-based test skipping using `tests.skipPaths`. Every changed path must match the configured list of files or directories. When `tests.run.required` is `false`, the test builds skip the configured steps and still report their results. Tags and personal builds require tests.

**Tests - All** combines the results of your test builds. They can run in parallel when compatible agents are available. When a new run reaches the [per-PR limit on Tests - All](Build-Configurations/Tests-All.md#cancel-older-pr-builds), TeamCity cancels the older test chain for that PR.

Starting Publish requests its test dependencies. Starting Distribute normally can request dependencies if no suitable builds are available. To distribute a specific completed build, use **Promote** on that Publish build; see [Operations](Operations.md#redistribute-existing-packages).

**Release - Validate** runs independently when a PR targets `main` or **Release - Prepare Dev Notes** requests revalidation.

## Trigger routing

PR discovery uses full Git refs. VCS trigger filters use logical names such as `pull/*`, `release/*`, and `v*`.

| Event | Mechanism | Configuration started |
| --- | --- | --- |
| Ready PR discovered or its head changes | PR discovery and VCS Trigger on `pull/*` | Tests - All |
| Ready PR into main discovered or its head changes | Main-target PR discovery and VCS Trigger on `pull/*` | Release - Validate |
| New release branch or release-branch change | VCS Trigger on `release/*` | Release - Prepare; its flags skip unnecessary preparation |
| Commit on a release branch | Per-check-in VCS Trigger on `release/*` | Release - Prepare Candidate; the script acts only on qualifying PR merge commits |
| Commit on dev | Per-check-in VCS Trigger on `<default>` | Release - Prepare Dev Notes; its steps act only on matching merge-back events |
| Commit on main | Per-check-in VCS Trigger on `main` | Release - Finalize for release merges; optional Hotfix - Finalize for hotfix merges; each skips the other kind |
| Four-component release branch PR merge | VCS trigger on each `release/*` commit. The script selects four-part versions. | Optional Hotfix - Finalize Backport validates and tags the reviewed merge |
| Version tag | VCS Trigger on `v*` | Publish with its snapshot dependencies |
| Successful Publish for a version tag | Finish Build Trigger | Release - Distribute |
| Completed merge-back and matching ready main PR | TeamCity REST API request from the dev notes build | Release - Validate for the current PR branch |

See [Operations](Operations.md) for releases and recovery, and [Verification](Status.md) for expected results.
