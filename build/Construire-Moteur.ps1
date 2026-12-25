[CmdletBinding()]
param([string]$Destination)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot

if (!$Destination) {
    $Destination = Join-Path $repo 'dist'
}

$null = New-Item -ItemType Directory -Force -Path $Destination
$Destination = (Resolve-Path $Destination).Path

$stage = Join-Path $env:TEMP (
    'Lapinou-Moteur-' + [guid]::NewGuid().ToString('N')
)

$null = New-Item -ItemType Directory -Path "$stage\bridge"

Push-Location $repo

try {
    $files = @(git ls-files bridge | Where-Object {
        $_ -match '^bridge/[a-zA-Z0-9_]+\.py$'
    })

    if ($LASTEXITCODE -ne 0 -or $files.Count -eq 0) {
        throw 'Inventaire Python indisponible'
    }

    $inventory = @(
        foreach ($file in $files) {
            $target = Join-Path $stage $file

            Copy-Item -LiteralPath $file -Destination $target

            [ordered]@{
                path = $file
                sha256 = (Get-FileHash $target -Algorithm SHA256).Hash
                bytes = (Get-Item $target).Length
            }
        }
    )

    $manifest = [ordered]@{
        version = '4.12'
        component = 'Lapinou-Moteur'
        commit = (git rev-parse HEAD)
        python = '3.12'
        files = $inventory
    }

    $manifest | ConvertTo-Json -Depth 6 |
        Set-Content "$stage\manifest.json" -Encoding UTF8

    python -m compileall -q "$stage\bridge"

    if ($LASTEXITCODE -ne 0) {
        throw 'Compilation moteur invalide'
    }

    Get-ChildItem "$stage\bridge" -Directory -Filter '__pycache__' |
        Remove-Item -Recurse -Force

    $zip = Join-Path $Destination 'Lapinou-V4.12-Moteur.zip'

    Compress-Archive -Path "$stage\*" -DestinationPath $zip -Force

    Write-Output $zip

} finally {
    Pop-Location

    if (Test-Path -LiteralPath $stage) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}