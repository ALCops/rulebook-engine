# Suite for tools/smoke/Invoke-TemplateSmoke.ps1 (#93): the four checks, the result and the Markdown record. The script
# runs in-process against a mock of gh that records every call and answers from $script:hub; nothing leaves the runner.

BeforeAll {
    $script:entry = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools' 'smoke' 'Invoke-TemplateSmoke.ps1'
    $script:publishYaml = [System.IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'template' '.github' 'workflows' 'Publish.yaml'))
    $script:missing = 'The GHTOKENWORKFLOW secret is needed to do this. Read https://example.org/ghtokenworkflow.md'

    function Initialize-FakeHub {
        # Outcomes holds per workflow file the runs it makes in turn: a conclusion and the annotation messages.
        param([hashtable]$Outcomes = @{}, [string[]]$Secrets = @(), [string]$Log = 'Staged 12 endpoints, 12 skeletons, rulebook.json', [string]$PullState = 'open', [string]$Publish = $script:publishYaml)
        $all = @{
            'Validate.yaml'                  = @(@{ Conclusion = 'success'; Messages = @() })
            'Publish.yaml'                   = @(@{ Conclusion = 'success'; Messages = @() })
            'UpdateRulebookSystemFiles.yaml' = @(@{ Conclusion = 'failure'; Messages = @($script:missing) })
            'ChangeRule.yaml'                = @(@{ Conclusion = 'failure'; Messages = @($script:missing) })
        }
        foreach ($key in $Outcomes.Keys) { $all[$key] = @($Outcomes[$key]) }
        $script:hub = @{
            Outcomes = $all; Secrets = $Secrets; Log = $Log; PullState = $PullState; Publish = $Publish
            Workflows = @($all.Keys); Calls = [System.Collections.Generic.List[string]]::new(); Runs = [System.Collections.Generic.List[hashtable]]::new(); Committed = ''; FailCreate = $false
        }
        Add-FakeRun -Workflow 'Validate.yaml' -EventName 'push' -Branch 'main'
    }

    # The mock runs inside the entry script, where $script: is that script: it reads the unscoped $hub of the suite.
    function Add-FakeRun {
        param([string]$Workflow, [string]$EventName, [string]$Branch)
        $number = @($hub.Runs | Where-Object Workflow -EQ $Workflow).Count
        $outcome = @($hub.Outcomes[$Workflow])[$number]
        $hub.Runs.Add(@{ Id = 100 + $hub.Runs.Count; Workflow = $Workflow; Event = $EventName; Branch = $Branch; Conclusion = $outcome.Conclusion; Messages = $outcome.Messages })
    }

    Mock gh {
        $line = $args -join ' '
        $hub.Calls.Add($line)
        $global:LASTEXITCODE = 0
        $url = if ($args[1] -eq '--method') { $args[3] } else { $args[1] }
        $find = { param($Id) $hub.Runs | Where-Object Id -EQ ([int]$Id) }
        $value = switch -Regex ($line) {
            '^repo create ' {
                if ($hub.FailCreate) { Write-Error 'name already exists' -ErrorAction Continue; $global:LASTEXITCODE = 1 }
                return
            }
            '^workflow run (\S+) -R \S+ --ref (\S+)' { Add-FakeRun -Workflow $Matches[1] -EventName 'workflow_dispatch' -Branch $Matches[2]; return }
            '/commits/HEAD$' { @{ sha = 'def05162b64f9f956d62bdb583a258ee456ab931' }; break }
            '/actions/workflows\?' { @{ workflows = @($hub.Workflows | ForEach-Object { @{ path = ".github/workflows/$_" } }) }; break }
            '/actions/workflows/([^/]+)/runs\?branch=([^&]+)&event=(\w+)' {
                $file, $branch, $name = $Matches[1], [uri]::UnescapeDataString($Matches[2]), $Matches[3]
                $run = $hub.Runs | Where-Object { $_.Workflow -eq $file -and $_.Branch -eq $branch -and $_.Event -eq $name } | Select-Object -Last 1
                @{ workflow_runs = @(if ($run) { @{ id = $run.Id } }) }
                break
            }
            '/actions/runs/(\d+)/jobs$' { @{ jobs = @(@{ id = [int]$Matches[1] }) }; break }
            '/actions/runs/(\d+)$' { @{ status = 'completed'; conclusion = (& $find $Matches[1]).Conclusion; html_url = "https://github.com/$($url -replace '^repos/')" }; break }
            '/check-runs/(\d+)/annotations$' { return ConvertTo-Json -InputObject @((& $find $Matches[1]).Messages | ForEach-Object { @{ message = $_ } }) }
            '/jobs/\d+/logs$' { return $hub.Log }
            '/actions/secrets$' { @{ secrets = @($hub.Secrets | ForEach-Object { @{ name = $_ } }) }; break }
            '/git/ref/heads/main$' { @{ object = @{ sha = 'aaa' } }; break }
            '--method PUT .*/contents/.* content=(\S+)$' { $hub.Committed = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Matches[1])); return '{}' }
            '/contents/' { @{ sha = 'bbb'; content = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($hub.Publish), 'InsertLineBreaks') }; break }
            '--method (POST|PUT) ' { return '{}' }
            '/pulls/(\d+)$' { @{ state = $hub.PullState; html_url = "https://github.com/$($url -replace '^repos/' -replace '/pulls/', '/pull/')" }; break }
            default { Write-Error "unexpected call: gh $line" -ErrorAction Continue; $global:LASTEXITCODE = 1; return }
        }
        ConvertTo-Json -InputObject $value -Depth 5
    }

    function Invoke-Entry {
        # Runs the script; returns its result object, the error text and the record it wrote.
        param([hashtable]$Parameters = @{})
        $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('n').Substring(0, 12) + '.md')
        $result = $null
        $failure = ''
        try { $result = & $script:entry -RunId 'test-1' -RecordPath $path -PollSeconds 0 -TimeoutSeconds 0 @Parameters 6>$null } catch { $failure = $_.Exception.Message }
        return [pscustomobject]@{ Result = $result; Failure = $failure; Record = $(if (Test-Path -LiteralPath $path) { [System.IO.File]::ReadAllText($path) } else { '' }) }
    }

    $script:repo = 'Arthurvdv/rulebook-smoke-test-1'
    $script:updatePull = @{ Conclusion = 'success'; Messages = @("Pull request: https://github.com/$repo/pull/1") }
    $script:current = @{ Conclusion = 'success'; Messages = @('No updates available') }
    $script:changePull = @{ Conclusion = 'success'; Messages = @("Pull request: https://github.com/$repo/pull/2") }
}

