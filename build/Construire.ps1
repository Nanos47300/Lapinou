[CmdletBinding()]
param([string]$Destination,[string]$EngineArchive)
if(!$Destination){$Destination=Join-Path $PSScriptRoot "..\dist"}
$ErrorActionPreference='Stop'
$files=@('Lapinou.ps1','Lapinou-Interface.ps1','Lapinou-Moteur.ps1','Lapinou-Processus.ps1',
    'Lapinou-Surveillance.ps1','Lapinou-Ollama.ps1','Lapinou-Projets.ps1','Lapinou-Commandes.ps1',
    'Lapinou-Flutter.ps1','Lapinou-Actions.ps1','Lapinou-MiseAJour.ps1','Lapinou-Serveurs.ps1','Lapinou-Theme.ps1')
function Read-Source([string]$path){
    $s=[IO.File]::ReadAllText($path).Replace("`r`n","`n")
    if($s -match '[^\x00-\x7F]'){throw "Source non ASCII, encoder pour PowerShell 5.1 : $path"}
    if($s -match '(?i)github_pat_|gh[pousr]_[a-z0-9]{20,}|-----BEGIN .*PRIVATE KEY|AIza[\w-]{30}|https?://[^/\s]+:[^/\s]+@|[A-Z]:\\Users\\'){throw "Source a examiner : $path"}
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s))
}
$bundle=[ordered]@{}
foreach($name in $files){
    $f=Join-Path $PSScriptRoot "..\src\$name"
    $errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($f,[ref]$null,[ref]$errors)
    if($errors){throw ($name+': '+($errors.Message -join ', '))}
    $bundle[$name]=Read-Source $f
}
$bundle['Lanceur.cs']=Read-Source (Join-Path $PSScriptRoot 'Lanceur.cs')
if(!$EngineArchive){$EngineArchive=& "$PSScriptRoot\Construire-Moteur.ps1" -Destination $Destination}
$bundle['Moteur.zip']=[Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path $EngineArchive).Path))
$data=ConvertTo-Json -InputObject $bundle -Compress
$sha=[Security.Cryptography.SHA256]::Create()
try{$hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($data))).Replace('-','')}finally{$sha.Dispose()}
$template=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Installer.ps1')).Replace("`r`n","`n")
$bridgeUpdate=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Passerelle.ps1')).Replace("`r`n","`n")
$retention=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Entretien.ps1')).Replace("`r`n","`n")
if (!$template.Contains('# @@BRIDGE_UPDATE@@') -or !$template.Contains('# @@RETENTION@@')) {
    throw 'Marqueurs de distribution absents.'
}
$scriptText=$template.Replace('# @@BRIDGE_UPDATE@@',$bridgeUpdate).Replace('# @@RETENTION@@',$retention).Replace('@@BUNDLE@@',$data).Replace('@@SHA256@@',$hash)
$null=New-Item -ItemType Directory -Force -Path $Destination
$file=Join-Path (Resolve-Path $Destination).Path 'Lapinou-V4.12.8-Installation.ps1'
[IO.File]::WriteAllText($file,$scriptText,[Text.UTF8Encoding]::new($true))
$file
