[CmdletBinding()]
param([switch]$Check)

$ErrorActionPreference = 'Stop'
$project = Join-Path $env:USERPROFILE 'StudioProjects\Cmr47'
$config = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CMR47\local.json'
$terminal = Join-Path $project 'tool\lapinou_terminal.ps1'

try {
    foreach ($path in @($config, $terminal)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Fichier CMR47 introuvable : $path"
        }
    }
    $settings = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
    if ($settings.RepoRoot -ne $project) { throw 'Le depot configure a change. Verifier local.json.' }
    if ($Check) {
        & $terminal -Config $config -RepoRoot $project -DryRun
        return
    }
    & $terminal -Config $config
} catch {
    if ($Check) { throw }
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Lapinou - Demarrage')
    exit 1
}
