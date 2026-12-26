[CmdletBinding()]
param([string]$Destination)

$ErrorActionPreference = 'Stop'

if (!$Destination) {
    $Destination = Join-Path $PSScriptRoot '..\dist'
}

$null = New-Item -ItemType Directory -Force -Path $Destination
$Destination = (Resolve-Path $Destination).Path

$stage = Join-Path $env:TEMP (
    'Lapinou-Distribution-' + [guid]::NewGuid().ToString('N')
)

$null = New-Item -ItemType Directory -Path $stage

try {
    $engine = & "$PSScriptRoot\Construire-Moteur.ps1" -Destination $stage
    $interface = & "$PSScriptRoot\Construire.ps1" -Destination $stage -EngineArchive $engine
    Copy-Item "$PSScriptRoot\..\tests\Validation412.py" -Destination $stage
    Copy-Item "$PSScriptRoot\..\tests\Valider-412.ps1" -Destination $stage
    Copy-Item "$PSScriptRoot\..\docs\Candidat-412.md" -Destination $stage

    $inventory = @(
        foreach ($path in @($interface,$engine,"$stage\Validation412.py","$stage\Valider-412.ps1","$stage\Candidat-412.md")) {
            [ordered]@{
                name = [IO.Path]::GetFileName($path)
                bytes = (Get-Item $path).Length
                sha256 = (Get-FileHash $path -Algorithm SHA256).Hash
            }
        }
    )

    $manifest = [ordered]@{
        product = 'Lapinou'
        version = '4.12.2'
        platform = 'Windows'
        powershell = '5.1'
        python = '3.12'
        model = 'qwen2.5-coder:7b'
        files = $inventory
    }

    $manifest | ConvertTo-Json -Depth 6 |
        Set-Content "$stage\distribution.json" -Encoding UTF8

    $zip = Join-Path $Destination 'Lapinou-V4.12.2-Complete.zip'

    Compress-Archive -Path "$stage\*" -DestinationPath $zip -Force

    Write-Output $zip

} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}