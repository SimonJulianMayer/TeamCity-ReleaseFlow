# PowerShell scripts

Open the [build configuration](../Setup.md#6-build-configurations) and copy each file into its matching inline PowerShell step. TeamCity substitutes `%parameter%` references at runtime. In **Publish**, add your [validation, build, and packaging commands](../Publishing-Contract.md) to the marked sections in steps 2 and 3.

## Tests, publishing, and releases

| Configuration | Step | File |
| --- | --- | --- |
| Tests - Determine Scope | Determine whether tests are required | [Determine-TestsRequired.ps1](Tests-DetermineScope/Determine-TestsRequired.ps1) |
| Publish | Resolve publish version | [Resolve-PublishVersion.ps1](Publish/Resolve-PublishVersion.ps1) |
| Publish | Validate publish configuration | [Validate-PublishConfiguration.ps1](Publish/Validate-PublishConfiguration.ps1) |
| Publish | Build, publish, and package | [Publish-ApplicationVariants.ps1](Publish/Publish-ApplicationVariants.ps1) |
| Release - Prepare | Validate release preparation | [Validate-ReleasePreparation.ps1](Release-Prepare/Validate-ReleasePreparation.ps1) |
| Release - Prepare | Prepare release commit and tag | [Prepare-ReleaseCommitAndTag.ps1](Release-Prepare/Prepare-ReleaseCommitAndTag.ps1) |
| Release - Prepare | Create release pull requests | [Create-ReleasePullRequests.ps1](Release-Prepare/Create-ReleasePullRequests.ps1) |
| Release - Prepare | Enable auto-merge into dev | [Enable-AutoMergeIntoDev.ps1](Release-Prepare/Enable-AutoMergeIntoDev.ps1) |
| Release - Prepare Candidate | Determine and tag release candidate | [Determine-AndTagReleaseCandidate.ps1](Release-PrepareCandidate/Determine-AndTagReleaseCandidate.ps1) |
| Release - Prepare Candidate | Create candidate merge-back pull request | [Create-CandidateMergeBackPullRequest.ps1](Release-PrepareCandidate/Create-CandidateMergeBackPullRequest.ps1) |
| Release - Prepare Candidate | Enable candidate merge-back auto-merge | [Enable-CandidateMergeBackAutoMerge.ps1](Release-PrepareCandidate/Enable-CandidateMergeBackAutoMerge.ps1) |
| Release - Prepare Dev Notes | Prepare development release notes | [Prepare-DevelopmentReleaseNotes.ps1](Release-PrepareDevNotes/Prepare-DevelopmentReleaseNotes.ps1) |
| Release - Prepare Dev Notes | Revalidate release pull request | [Revalidate-ReleasePullRequest.ps1](Release-PrepareDevNotes/Revalidate-ReleasePullRequest.ps1) |
| Release - Validate | Validate release pull request | [Validate-ReleasePullRequest.ps1](Release-Validate/Validate-ReleasePullRequest.ps1) |
| Release - Finalize | Create production tag | [Create-ProductionTag.ps1](Release-Finalize/Create-ProductionTag.ps1) |
| Release - Finalize | Create production merge-back pull request | [Create-ProductionMergeBackPullRequest.ps1](Release-Finalize/Create-ProductionMergeBackPullRequest.ps1) |
| Release - Finalize | Enable production merge-back auto-merge | [Enable-ProductionMergeBackAutoMerge.ps1](Release-Finalize/Enable-ProductionMergeBackAutoMerge.ps1) |
| Release - Distribute | Prepare distribution | [Prepare-Distribution.ps1](Release-Distribute/Prepare-Distribution.ps1) |
| Release - Distribute | Upload packages to SMB | [Upload-PackagesToSmb.ps1](Release-Distribute/Upload-PackagesToSmb.ps1) |
| Release - Distribute | Publish GitHub release | [Publish-GitHubRelease.ps1](Release-Distribute/Publish-GitHubRelease.ps1) |

## Hotfixes and backports

| Configuration | Step | File |
| --- | --- | --- |
| [Hotfix - Finalize](../Build-Configurations/Hotfix-Finalize.md) | Inspect hotfix | [Inspect-Hotfix.ps1](Hotfix-Finalize/Inspect-Hotfix.ps1) |
| Hotfix - Finalize | Create hotfix tag | [Create-HotfixTag.ps1](Hotfix-Finalize/Create-HotfixTag.ps1) |
| Hotfix - Finalize | Create hotfix merge-back pull request | [Create-HotfixMergeBackPullRequest.ps1](Hotfix-Finalize/Create-HotfixMergeBackPullRequest.ps1) |
| Hotfix - Finalize | Enable hotfix merge-back auto-merge | [Enable-HotfixMergeBackAutoMerge.ps1](Hotfix-Finalize/Enable-HotfixMergeBackAutoMerge.ps1) |
| Hotfix - Finalize — optional production backports | Prepare hotfix backport pull requests | [Prepare-BackportPullRequests.ps1](Hotfix-Finalize/Prepare-BackportPullRequests.ps1) |
| [Hotfix - Finalize Backport](../Build-Configurations/Hotfix-FinalizeBackport.md) | Validate and tag backport | [Validate-AndTagBackport.ps1](Hotfix-FinalizeBackport/Validate-AndTagBackport.ps1) |
