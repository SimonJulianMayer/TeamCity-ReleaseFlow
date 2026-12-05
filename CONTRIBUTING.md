# Contributing

Write in English. Keep each build configuration on its own page. Put settings in tables and parameter conditions in separate parameter/operator/value columns. Distinguish inherited project values, configuration-local inputs, and generated runtime values.

Use relative Markdown links and fenced Mermaid diagrams that GitHub renders directly. Keep each diagram focused on one workflow and place it beside the relevant explanation. Check links, heading anchors, and diagrams in the GitHub preview. Group project parameters by feature. Put local inputs before the steps that use them.

Shared PowerShell scripts are standalone inline steps. Preserve their parameter contracts, conservative validation, immutable tags, and retry behavior. Application build commands belong in the Publish scaffolds or a consuming application's implementation.

For a local syntax check, run:

```powershell
pwsh -NoProfile -File tools/Validate-PowerShell.ps1
```

Use isolated fixtures or mocked APIs for behavioral checks. Explain changed parameters and affected build steps in the pull request.
