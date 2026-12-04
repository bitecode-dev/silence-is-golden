# Set up the Windows VM the way a Claude Code user would, for agents-on-vm.sh:
#   1. the runners, with install.ps1 piped to iex as the README says, from a local copy of the
#      npm registry holding this checkout's package (C:\sac\registry, made here from the pushed
#      package.tgz and latest.json);
#   2. Git for Windows (portable), which Claude Code requires on Windows and whose sh runs
#      the plugin's hook;
#   3. Claude Code with its official installer, then the plugin from its marketplace.
# Prints one "step <name>: ok|FAIL ..." line per step; the details go to the console too.
param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Write-StepResult([string]$StepName, [bool]$IsOk, [string]$Detail) {
    $verdict = if ($IsOk) { 'ok' } else { 'FAIL' }
    Write-Output "step ${StepName}: $verdict $Detail"
}

# 1. the runners, through install.ps1 and a file:// registry
$packageDirectory = 'C:\sac\registry\silence-is-golden-cli'
New-Item -ItemType Directory -Path "$packageDirectory\-" -Force | Out-Null
Copy-Item C:\sac\latest.json "$packageDirectory\latest" -Force
Copy-Item C:\sac\package.tgz "$packageDirectory\-\silence-is-golden-cli-$Version.tgz" -Force
# install.cmd reads the latest version from npm's dist-tags endpoint
New-Item -ItemType Directory -Path 'C:\sac\registry\-\package\silence-is-golden-cli' -Force | Out-Null
Set-Content 'C:\sac\registry\-\package\silence-is-golden-cli\dist-tags' "{`"latest`":`"$Version`"}" -NoNewline -Encoding ascii
$env:SILENCE_REGISTRY = 'file:///C:/sac/registry'
Get-Content C:\sac\install.ps1 -Raw | Invoke-Expression
$runnerFolder = Join-Path $env:USERPROFILE '.local\bin'
$userPathFolders = [Environment]::GetEnvironmentVariable('Path', 'User') -split ';'
Write-StepResult 'install-ps1' ((Test-Path "$runnerFolder\silence.cmd") -and (Test-Path "$runnerFolder\silence") -and ($userPathFolders -contains $runnerFolder)) "$runnerFolder"

# 2. Git for Windows, portable, its latest release
$gitRelease = Invoke-RestMethod https://api.github.com/repos/git-for-windows/git/releases/latest
$portableGitAsset = $gitRelease.assets | Where-Object { $_.name -match '^PortableGit-.*-64-bit\.7z\.exe$' } | Select-Object -First 1
curl.exe --fail --silent --show-error --location --output "$env:TEMP\PortableGit.exe" $portableGitAsset.browser_download_url
Start-Process "$env:TEMP\PortableGit.exe" -ArgumentList '-o', 'C:\git', '-y' -Wait
$gitFolders = 'C:\git\cmd', 'C:\git\bin', 'C:\git\usr\bin'
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
[Environment]::SetEnvironmentVariable('Path', ($gitFolders -join ';') + ";$userPath", 'User')
[Environment]::SetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', 'C:\git\bin\bash.exe', 'User')
$env:Path = ($gitFolders -join ';') + ";$runnerFolder;$env:Path"
$env:CLAUDE_CODE_GIT_BASH_PATH = 'C:\git\bin\bash.exe'
Write-StepResult 'git' (Test-Path C:\git\usr\bin\sh.exe) $portableGitAsset.name

# 3. Claude Code, then the plugin
Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression
$claudeExecutable = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
Write-StepResult 'claude' (Test-Path $claudeExecutable) ((& $claudeExecutable --version) -join ' ')
& $claudeExecutable plugin marketplace add bitecode-dev/silence-is-golden
& $claudeExecutable plugin install silence-is-golden@silence-is-golden
$pluginHooks = Get-ChildItem "$env:USERPROFILE\.claude\plugins\cache" -Recurse -Filter require-silence.sh -ErrorAction SilentlyContinue | Select-Object -First 1
Write-StepResult 'plugin' ($null -ne $pluginHooks) "$($pluginHooks.FullName)"
