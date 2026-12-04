# Install silence in the Windows VM the way a user would, from one registry:
#   pypi  uv's official installer, then `uv tool install silence-is-golden==<version>`
#   npm   Node's official zip (v22.22.1 unless given, into C:\node), then
#         `npm install -g silence-is-golden-cli@<version>`
# A <version> that is a file in the VM (a wheel, an npm tarball) installs that file instead:
# the packages `just publish` would upload, checked before they are.
# Run by install-from-registries.sh: powershell -ExecutionPolicy Bypass -File install-silence.ps1 <registry> <version>
param(
    [Parameter(Mandatory)][ValidateSet('pypi', 'npm')][string]$Registry,
    [Parameter(Mandatory)][string]$Version,
    [string]$nodeRelease = 'v22.22.1'
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ($Registry -eq 'pypi') {
    Invoke-RestMethod https://astral.sh/uv/install.ps1 | Invoke-Expression
    $env:Path = "$HOME\.local\bin;$env:Path"
    if (Test-Path $Version) { uv tool install $Version } else { uv tool install "silence-is-golden==$Version" }
} else {
    # Windows' own curl.exe: nodejs.org answered PowerShell's Invoke-WebRequest with 400.
    curl.exe --fail --silent --show-error --location --output "$env:TEMP\node.zip" "https://nodejs.org/dist/$nodeRelease/node-$nodeRelease-win-x64.zip"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Expand-Archive "$env:TEMP\node.zip" -DestinationPath C:\ -Force
    if (Test-Path C:\node) { Remove-Item C:\node -Recurse -Force }
    Rename-Item "C:\node-$nodeRelease-win-x64" C:\node
    $env:Path = "C:\node;$env:APPDATA\npm;$env:Path"
    Write-Output "node $(node --version), npm $(npm --version)"
    if (Test-Path $Version) { npm install -g $Version } else { npm install -g "silence-is-golden-cli@$Version" }
}
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
