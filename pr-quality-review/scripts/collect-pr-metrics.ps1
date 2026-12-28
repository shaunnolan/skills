#Requires -Version 5.1
<#
.SYNOPSIS
    Collects deterministic PR review metrics (diff shape, diff coverage, and
    Roslyn/Sonar complexity diagnostics) and emits a Markdown report for
    the pr-quality-review skill.

.EXAMPLE
    pwsh -File ./scripts/collect-pr-metrics.ps1 -BaseBranch origin/main

.EXAMPLE
    pwsh -File ./scripts/collect-pr-metrics.ps1 -BaseBranch origin/develop -CommittedOnly -OutputPath pr-metrics.md
#>
[CmdletBinding()]
param(
    [string]$BaseBranch = 'origin/main',
    [string]$Target = '',
    [string]$Configuration = 'Debug',
    [ValidateSet('auto', 'vstest', 'mtp', 'coverlet-mtp', 'ms-coverage')]
    [string]$Runner = 'auto',
    [switch]$CommittedOnly,
    [switch]$IncludeUntracked,
    [switch]$SkipBuild,
    [switch]$SkipTests,
    [switch]$KeepArtifacts,
    [string]$OutputPath = '',
    [int]$MaxComplexityRows = 15,
    [int]$MaxUncoveredFiles = 10,
    [string[]]$TestPatterns = @(
        '(^|/)tests?/',
        '(^|/)[^/]*\.tests?/',
        '(^|/)[^/]*tests?\.(cs|fs|vb)$',
        '(^|/)[^/]*specs?\.(cs|fs|vb)$'
    ),
    [string[]]$GeneratedPatterns = @(
        '\.g\.cs$',
        '\.g\.i\.cs$',
        '\.designer\.cs$',
        '\.generated\.cs$',
        '(^|/)migrations/',
        '(^|/)obj/',
        '(^|/)bin/',
        'packages\.lock\.json$',
        'package-lock\.json$',
        'pnpm-lock\.yaml$',
        'yarn\.lock$',
        '\.min\.(js|css)$',
        '\.snap$',
        '\.map$'
    )
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# --- Helpers -----------------------------------------------------------------

function Invoke-Native {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$Arguments = @()
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = & $FilePath @Arguments 2>&1 | ForEach-Object { $_.ToString() }
        $lines = if ($null -eq $raw) { @() } else { @($raw) }
        return [PSCustomObject]@{
            ExitCode = $LASTEXITCODE
            Output   = $lines
        }
    }
    finally {
        $ErrorActionPreference = $prevEap
    }
}

function Get-RepoRelativePath {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$RepoRoot
    )
    $normRoot = ($RepoRoot -replace '\\', '/').TrimEnd('/')
    $normPath = ($Path -replace '\\', '/').Trim()
    if ($normPath.StartsWith("$normRoot/", [System.StringComparison]::OrdinalIgnoreCase)) {
        return $normPath.Substring($normRoot.Length + 1)
    }
    return ($normPath -replace '^\./', '')
}

function Test-MatchesAnyPattern {
    param(
        [Parameter(Mandatory)][string]$Value,
        [string[]]$Patterns
    )
    foreach ($pattern in $Patterns) {
        if ($Value -match $pattern) { return $true }
    }
    return $false
}

function Format-LineRanges {
    param([int[]]$Lines)
    if ($null -eq $Lines -or $Lines.Count -eq 0) { return '' }
    $sorted = @($Lines | Sort-Object -Unique)
    $ranges = New-Object System.Collections.Generic.List[string]
    $start = $sorted[0]
    $prev = $sorted[0]
    for ($i = 1; $i -lt $sorted.Count; $i++) {
        $cur = $sorted[$i]
        if ($cur -eq ($prev + 1)) {
            $prev = $cur
        }
        else {
            $ranges.Add($(if ($start -eq $prev) { "$start" } else { "$start-$prev" }))
            $start = $cur
            $prev = $cur
        }
    }
    $ranges.Add($(if ($start -eq $prev) { "$start" } else { "$start-$prev" }))
    return ($ranges -join ', ')
}

