# Exercise the dashboard without starting any process or touching a real runner.
$ErrorActionPreference='Stop'
$source=Join-Path $PSScriptRoot '..\src\Lapinou-Interface.ps1'
$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($source,[ref]$null,[ref]$errors)
if($errors){throw 'Interface illisible'}
foreach($fn in $ast.FindAll({param($n)
    $n -is [Management.Automation.Language.FunctionDefinitionAst] -and
    $n.Name -in 'Get-LapinouRunnerState','Get-LapinouBridgeSummary','Update-LapinouRunner'
},$true)){. ([scriptblock]::Create($fn.Extent.Text))}
$project='C:\Fixtures\project'
$config='settings.json'
$script:desk=@{RunnerStatus=@{}; RunnerStart=@{};Palette=@{OK='green';Ink='black';Accent='orange'}}
$form=@{}
$tray=@{}
function Test-Path {return $script:available}
function Get-Content {
    if($args -contains $config){return '{"RepoRoot":"C:\\Fixtures\\project","RunnerRoot":"C:\\Fixtures\\runner"}'}
    return '{"agentName":"CMR47-LAPINOU-D"}'
}
function Get-CimInstance {
    if($script:broken){throw 'CIM unavailable'}
    $script:processes
}
function Check-Runner($expected,$enabled) {
    Update-LapinouRunner
    if($script:desk.RunnerState -ne $expected -or $script:desk.RunnerStart.Enabled -ne $enabled){
        throw "Expected $expected, found $($script:desk.RunnerState)"
    }
}
$script:processes=@()
$script:available=$false
Check-Runner Missing $false
$script:available=$true
Check-Runner Off $true
$script:runnerLaunch=[pscustomobject]@{HasExited=$false}
Check-Runner Starting $false
$script:runnerLaunch=$null
$script:runnerFailed=$true
Check-Runner Failed $true
$script:processes=@([pscustomobject]@{Name='Runner.Listener.exe';ExecutablePath='C:\Fixtures\runner\bin\Runner.Listener.exe'})
Check-Runner Idle $false
$script:processes+=[pscustomobject]@{Name='Runner.Worker.exe';ExecutablePath='C:\Fixtures\runner\bin.2.338.2\Runner.Worker.exe'}
Check-Runner Busy $false
$script:processes=@([pscustomobject]@{Name='Runner.Worker.exe';ExecutablePath='C:\Other\bin\Runner.Worker.exe'})
Check-Runner Unknown $false
$script:broken=$true
Check-Runner Unknown $false
Write-Output 'OK service GitHub, huit cas dont autre projet, travail en cours et inventaire indisponible'