Describe 'Invoke-TemplateSmoke.ps1 without the secret' {
    BeforeAll {
        Initialize-FakeHub
        $script:run = Invoke-Entry
    }

    It 'creates a public repository from the template under the personal account' {
        $hub.Calls | Where-Object { $_ -like 'repo create*' } | Should-BeLikeString "repo create $repo --template ALCops/rulebook --public*"
    }

    It 'is incomplete, not failed: two checks pass and two need the secret' {
        $run.Failure | Should-Be ''
        $run.Result.Result | Should-Be 'incomplete'
        $run.Result.Checks.Status | Should-BeCollection @('passed', 'passed', 'needs-secret', 'needs-secret')
    }

    It 'runs Publish without deploy on a branch of its own and the others on main' {
        @($hub.Calls | Where-Object { $_ -like 'workflow run*' } | ForEach-Object { ($_ -split ' ')[2, 6] -join ' ' }) | Should-BeCollection @(
            'Publish.yaml smoke/publish-no-deploy-test-1'
            'UpdateRulebookSystemFiles.yaml main'
            'ChangeRule.yaml main'
        )
        @($hub.Calls | Where-Object { $_ -match '/contents/.* branch=' }) | Should-BeLikeString '* branch=smoke/publish-no-deploy-test-1 *'
    }

    It 'adds deploy and baseUrl to the inputs the shipped workflow has' {
        $expected = "          deploy: 'false'`n          baseUrl: https://arthurvdv.github.io/rulebook-smoke-test-1`n          distToken: "
        $hub.Committed.Contains("/actions/Publish@main`n        with:`n$expected") | Should-BeTrue
    }

    It 'never asks gh to delete anything or to set a secret' {
        @($hub.Calls | Where-Object { $_ -match '\bdelete\b|secret set|--method (PUT|POST|PATCH) \S*secrets' }).Count | Should-Be 0
    }

    It 'writes the record with the links of the repository and the runs' {
        $run.Record | Should-Be $run.Result.Record
        $run.Record | Should-MatchString ([regex]::Escape("result **incomplete**. Repository [$repo](https://github.com/$repo), template [ALCops/rulebook](https://github.com/ALCops/rulebook) at [def0516]("))
        $run.Record | Should-MatchString ([regex]::Escape("| Validate | [100](https://github.com/$repo/actions/runs/100) |  | passed | validation passed on main |"))
        $run.Record | Should-MatchString ([regex]::Escape('| passed | staged 12 endpoints and 12 skeletons without deploying |'))
        $run.Record | Should-MatchString ([regex]::Escape("-Repository $repo"))
    }
}

