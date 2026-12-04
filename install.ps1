# Install the `silence` runners on Windows, without Python or Node, from PowerShell:
#
#   irm https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/install.ps1 | iex
#
# It takes both runners from a released version of the npm package (the registry serves every
# release over HTTPS; no build, no dependency): silence.cmd for cmd.exe and PowerShell, and
# silence, the sh script, for Git Bash (where Claude Code runs its commands). They go to
# %USERPROFILE%\.local\bin, which is added to your user PATH when it is not on it.
#
#   SILENCE_VERSION      the version to install (default: the latest release)
#   SILENCE_INSTALL_DIR  where to put the runners (default: %USERPROFILE%\.local\bin)
#   SILENCE_REGISTRY     the npm registry to read (default: https://registry.npmjs.org)
#
# Needs Windows 10 1803 or later (for tar.exe). The Claude Code plugin installs separately:
# see the README.

# Everything runs inside this function, called on the last line: a download cut short by the
# network runs nothing.
function Install-SilenceRunner {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $registry = if ($env:SILENCE_REGISTRY) { $env:SILENCE_REGISTRY } else { 'https://registry.npmjs.org' }
    $installDirectory = if ($env:SILENCE_INSTALL_DIR) { $env:SILENCE_INSTALL_DIR } else { Join-Path $env:USERPROFILE '.local\bin' }
    $packageName = 'silence-is-golden-cli'

    $version = $env:SILENCE_VERSION
    if (-not $version) {
        $version = (Invoke-RestMethod "$registry/$packageName/latest").version
        if (-not $version) { throw "silence install: no version in $registry/$packageName/latest" }
    }

    $downloadDirectory = Join-Path ([IO.Path]::GetTempPath()) ("silence-install-" + [Guid]::NewGuid())
    New-Item -ItemType Directory -Path $downloadDirectory | Out-Null
    try {
        $packageArchive = Join-Path $downloadDirectory 'package.tgz'
        Invoke-WebRequest "$registry/$packageName/-/$packageName-$version.tgz" -OutFile $packageArchive -UseBasicParsing
        & tar.exe -xzf $packageArchive -C $downloadDirectory package/bin/silence package/bin/silence.cmd
        if ($LASTEXITCODE -ne 0) { throw "silence install: no runners in $packageName $version" }

        New-Item -ItemType Directory -Path $installDirectory -Force | Out-Null
        foreach ($runnerName in 'silence', 'silence.cmd') {
            Copy-Item (Join-Path $downloadDirectory "package\bin\$runnerName") (Join-Path $installDirectory $runnerName) -Force
        }
    } finally {
        Remove-Item $downloadDirectory -Recurse -Force -ErrorAction SilentlyContinue
    }
    $installedVersion = & (Join-Path $installDirectory 'silence.cmd') --version
    Write-Output "installed $installedVersion in $installDirectory (silence.cmd, and silence for Git Bash)"

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $userPathFolders = if ($userPath) { $userPath -split ';' } else { @() }
    if ($userPathFolders -notcontains $installDirectory) {
        $newUserPath = if ($userPath) { "$installDirectory;$userPath" } else { $installDirectory }
        [Environment]::SetEnvironmentVariable('Path', $newUserPath, 'User')
        Write-Output "added $installDirectory to your user PATH: open a new terminal to use silence"
    }
}

Install-SilenceRunner