function Resolve-ComplexityScore {
    param(
        [string]$RuleId,
        [string]$Message
    )
    if ($RuleId -eq 'CA1502' -and $Message -match '\((\d+)\)') {
        return [int]$Matches[1]
    }
    if ($RuleId -eq 'S3776' -and $Message -match 'from\s+(\d+)\s+to') {
        return [int]$Matches[1]
    }
    if ($Message -match 'complexity[^\d]*(\d+)') {
        return [int]$Matches[1]
    }
    return $null
}

function Detect-TestRunner {
    param([string]$RepoRoot)
    $csprojs = Get-ChildItem -Path $RepoRoot -Recurse -File -Filter '*.csproj' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '([\\/])(bin|obj)([\\/])' }

    $hasCoverletMtp = $false
    $hasMsMtpCoverage = $false
    $hasCoverletCollector = $false

    foreach ($proj in $csprojs) {
        $content = Get-Content -Path $proj.FullName -Raw -ErrorAction SilentlyContinue
        if ($content -match 'PackageReference[^>]*Include="coverlet\.MTP"') {
            $hasCoverletMtp = $true
        }
        if ($content -match 'PackageReference[^>]*Include="Microsoft\.Testing\.Extensions\.CodeCoverage"') {
            $hasMsMtpCoverage = $true
        }
        if ($content -match 'PackageReference[^>]*Include="coverlet\.collector"') {
            $hasCoverletCollector = $true
        }
    }

    if ($hasCoverletMtp) { return 'coverlet-mtp' }
    if ($hasMsMtpCoverage) { return 'mtp' }
    if ($hasCoverletCollector) { return 'vstest' }
    return 'vstest'
}

function Test-ComplexityConfig {
    param([string]$RepoRoot)
    $hasCa1502 = $false
    $hasS3776 = $false
    $ca1502Threshold = '25 (default)'

    $editorConfigs = Get-ChildItem -Path $RepoRoot -Recurse -File -Filter '.editorconfig' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '([\\/])(bin|obj)([\\/])' }
    foreach ($ec in $editorConfigs) {
        $text = Get-Content -Path $ec.FullName -Raw -ErrorAction SilentlyContinue
        if ($text -match '(?im)^\s*dotnet_diagnostic\.CA1502\.severity\s*=\s*(?!none\b)\w+') {
            $hasCa1502 = $true
        }
        if ($text -match '(?im)^\s*dotnet_diagnostic\.S3776\.severity\s*=\s*(?!none\b)\w+') {
            $hasS3776 = $true
        }
    }

    $metricsFiles = Get-ChildItem -Path $RepoRoot -Recurse -File -Filter 'CodeMetricsConfig.txt' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '([\\/])(bin|obj)([\\/])' }
    foreach ($mf in $metricsFiles) {
        $text = Get-Content -Path $mf.FullName -Raw -ErrorAction SilentlyContinue
        if ($text -match '(?im)^\s*CA1502\s*:\s*(\d+)') {
            $ca1502Threshold = "$($Matches[1]) (CodeMetricsConfig.txt)"
        }
    }

    $csprojs = Get-ChildItem -Path $RepoRoot -Recurse -File -Filter '*.csproj' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '([\\/])(bin|obj)([\\/])' }
    $propsFiles = Get-ChildItem -Path $RepoRoot -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object {
            $_.FullName -notmatch '([\\/])(bin|obj)([\\/])' -and
            $_.Name -in @('Directory.Build.props', 'Directory.Packages.props')
        }
    foreach ($f in @($csprojs) + @($propsFiles)) {
        $text = Get-Content -Path $f.FullName -Raw -ErrorAction SilentlyContinue
        if ($text -match 'Include="SonarAnalyzer\.CSharp"') {
            $hasS3776 = $true
        }
    }

    return [PSCustomObject]@{
        HasCa1502       = $hasCa1502
        Ca1502Threshold = $ca1502Threshold
        HasS3776        = $hasS3776
    }
}

