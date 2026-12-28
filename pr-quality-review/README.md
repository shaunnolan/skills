## Quick prerequisites (one-time per machine/repo)

- Diff coverage tool: pipx install diff-cover (or pip install diff-cover; Python 3.10+ required).
- Cyclomatic complexity (CA1502): Add dotnet_diagnostic.CA1502.severity = warning in root .editorconfig, and optionally a CodeMetricsConfig.txt (e.g., CA1502: 10) included as <AdditionalFiles> in your .csproj or Directory.Build.props.
- Cognitive complexity (S3776, optional): Reference SonarAnalyzer.CSharp if you want cognitive complexity alongside McCabe.
