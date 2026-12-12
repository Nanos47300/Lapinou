param(
    [Parameter(Mandatory=$true)]
    [ValidateSet("APK","PORTAIL","OFFICIEL")]
    [string]$Action
)

$ErrorActionPreference = 'Stop'
$project = "$env:USERPROFILE\StudioProjects\Cmr47"
$config = "$env:LOCALAPPDATA\CMR47\local.json"

$mutex = [System.Threading.Mutex]::new(
    $false,"Local\LapinouCompilation"
)
$locked = $false

try {
    try {
        $locked = $mutex.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        $locked = $true
    }

    if (!$locked) {
        throw "Une autre operation Lapinou est active."
    }

    Set-Location -LiteralPath $project

    switch ($Action) {
        "APK" {
            $target = "$project\tool\local_build.ps1"
        }
        "PORTAIL" {
            $target = "$project\tool\publier_portail_cmr47.ps1"
        }
        "OFFICIEL" {
            $target = "$project\tool\lapinou_publish_official.ps1"
        }
    }

    if (!(Test-Path -LiteralPath $target)) {
        throw "Script CMR47 introuvable : $target"
    }

    $Host.UI.RawUI.WindowTitle = "Lapinou V1.9 - $Action"

    Write-Host "`n=== LAPINOU V1.9 ===" -ForegroundColor Cyan
    Write-Host "Operation : $Action"
    Write-Host "Script : $target"

    Get-Command -Name $target -Syntax

    $command = Get-Command -Name $target -CommandType ExternalScript
    $arguments = @{}

    if ($command.Parameters -and
        $command.Parameters.ContainsKey("Config")) {
        $arguments["Config"] = $config
    }

    if ($command.Parameters -and
        $command.Parameters.ContainsKey("RepoRoot")) {
        $arguments["RepoRoot"] = $project
    }

    if ($Action -ne "APK") {

        Write-Host "`nATTENTION : PUBLICATION CMR47" -ForegroundColor Yellow

        if ((Read-Host "Ecrire PUBLIER pour continuer") -cne "PUBLIER") {
            Write-Host "Publication annulee."
            return
        }

        $branch = git branch --show-current

        if ($LASTEXITCODE -ne 0 -or $branch -ne "main") {
            throw "Publication refusee : branche incorrecte."
        }

        $changes = @(git status --porcelain)

        if ($LASTEXITCODE -ne 0 -or $changes.Count -gt 0) {
            throw "Publication refusee : modifications locales ou erreur Git."
        }

        git fetch origin

        if ($LASTEXITCODE -ne 0) {
            throw "Connexion GitHub impossible."
        }

        $local = git rev-parse HEAD
        if ($LASTEXITCODE -ne 0) {
            throw "Commit local introuvable."
        }

        $remote = git rev-parse origin/main
        if ($LASTEXITCODE -ne 0) {
            throw "Commit distant introuvable."
        }

        if ($local -ne $remote) {
            throw "Publication refusee : depot non synchronise."
        }

    } else {
        if ((Read-Host "Ecrire COMPILER pour continuer") -cne "COMPILER") {
            return
        }
    }

    Write-Host "`n=== EXECUTION ===" -ForegroundColor Green

    $LASTEXITCODE = 0
    & $target @arguments

    if ($LASTEXITCODE -ne 0) {
        throw "Le script a retourne une erreur : $LASTEXITCODE"
    }

    Write-Host "`nScript termine. Verifier son resultat." -ForegroundColor Cyan

} catch {
    Write-Host "`nERREUR : $($_.Exception.Message)" -ForegroundColor Red
} finally {
    if ($locked) {
        $mutex.ReleaseMutex()
    }
    $mutex.Dispose()
}