# --- Setup -------------------------------------------------------------------

$gitRootResult = Invoke-Native -FilePath 'git' -Arguments @('rev-parse', '--show-toplevel')
if ($gitRootResult.ExitCode -ne 0 -or $gitRootResult.Output.Count -eq 0) {
    throw "Not inside a git repository. Run this script from inside the target repo."
}
$repoRoot = $gitRootResult.Output[0].Trim()
$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("pr-metrics-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

$warnings = New-Object System.Collections.Generic.List[string]
Push-Location $repoRoot

try {
    # Validate base branch and compute merge-base
    $mbResult = Invoke-Native -FilePath 'git' -Arguments @('merge-base', $BaseBranch, 'HEAD')
    if ($mbResult.ExitCode -ne 0 -or $mbResult.Output.Count -eq 0) {
        $fallbackBranch = if ($BaseBranch -eq 'origin/main') { 'main' } else { '' }
        if ($fallbackBranch) {
            $mbResult = Invoke-Native -FilePath 'git' -Arguments @('merge-base', $fallbackBranch, 'HEAD')
            if ($mbResult.ExitCode -eq 0 -and $mbResult.Output.Count -gt 0) {
                $warnings.Add("Base branch '$BaseBranch' not found; fell back to '$fallbackBranch'.")
                $BaseBranch = $fallbackBranch
            }
        }
        if ($mbResult.ExitCode -ne 0 -or $mbResult.Output.Count -eq 0) {
            throw "Could not resolve merge-base between '$BaseBranch' and HEAD. Fetch the branch or pass -BaseBranch."
        }
    }
    $mergeBase = $mbResult.Output[0].Trim()

    # Resolve target solution/project if omitted
    if ([string]::IsNullOrWhiteSpace($Target)) {
        $solutions = @(Get-ChildItem -Path $repoRoot -File | Where-Object { $_.Extension -in @('.sln', '.slnx') })
        if ($solutions.Count -eq 1) {
            $Target = $solutions[0].FullName
        }
        elseif ($solutions.Count -gt 1) {
            $Target = $solutions[0].FullName
            $warnings.Add("Multiple solution files found; defaulted to '$($solutions[0].Name)'. Pass -Target to pick another.")
        }
    }

    # --- 1. Diff Shape -------------------------------------------------------

    $diffRangeArgs = if ($CommittedOnly) { @('--numstat', "$mergeBase..HEAD") } else { @('--numstat', $mergeBase) }
    $numstatResult = Invoke-Native -FilePath 'git' -Arguments (@('diff') + $diffRangeArgs)
    if ($numstatResult.ExitCode -ne 0) {
        throw "git diff failed: $($numstatResult.Output -join ' ')"
    }

    $prodFiles = New-Object System.Collections.Generic.List[string]
    $prodAdded = 0; $prodDeleted = 0
    $testFiles = New-Object System.Collections.Generic.List[string]
    $testAdded = 0; $testDeleted = 0
    $genFiles = New-Object System.Collections.Generic.List[string]
    $genAdded = 0; $genDeleted = 0
    $allChangedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($line in $numstatResult.Output) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $parts = $line -split "`t", 3
        if ($parts.Count -lt 3) { continue }
        $add = if ($parts[0] -eq '-') { 0 } else { [int]$parts[0] }
        $del = if ($parts[1] -eq '-') { 0 } else { [int]$parts[1] }
        $file = ($parts[2] -replace '\\', '/').Trim()
        # Handle rename notation like "old => new" or "{old => new}"
        if ($file -match '\{[^}]*=>\s*([^}]+)\}') {
            $file = $file -replace '\{[^}]*=>\s*([^}]+)\}', '$1'
        }
        elseif ($file -match '\s=>\s(.+)$') {
            $file = $Matches[1].Trim()
        }
        [void]$allChangedSet.Add($file)

        if (Test-MatchesAnyPattern -Value $file -Patterns $GeneratedPatterns) {
            $genFiles.Add($file); $genAdded += $add; $genDeleted += $del
        }
        elseif (Test-MatchesAnyPattern -Value $file -Patterns $TestPatterns) {
            $testFiles.Add($file); $testAdded += $add; $testDeleted += $del
        }
        else {
            $prodFiles.Add($file); $prodAdded += $add; $prodDeleted += $del
        }
    }

    if ($IncludeUntracked -and -not $CommittedOnly) {
        $untracked = Invoke-Native -FilePath 'git' -Arguments @('ls-files', '--others', '--exclude-standard')
        foreach ($uFile in $untracked.Output) {
            if ([string]::IsNullOrWhiteSpace($uFile)) { continue }
            $file = ($uFile -replace '\\', '/').Trim()
            if ($allChangedSet.Contains($file)) { continue }
            [void]$allChangedSet.Add($file)
            $fullPath = Join-Path $repoRoot $file
            $lineCount = 0
            if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
                try { $lineCount = [System.IO.File]::ReadAllLines($fullPath).Length } catch { $lineCount = 0 }
            }
            if (Test-MatchesAnyPattern -Value $file -Patterns $GeneratedPatterns) {
                $genFiles.Add($file); $genAdded += $lineCount
            }
            elseif (Test-MatchesAnyPattern -Value $file -Patterns $TestPatterns) {
                $testFiles.Add($file); $testAdded += $lineCount
            }
            else {
                $prodFiles.Add($file); $prodAdded += $lineCount
            }
        }
    }

    $prodTotal = $prodAdded + $prodDeleted
    $sizeNote = if ($prodTotal -gt 400) { "Large diff (> ~400 non-test/non-generated lines); consider splitting." } else { "Within normal review range." }

    # --- 2. Build & Complexity Diagnostics -----------------------------------

    $complexityConfig = Test-ComplexityConfig -RepoRoot $repoRoot
    $buildStatus = 'Skipped'
    $complexityInDiff = New-Object System.Collections.Generic.List[object]
    $complexityOutsideCount = 0
    $seenDiagnostics = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    if (-not $SkipBuild) {
        $buildArgs = @('build')
        if (-not [string]::IsNullOrWhiteSpace($Target)) { $buildArgs += $Target }
        $buildArgs += @('--configuration', $Configuration, '--no-incremental', '-tl:off')

        Write-Verbose "Running: dotnet $($buildArgs -join ' ')"
        $buildResult = Invoke-Native -FilePath 'dotnet' -Arguments $buildArgs
        $buildStatus = if ($buildResult.ExitCode -eq 0) { 'Succeeded' } else { "Failed (exit $($buildResult.ExitCode))" }
        if ($KeepArtifacts) {
            [System.IO.File]::WriteAllLines((Join-Path $tempDir 'build.log'), $buildResult.Output)
        }

        $diagPattern = '^(?:\s*\d+>)?(?<file>.+?)\((?<line>\d+)(?:,\d+)?\):\s+(?<level>warning|error)\s+(?<code>CA1501|CA1502|CA1505|CA1506|S3776|S1541|S138):\s+(?<msg>.+?)(?:\s+\[(?<proj>[^\]]+)\])?$'
        foreach ($line in $buildResult.Output) {
            if ($line -notmatch $diagPattern) { continue }
            $rawFile = $Matches['file'].Trim()
            $lineNo = [int]$Matches['line']
            $code = $Matches['code']
            $msg = $Matches['msg'].Trim()
            $proj = if ($Matches.ContainsKey('proj')) { $Matches['proj'].Trim() } else { '' }

            $resolvedFile = $rawFile
            if (-not [System.IO.Path]::IsPathRooted($resolvedFile) -and $proj -and (Test-Path -LiteralPath $proj)) {
                $projDir = Split-Path -Parent $proj
                $resolvedFile = [System.IO.Path]::GetFullPath((Join-Path $projDir $resolvedFile))
            }
            $relFile = Get-RepoRelativePath -Path $resolvedFile -RepoRoot $repoRoot

            $dedupeKey = "$relFile|$lineNo|$code"
            if (-not $seenDiagnostics.Add($dedupeKey)) { continue }

            if ($allChangedSet.Contains($relFile)) {
                $complexityInDiff.Add([PSCustomObject]@{
                    Rule    = $code
                    File    = $relFile
                    Line    = $lineNo
                    Score   = Resolve-ComplexityScore -RuleId $code -Message $msg
                    Message = $msg
                })
            }
            else {
                $complexityOutsideCount++
            }
        }
    }

    $sortedComplexity = @(
        $complexityInDiff | Sort-Object -Property @{ Expression = { if ($null -eq $_.Score) { -1 } else { $_.Score } }; Descending = $true }, File, Line
    )

    # --- 3. Tests & Diff Coverage --------------------------------------------

    $testStatus = 'Skipped'
    $effectiveRunner = if ($Runner -eq 'auto') { Detect-TestRunner -RepoRoot $repoRoot } else { $Runner }
    $coverageFiles = @()
    $diffCoverSummary = $null
    $diffCoverStatus = 'Not run'

    if (-not $SkipTests) {
        $resultsDir = Join-Path $tempDir 'TestResults'
        New-Item -ItemType Directory -Path $resultsDir -Force | Out-Null

        $testArgs = @('test')
        if (-not [string]::IsNullOrWhiteSpace($Target)) { $testArgs += $Target }
        $testArgs += @('--configuration', $Configuration)
        if (-not $SkipBuild -and $buildStatus -eq 'Succeeded') { $testArgs += '--no-build' }

        switch ($effectiveRunner) {
            'vstest' {
                $testArgs += @('--results-directory', $resultsDir, '--collect:XPlat Code Coverage;Format=cobertura')
            }
            'ms-coverage' {
                $testArgs += @('--results-directory', $resultsDir, '--collect:Code Coverage;Format=Cobertura')
            }
            'mtp' {
                $testArgs += @('--results-directory', $resultsDir, '--results-directory-layout', 'per-module', '--', '--coverage', '--coverage-output-format', 'cobertura')
            }
            'coverlet-mtp' {
                $testArgs += @('--results-directory', $resultsDir, '--', '--coverlet', '--coverlet-output-format', 'cobertura')
            }
        }

        Write-Verbose "Running ($effectiveRunner): dotnet $($testArgs -join ' ')"
        $testResult = Invoke-Native -FilePath 'dotnet' -Arguments $testArgs
        $testStatus = if ($testResult.ExitCode -eq 0) { 'Passed' } else { "Failed (exit $($testResult.ExitCode))" }
        if ($KeepArtifacts) {
            [System.IO.File]::WriteAllLines((Join-Path $tempDir 'test.log'), $testResult.Output)
        }

        $coverageFiles = @(
            Get-ChildItem -Path $resultsDir -Recurse -File -Filter '*.xml' -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match 'cobertura' } |
                Sort-Object FullName -Unique |
                Select-Object -ExpandProperty FullName
        )

        if ($coverageFiles.Count -eq 0) {
            $diffCoverStatus = "No Cobertura XML files produced (runner: $effectiveRunner)."
        }
        elseif (-not (Get-Command 'diff-cover' -ErrorAction SilentlyContinue)) {
            $diffCoverStatus = "diff-cover not found on PATH. Install with 'pipx install diff-cover' (or 'pip install diff-cover')."
        }
        else {
            $jsonReportPath = Join-Path $tempDir 'diff-cover.json'
            $dcArgs = @($coverageFiles) + @("--format", "json:$jsonReportPath")

            if ($CommittedOnly) {
                $diffFilePath = Join-Path $tempDir 'pr.diff'
                $gitDiffOut = Invoke-Native -FilePath 'git' -Arguments @('diff', "$mergeBase..HEAD", "--output=$diffFilePath")
                if ($gitDiffOut.ExitCode -ne 0) {
                    throw "Failed to write diff file: $($gitDiffOut.Output -join ' ')"
                }
                $dcArgs += "--diff-file=$diffFilePath"
            }
            else {
                $dcArgs += "--compare-branch=$mergeBase"
                if ($IncludeUntracked) { $dcArgs += '--include-untracked' }
            }

            Write-Verbose "Running: diff-cover $($dcArgs -join ' ')"
            $dcResult = Invoke-Native -FilePath 'diff-cover' -Arguments $dcArgs
            if ($dcResult.ExitCode -eq 0 -and (Test-Path -LiteralPath $jsonReportPath)) {
                $diffCoverSummary = Get-Content -Path $jsonReportPath -Raw | ConvertFrom-Json
                $diffCoverStatus = 'OK'
            }
            else {
                $diffCoverStatus = "diff-cover failed (exit $($dcResult.ExitCode)): $(($dcResult.Output | Select-Object -Last 5) -join ' ')"
            }
        }
    }

    # --- 4. Render Markdown Report -------------------------------------------

    $sb = New-Object System.Text.StringBuilder
    $scopeLabel = if ($CommittedOnly) { "$BaseBranch...HEAD (committed only)" } else { "$BaseBranch...working tree" }
    if ($IncludeUntracked -and -not $CommittedOnly) { $scopeLabel += ' + untracked' }

    [void]$sb.AppendLine('## Deterministic PR Metrics')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("- **Scope:** ``$scopeLabel`` (merge-base ``$($mergeBase.Substring(0, [Math]::Min(10, $mergeBase.Length)))``)")
    [void]$sb.AppendLine("- **Build:** $buildStatus | **Tests:** $testStatus (runner: ``$effectiveRunner``)")
    if (-not [string]::IsNullOrWhiteSpace($Target)) {
        [void]$sb.AppendLine("- **Target:** ``$(Get-RepoRelativePath -Path $Target -RepoRoot $repoRoot)`` (``$Configuration``)")
    }
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('### Diff Shape')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Bucket | Files | Added | Deleted | Notes |')
    [void]$sb.AppendLine('| :--- | ---: | ---: | ---: | :--- |')
    [void]$sb.AppendLine("| Production (non-test, non-generated) | $($prodFiles.Count) | +$prodAdded | -$prodDeleted | $sizeNote |")
    [void]$sb.AppendLine("| Test files | $($testFiles.Count) | +$testAdded | -$testDeleted | — |")
    [void]$sb.AppendLine("| Generated / migrations / locks | $($genFiles.Count) | +$genAdded | -$genDeleted | Excluded from size count |")
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('### Diff Coverage')
    [void]$sb.AppendLine('')
    if ($diffCoverStatus -eq 'OK' -and $null -ne $diffCoverSummary) {
        $totalLines = [int]$diffCoverSummary.total_num_lines
        $totalMissing = [int]$diffCoverSummary.total_num_violations
        $totalPct = $diffCoverSummary.total_percent_covered

        if ($totalLines -eq 0) {
            [void]$sb.AppendLine('Not provided — `diff-cover` found no executable lines with coverage data in this diff.')
        }
        else {
            [void]$sb.AppendLine("- **Total diff coverage:** **$totalPct%** ($($totalLines - $totalMissing)/$totalLines changed lines covered, $totalMissing missing)")
            $uncoveredEntries = @()
            foreach ($prop in $diffCoverSummary.src_stats.PSObject.Properties) {
                $stats = $prop.Value
                $viol = @($stats.violation_lines | ForEach-Object { [int]$_ })
                if ($viol.Count -gt 0) {
                    $uncoveredEntries += [PSCustomObject]@{
                        File    = $prop.Name
                        Pct     = [math]::Round([double]$stats.percent_covered, 1)
                        Missing = $viol.Count
                        Ranges  = Format-LineRanges -Lines $viol
                    }
                }
            }
            $uncoveredSorted = @($uncoveredEntries | Sort-Object -Property Missing -Descending)
            if ($uncoveredSorted.Count -gt 0) {
                [void]$sb.AppendLine('')
                [void]$sb.AppendLine('| File | Diff % | Missing | Uncovered lines |')
                [void]$sb.AppendLine('| :--- | ---: | ---: | :--- |')
                foreach ($entry in ($uncoveredSorted | Select-Object -First $MaxUncoveredFiles)) {
                    [void]$sb.AppendLine("| ``$($entry.File)`` | $($entry.Pct)% | $($entry.Missing) | ``$($entry.Ranges)`` |")
                }
                if ($uncoveredSorted.Count -gt $MaxUncoveredFiles) {
                    [void]$sb.AppendLine('')
                    [void]$sb.AppendLine("_+$($uncoveredSorted.Count - $MaxUncoveredFiles) more file(s) with uncovered lines omitted._")
                }
            }
        }
    }
    else {
        [void]$sb.AppendLine("Not provided — $diffCoverStatus")
        if ($coverageFiles.Count -gt 0) {
            [void]$sb.AppendLine("- Cobertura XML generated: $($coverageFiles.Count) file(s)")
        }
    }
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('### Complexity Hotspots (Changed Files)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("- **Analyzer config detected:** ``CA1502``=$(if ($complexityConfig.HasCa1502) { "enabled, threshold $($complexityConfig.Ca1502Threshold)" } else { 'not enabled' }) · ``S3776``=$(if ($complexityConfig.HasS3776) { 'enabled' } else { 'not enabled' })")

    if ($SkipBuild) {
        [void]$sb.AppendLine('- Not provided (`-SkipBuild` was specified).')
    }
    elseif (-not $complexityConfig.HasCa1502 -and -not $complexityConfig.HasS3776 -and $sortedComplexity.Count -eq 0) {
        [void]$sb.AppendLine('- Not provided — neither `CA1502` nor `S3776` is enabled in this repo. Do not estimate McCabe scores manually.')
    }
    elseif ($sortedComplexity.Count -eq 0) {
        [void]$sb.AppendLine("- No complexity/maintainability warnings triggered on changed files ($complexityOutsideCount pre-existing warning(s) outside the diff).")
    }
    else {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('| Rule | Score | Location | Diagnostic |')
        [void]$sb.AppendLine('| :--- | ---: | :--- | :--- |')
        foreach ($item in ($sortedComplexity | Select-Object -First $MaxComplexityRows)) {
            $scoreText = if ($null -ne $item.Score) { "$($item.Score)" } else { '—' }
            $safeMsg = $item.Message -replace '\|', '\|'
            [void]$sb.AppendLine("| ``$($item.Rule)`` | $scoreText | ``$($item.File):$($item.Line)`` | $safeMsg |")
        }
        if ($sortedComplexity.Count -gt $MaxComplexityRows) {
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine("_+$($sortedComplexity.Count - $MaxComplexityRows) more complexity warning(s) on changed files omitted._")
        }
        if ($complexityOutsideCount -gt 0) {
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine("_($complexityOutsideCount pre-existing complexity warning(s) outside changed files ignored.)_")
        }
    }

    if ($warnings.Count -gt 0 -or $KeepArtifacts) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('### Notes')
        foreach ($w in $warnings) { [void]$sb.AppendLine("- $w") }
        if ($KeepArtifacts) { [void]$sb.AppendLine("- Temp artifacts kept at: ``$tempDir``") }
    }

    $markdown = $sb.ToString().TrimEnd()

    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) {
        $resolvedOut = if ([System.IO.Path]::IsPathRooted($OutputPath)) { $OutputPath } else { Join-Path $repoRoot $OutputPath }
        $parentOut = Split-Path -Parent $resolvedOut
        if ($parentOut -and -not (Test-Path -LiteralPath $parentOut)) {
            New-Item -ItemType Directory -Path $parentOut -Force | Out-Null
        }
        [System.IO.File]::WriteAllText($resolvedOut, $markdown + "`n", (New-Object System.Text.UTF8Encoding($false)))
    }

    Write-Output $markdown
}
finally {
    Pop-Location
    if (-not $KeepArtifacts -and (Test-Path -LiteralPath $tempDir)) {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