Describe 'Invoke-TemplateSmoke.ps1 with the secret' {
    It 'passes: merges the first update, sees the second report current and the rule change open its pull request' {
        Initialize-FakeHub -Secrets 'GHTOKENWORKFLOW' -Outcomes @{ 'UpdateRulebookSystemFiles.yaml' = @($updatePull, $current); 'ChangeRule.yaml' = @($changePull) }
        $run = Invoke-Entry @{ Repository = $repo }
        $run.Failure | Should-Be ''
        $run.Result.Result | Should-Be 'passed'
        @($hub.Calls | Where-Object { $_ -like 'repo create*' }).Count | Should-Be 0
        @($hub.Calls | Where-Object { $_ -like '*/merge*' }) | Should-BeCollection @("api --method PUT repos/$repo/pulls/1/merge -f merge_method=squash")
        $run.Record | Should-MatchString ([regex]::Escape("[102](https://github.com/$repo/actions/runs/102), [103](https://github.com/$repo/actions/runs/103) | [#1](https://github.com/$repo/pull/1) | passed | No updates available |"))
        $run.Record | Should-MatchString ([regex]::Escape("| [#2](https://github.com/$repo/pull/2) | passed | the pull request is open |"))
    }

    It 'passes the update when the first run is current already' {
        Initialize-FakeHub -Secrets 'GHTOKENWORKFLOW' -Outcomes @{ 'UpdateRulebookSystemFiles.yaml' = @($current); 'ChangeRule.yaml' = @($changePull) }
        (Invoke-Entry).Result.Result | Should-Be 'passed'
    }

    It 'fails the update when a second run still opens a pull request' {
        Initialize-FakeHub -Secrets 'GHTOKENWORKFLOW' -Outcomes @{ 'UpdateRulebookSystemFiles.yaml' = @($updatePull, $updatePull); 'ChangeRule.yaml' = @($changePull) }
        $run = Invoke-Entry
        $run.Failure | Should-BeLikeString "The smoke test of $repo failed: Update Rulebook System Files. Record: *"
        $run.Record | Should-MatchString '\| failed \| not current: '
    }

    It 'fails when a run says the secret is missing although it is set' {
        Initialize-FakeHub -Secrets 'GHTOKENWORKFLOW'
        (Invoke-Entry).Failure | Should-BeLikeString '*failed: Update Rulebook System Files, Change Rule.*'
    }

    It 'fails the rule change when <Case>' -ForEach @(
        @{ Case = 'the run reports a no-op'; Messages = @('No change: LC0031 is already None'); State = 'open' }
        @{ Case = 'the pull request is of another repository'; Messages = @('Pull request: https://github.com/other/repo/pull/2'); State = 'open' }
        @{ Case = 'the pull request is closed'; Messages = @('Pull request: https://github.com/Arthurvdv/rulebook-smoke-test-1/pull/2'); State = 'closed' }
    ) {
        Initialize-FakeHub -Secrets 'GHTOKENWORKFLOW' -PullState $State -Outcomes @{ 'UpdateRulebookSystemFiles.yaml' = @($current); 'ChangeRule.yaml' = @(@{ Conclusion = 'success'; Messages = $Messages }) }
        (Invoke-Entry).Failure | Should-BeLikeString '*failed: Change Rule.*'
    }
}

Describe 'Invoke-TemplateSmoke.ps1 failures' {
    It 'runs the other checks after a failed one and quotes its annotations in the record' {
        Initialize-FakeHub -Outcomes @{ 'Validate.yaml' = @(@{ Conclusion = 'failure'; Messages = @("C12: stale | endpoint`nmore") }) }
        $run = Invoke-Entry
        $run.Failure | Should-BeLikeString '*failed: Validate.*'
        $run.Record | Should-MatchString ([regex]::Escape('| failed | the run ended with failure: C12: stale \| endpoint more |'))
        $run.Record | Should-MatchString 'without deploying'
    }

    It 'fails Publish when <Case>' -ForEach @(
        @{ Case = 'the log has no staged files'; Answers = @{ Log = 'nothing' }; Text = 'no "Staged" line' }
        @{ Case = 'the workflow does not use the action'; Answers = @{ Publish = "jobs:`n" }; Text = 'does not use the Publish action exactly once' }
    ) {
        Initialize-FakeHub @Answers
        $run = Invoke-Entry
        $run.Failure | Should-BeLikeString '*failed: Publish (no deploy).*'
        $run.Record | Should-MatchString $Text
    }

    It 'adds the with block when the workflow passes no inputs' {
        Initialize-FakeHub -Publish "    steps:`n      - name: Publish`n        uses: ALCops/rulebook-engine/actions/Publish@v1`n"
        (Invoke-Entry).Failure | Should-Be ''
        $hub.Committed.EndsWith("Publish@v1`n        with:`n          deploy: 'false'`n          baseUrl: https://arthurvdv.github.io/rulebook-smoke-test-1`n") | Should-BeTrue
    }

    It 'fails every check and still records the repository when the template is not copied in time' {
        Initialize-FakeHub
        $hub.Workflows = @('Validate.yaml')
        $run = Invoke-Entry
        $run.Failure | Should-BeLikeString "The smoke test of $repo failed: Validate, Publish (no deploy), Update Rulebook System Files, Change Rule.*"
        $run.Record | Should-MatchString 'The copy of the template did not happen within 0 s'
    }

    It 'stops with the message of gh and writes no record when the repository is not created' {
        Initialize-FakeHub
        $hub.FailCreate = $true
        $run = Invoke-Entry
        $run.Failure | Should-BeLikeString "gh repo create $repo --template failed (1): *name already exists*"
        $run.Record | Should-Be ''
    }

    It 'refuses a repository that is not a smoke repository' {
        Initialize-FakeHub
        (Invoke-Entry @{ Repository = 'ALCops/rulebook' }).Failure | Should-BeLikeString "*'Repository'*"
        $hub.Calls.Count | Should-Be 0
    }
}
