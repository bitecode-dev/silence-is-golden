# Set up the VM's desktop user (sacuser) as a Claude Code user would, for claude-live-on-vm.sh:
# the runners through install.ps1 (from this checkout's package in a file:// registry), Git
# for Windows (portable, in the user's folder), uv, Claude Code, the plugin, and a small
# Python project with tests in ~\demo. Prints one "step <name>: ok|FAIL ..." line per step.
param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Write-StepResult([string]$StepName, [bool]$IsOk, [string]$Detail) {
    $verdict = if ($IsOk) { 'ok' } else { 'FAIL' }
    Write-Output "step ${StepName}: $verdict $Detail"
}

# the runners
$registryPackageDirectory = Join-Path $env:LOCALAPPDATA 'silence-registry\silence-is-golden-cli'
New-Item -ItemType Directory -Path "$registryPackageDirectory\-" -Force | Out-Null
Copy-Item C:\sac\latest.json "$registryPackageDirectory\latest" -Force
Copy-Item C:\sac\package.tgz "$registryPackageDirectory\-\silence-is-golden-cli-$Version.tgz" -Force
$env:SILENCE_REGISTRY = 'file:///' + ((Join-Path $env:LOCALAPPDATA 'silence-registry') -replace '\\', '/')
Get-Content C:\sac\install.ps1 -Raw | Invoke-Expression
$runnerFolder = Join-Path $env:USERPROFILE '.local\bin'
Write-StepResult 'install-ps1' (Test-Path "$runnerFolder\silence.cmd") $runnerFolder

# Git for Windows, portable
$gitFolder = Join-Path $env:LOCALAPPDATA 'PortableGit'
$gitRelease = Invoke-RestMethod https://api.github.com/repos/git-for-windows/git/releases/latest
$portableGitAsset = $gitRelease.assets | Where-Object { $_.name -match '^PortableGit-.*-64-bit\.7z\.exe$' } | Select-Object -First 1
curl.exe --fail --silent --show-error --location --output "$env:TEMP\PortableGit.exe" $portableGitAsset.browser_download_url
Start-Process "$env:TEMP\PortableGit.exe" -ArgumentList '-o', $gitFolder, '-y' -Wait
$gitFolders = "$gitFolder\cmd", "$gitFolder\bin", "$gitFolder\usr\bin"
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
[Environment]::SetEnvironmentVariable('Path', ($gitFolders -join ';') + ";$userPath", 'User')
[Environment]::SetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', "$gitFolder\bin\bash.exe", 'User')
$env:Path = ($gitFolders -join ';') + ";$runnerFolder;$env:Path"
$env:CLAUDE_CODE_GIT_BASH_PATH = "$gitFolder\bin\bash.exe"
Write-StepResult 'git' (Test-Path "$gitFolder\usr\bin\sh.exe") $portableGitAsset.name

# uv, which the demo project's tests run with
Invoke-RestMethod https://astral.sh/uv/install.ps1 | Invoke-Expression
Write-StepResult 'uv' (Test-Path "$runnerFolder\uv.exe") ''

# Claude Code and the plugin
Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression
$claudeExecutable = Join-Path $runnerFolder 'claude.exe'
Write-StepResult 'claude' (Test-Path $claudeExecutable) ((& $claudeExecutable --version) -join ' ')
& $claudeExecutable plugin marketplace add bitecode-dev/silence-is-golden
& $claudeExecutable plugin install silence-is-golden@silence-is-golden
$pluginHook = Get-ChildItem "$env:USERPROFILE\.claude\plugins\cache" -Recurse -Filter require-silence.sh -ErrorAction SilentlyContinue | Select-Object -First 1
Write-StepResult 'plugin' ($null -ne $pluginHook) "$($pluginHook.FullName)"

# the demo project: two passing tests, pytest as a dev dependency
$demoFolder = Join-Path $env:USERPROFILE 'demo'
New-Item -ItemType Directory -Path "$demoFolder\tests" -Force | Out-Null
Set-Content "$demoFolder\pyproject.toml" "[project]`nname = `"demo`"`nversion = `"0.1.0`"`nrequires-python = `">=3.10`"`n`n[dependency-groups]`ndev = [`"pytest`"]`n"
Set-Content "$demoFolder\tests\test_basics.py" "def test_addition():`n    assert 1 + 1 == 2`n`n`ndef test_concatenation():`n    assert `"a`" + `"b`" == `"ab`"`n"
& git -C $demoFolder init -q
Write-StepResult 'demo' (Test-Path "$demoFolder\tests\test_basics.py") $demoFolder
