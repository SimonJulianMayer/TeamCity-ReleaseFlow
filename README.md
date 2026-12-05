# TeamCity ReleaseFlow

TeamCity ReleaseFlow connects GitHub pull requests to TeamCity builds. It tags release candidates, runs your tests, and publishes the files produced by your build. You choose the test runner, build commands, and package format.

## Getting started

1. Check the [branch structure and tag placement](docs/GitWorkflow.md) against your repository.
2. Follow the [TeamCity setup guide](docs/Setup.md) to configure the project, builds, and GitHub rules.
3. [Start your first release](docs/Operations.md#start-a-release).

## Example release

With [release preparation, candidate preparation, and finalization](docs/Feature-Flags.md) enabled, a release follows these steps.

| Action | Result |
| --- | --- |
| Create `release/2030.2.0` from `dev` | TeamCity updates the release notes and tags the first candidate `v2030.2.0-rc.1`. |
| Merge a fix into `release/2030.2.0` | TeamCity tags the new candidate `v2030.2.0-rc.2`. |
| Merge the approved release into `main` | TeamCity tags the merge commit `v2030.2.0.0`. |

Each tag starts the [test and publish builds](docs/Build-Chain.md#build-dependencies). With merge-backs enabled, TeamCity opens a PR into `dev` for each tagged revision.

## Build reference

- [Build configurations in setup order](docs/Setup.md#6-build-configurations)
- [Build dependencies and triggers](docs/Build-Chain.md)
- [Project parameters](docs/Parameters.md) and [feature flags](docs/Feature-Flags.md)

## Optional features

| Goal | Configuration |
| --- | --- |
| Skip tests for selected paths | [Tests - Determine Scope](docs/Build-Configurations/Tests-DetermineScope.md) |
| Upload packages and checksums to SMB or GitHub Releases | [Release - Distribute](docs/Build-Configurations/Release-Distribute.md) |
| Patch current production or backport a fix to an older release | [Release a hotfix](docs/Operations.md#release-a-hotfix) |

## Requirements

- TeamCity with GitHub App connections, build-scoped tokens, Pull Requests, Commit Status Publisher, and PowerShell runners.
- GitHub repository and an installed GitHub App with the [documented permissions](docs/Setup.md#3-github-app-and-installation).
- PowerShell Core 7.6 or later on x64 agents running the scripts.
- Application-specific build tools and test agents. SMB delivery uses a Windows agent.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for documentation checks and script conventions.

## License

[MIT with Commons Clause v1.0](LICENSE). Use, modification, and redistribution are permitted subject to the Commons Clause restriction on selling the software. The restriction also covers paid products or services whose value derives entirely or substantially from its functionality.
