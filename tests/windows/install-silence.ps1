# Install silence in the Windows VM the way a user would, from one registry:
#   pypi  uv's official installer, then `uv tool install silence-is-golden==<version>`
#   npm   Node's official zip (current LTS, into C:\node), then
#         `npm install -g silence-is-golden-cli@<version>`
# Run by install-from-registries.sh: powershell -ExecutionPolicy Bypass -File install-silence.ps1 <registry> <version>
param([Parameter(Mandatory)][ValidateSet('pypi', 'npm')][string]$Registry, [Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ($Registry -eq 'pypi') {
    Invoke-RestMethod https://astral.sh/uv/install.ps1 | Invoke-Expression
    $env:Path = "$HOME\.local\bin;$env:Path"
    uv tool install "silence-is-golden==$Version"
} else {
    $nodeRelease = (Invoke-RestMethod https://nodejs.org/dist/index.json | Where-Object { $_.lts } | Select-Object -First 1).version
    Invoke-WebRequest "https://nodejs.org/dist/$nodeRelease/node-$nodeRelease-win-x64.zip" -OutFile "$env:TEMP\node.zip"
    Expand-Archive "$env:TEMP\node.zip" -DestinationPath C:\ -Force
    if (Test-Path C:\node) { Remove-Item C:\node -Recurse -Force }
    Rename-Item "C:\node-$nodeRelease-win-x64" C:\node
    $env:Path = "C:\node;$env:APPDATA\npm;$env:Path"
    Write-Output "node $(node --version), npm $(npm --version)"
    npm install -g "silence-is-golden-cli@$Version"
}
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
