[CmdletBinding()]
param([switch]$Simulation,[ValidateRange(0,168)][int]$Heures=0)
$ErrorActionPreference='Stop'
if($Simulation -and $Heures){throw 'Le test de duree exige Qwen et Bubblewrap.'}
$archive=Join-Path $PSScriptRoot 'Lapinou-V4.12.1-Moteur.zip'
$manifest=Get-Content (Join-Path $PSScriptRoot 'distribution.json') -Raw -Encoding UTF8 | ConvertFrom-Json
foreach($name in 'Lapinou-V4.12.1-Moteur.zip','Validation412.py','Lapinou-V4.12.1-Installation.ps1','Valider-412.ps1'){
    $entry=@($manifest.files | Where-Object {$_.name -ceq $name})
    if($entry.Count -ne 1 -or (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $name)).Hash -ne $entry[0].sha256){throw "Fichier incorrect : $name"}
}
& (Join-Path $PSScriptRoot 'Lapinou-V4.12.1-Installation.ps1') -CheckOnly
$python=(Get-Command python.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
& $python -B -c "import sys;sys.exit(0 if sys.version_info[:2]==(3,12) else 1)"
if($LASTEXITCODE){throw 'Python 3.12 requis.'}
$null=Get-Command git.exe -CommandType Application -ErrorAction Stop
if(!$Simulation){
    $issues=@()
    try {
        $models=(Invoke-RestMethod 'http://127.0.0.1:11434/api/tags' -TimeoutSec 10).models.name
        if('qwen2.5-coder:7b' -notin $models){$issues+='Modele qwen2.5-coder:7b absent'}
    } catch {$issues+='Ollama local indisponible'}
    try {
        & wsl.exe -d Ubuntu --exec /usr/bin/bwrap --version
        if($LASTEXITCODE){$issues+='Bubblewrap indisponible dans Ubuntu'}
    } catch {$issues+='WSL indisponible'}
    if($issues.Count){throw ($issues -join ' / ')}
}
$id=[guid]::NewGuid().ToString('N').Substring(0,12)
$stage=Join-Path $env:TEMP ('L412-'+$id)
$log=Join-Path $PSScriptRoot ('Test-412-'+$id+'.log')
$null=New-Item -ItemType Directory -Path $stage
try{
    Expand-Archive -LiteralPath $archive -DestinationPath $stage
    $null=New-Item -ItemType Directory -Path (Join-Path $stage 'tests')
    $test=Join-Path $stage 'tests\Validation412.py'
    Copy-Item (Join-Path $PSScriptRoot 'Validation412.py') -Destination $test
    $options=@('-B','-u',$test)
    if(!$Simulation){$options+=@('--real','--hours',[string]$Heures)}
    Write-Host "Journal : $log"
    & $python @options | Tee-Object -FilePath $log
    if($LASTEXITCODE){throw 'Echec de la validation, ne pas basculer la passerelle.'}
    Write-Host 'Validation terminee. Aucun changement de passerelle.'
} finally {
    $expected=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('L412-'+$id)
    if((Resolve-Path -LiteralPath $stage).Path -eq $expected -and !((Get-Item -LiteralPath $stage).Attributes -band [IO.FileAttributes]::ReparsePoint)){
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
