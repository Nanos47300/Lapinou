param([string]$ReadyEvent,[switch]$Smoke,[switch]$Background)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Lapinou-Processus.ps1"
if($env:LAPINOU_TEST_ID -and $env:LOCALAPPDATA -notlike "*$env:LAPINOU_TEST_ID*"){throw "Profil de test invalide."}
if($Smoke -and $env:LAPINOU_TEST_ID -notmatch '^[a-f0-9]{32}$'){throw 'Test non isole.'}
trap { Write-LapinouWatchLog ('Interface : '+$_.Exception.Message); exit 1 }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$project = "$env:USERPROFILE\StudioProjects\Cmr47"
$config = "$env:LOCALAPPDATA\CMR47\local.json"

$activationEvent = [Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::AutoReset,(Get-LapinouObjectName 'LapinouShowV3'))
$mutex = [System.Threading.Mutex]::new($false, (Get-LapinouObjectName 'LapinouInterface'))

try {
    $acquired = $mutex.WaitOne(0)
} catch [System.Threading.AbandonedMutexException] {
    $acquired = $true
}

if (!$acquired) {
    $null=$activationEvent.Set()
    $activationEvent.Dispose()
    $mutex.Dispose()
    return
}

$form = New-Object Windows.Forms.Form
if($Background){$form.ShowInTaskbar=$false;$form.Opacity=0}
$form.Text = "Lapinou V4.10 - CMR47"
$form.StartPosition = "CenterScreen"

$form.SuspendLayout()
. "$PSScriptRoot\Lapinou-Theme.ps1"

$status = New-Object Windows.Forms.TextBox
$status.Multiline = $true
$status.ReadOnly = $true
$status.ScrollBars = "Vertical"
$form.Controls.Add($status)

function Get-Engine {
    $script:engineUnknown=$false
    if(!(Test-Path -LiteralPath $config -PathType Leaf)){return}
    try {
        $legacy=Join-Path $project 'tool\local_console.ps1'
        $current=Join-Path $PSScriptRoot 'Lapinou-Moteur.ps1'
        Get-CimInstance Win32_Process -Filter "name='powershell.exe'" -ErrorAction Stop |
            Where-Object {
                $_.CommandLine -match ('(?i)\s-File\s+"?(?:'+[regex]::Escape($legacy)+'|'+[regex]::Escape($current)+')"?(\s|$)')
            }
    } catch {
        $script:engineUnknown=$true
        if(Test-LapinouDue 'inventory'){
            Set-LapinouDelay 'inventory' 60
            Write-LapinouWatchLog 'Inventaire CIM indisponible. Relance moteur suspendue.'
        }
    }
}
function Start-ManagedEngine {
    if($script:engineProcess -and !$script:engineProcess.HasExited){return}
    if((Get-Engine) -or $script:engineUnknown){return}
    if(!(Test-LapinouDue 'engine')){return}
    Set-LapinouDelay 'engine' 60
    try {
        if(!(Test-Path -LiteralPath $config) -or !(Test-Path -LiteralPath "$project\tool\local_common.ps1")){
            throw 'CMR47 non configure. Interface seule.'
        }
        if($script:engineProcess){$script:engineProcess.Dispose()}
        $script:engineProcess=Start-LapinouScript "$PSScriptRoot\Lapinou-Moteur.ps1" ('-Config "{0}"' -f $config)
        Write-LapinouWatchLog ("Demarrage moteur, PID "+$script:engineProcess.Id)
    } catch {Write-LapinouWatchLog ('Moteur : '+$_.Exception.Message)}
}

# The local sync engine and the GitHub worker have separate lifetimes.
$script:runnerLaunch=$null
$script:runnerFailed=$false
function Get-LapinouRunnerState {
    if(!(Test-Path -LiteralPath $config -PathType Leaf)){return 'Missing'}
    try {
        $settings=Get-Content -LiteralPath $config -Raw -ErrorAction Stop | ConvertFrom-Json
        if($settings.RepoRoot -ne $project -or !$settings.RunnerRoot -or
           !(Test-Path -LiteralPath "$project\tool\local_runner.ps1" -PathType Leaf)){return 'Missing'}
        $root=[IO.Path]::GetFullPath($settings.RunnerRoot).TrimEnd('\')
        $registration=Get-Content -LiteralPath "$root\.runner" -Raw -ErrorAction Stop | ConvertFrom-Json
        if($registration.agentName -ne 'CMR47-LAPINOU-D'){return 'Missing'}
        $processes=@(Get-CimInstance Win32_Process -Filter "Name='Runner.Listener.exe' OR Name='Runner.Worker.exe'" -ErrorAction Stop)
        $own=@($processes | Where-Object {
            $_.ExecutablePath -and $_.ExecutablePath -match ('^'+[regex]::Escape($root)+'\\bin(?:\.[0-9.]+)?\\Runner\.(Listener|Worker)\.exe$')
        })
        if(@($own | Where-Object Name -eq 'Runner.Worker.exe').Count){return 'Busy'}
        if(@($own | Where-Object Name -eq 'Runner.Listener.exe').Count){return 'Idle'}
        if($processes.Count){return 'Unknown'}
        if($script:runnerLaunch){
            if(!$script:runnerLaunch.HasExited){return 'Starting'}
            $script:runnerLaunch.Dispose()
            $script:runnerLaunch=$null
            $script:runnerFailed=$true
        }
        if($script:runnerFailed){return 'Failed'}
        return 'Off'
    } catch {return 'Unknown'}
}

# Read-only bridge status; never start or stop the autonomous worker.
function Get-LapinouBridgeSummary {
    $file=Join-Path $env:LOCALAPPDATA 'Lapinou\bridge-test\status.json'
    try {
        if(!(Test-Path -LiteralPath $file -PathType Leaf)){return 'Passerelle : inconnue'}
        $s=Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json
        $age=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-[double]$s.updated_at
        $process=Get-Process -Id ([int]$s.pid) -ErrorAction SilentlyContinue
        if(!$process -or $process.ProcessName -ne 'pythonw'){return 'Passerelle : processus absent'}
        $label=switch([string]$s.phase){
            'polling' {'Recherche missions'}
            'private_exchange' {'Traitement / echanges'}
            'report_delivery' {'Envoi rapports'}
            'generating' {'Generation'}
            'waiting' {'En attente'}
            'retrying' {'Nouvel essai'}
            'stopped' {'Arretee'}
            default {'Etat inconnu'}
        }
        if($s.phase -eq 'private_exchange'){
            $activityFile=Join-Path $env:LOCALAPPDATA 'Lapinou\bridge-test\activity.json'
            try {
                $a=Get-Content -LiteralPath $activityFile -Raw -ErrorAction Stop | ConvertFrom-Json
                if($a.pid -eq $s.pid -and $a.updated_at -ge $s.updated_at -and $a.mission_id -match '^TEST-[0-9]+
        return ('Passerelle : '+$label)
    } catch {return 'Passerelle : etat illisible'}
}

function Update-LapinouRunner {
    $desk=$script:desk
    $state=Get-LapinouRunnerState
    if($state -in 'Busy','Idle'){
        $script:runnerFailed=$false
        if($script:runnerLaunch){$script:runnerLaunch.Dispose();$script:runnerLaunch=$null}
    }
    $label=switch($state){
        'Busy'     {'Travail en cours'}
        'Idle'     {'En attente de travail'}
        'Starting' {'D\u00e9marrage en cours'}
        'Failed'   {'Service interrompu'}
        'Missing'  {'Non configur\u00e9'}
        'Off'      {'Service arr\u00eat\u00e9'}
        default    {'\u00c9tat inconnu'}
    }
    $desk.RunnerStatus.Text='GitHub  '+[char]0x00B7+'  '+[regex]::Unescape($label)
    $desk.RunnerStatus.ForeColor=switch($state){
        'Busy' {$desk.Palette.Accent}
        'Idle' {$desk.Palette.OK}
        default {$desk.Palette.Ink}
    }
    $desk.RunnerStart.Enabled=$state -in 'Off','Failed'
    $desk.RunnerStart.Text=if($state -eq 'Failed'){'Relancer GitHub'}else{'Lancer GitHub'}
    $desk.RunnerStatus.AccessibleName=$desk.RunnerStatus.Text
    $form.Text='Lapinou V4.10 - CMR47  |  '+$desk.RunnerStatus.Text+'  |  '+(Get-LapinouBridgeSummary)
    $tray.Text='Lapinou  |  '+$desk.RunnerStatus.Text
    $desk.RunnerState=$state
}

function Start-LapinouRunner {
    Update-LapinouRunner
    if($env:LAPINOU_TEST_ID -or !$script:desk.RunnerStart.Enabled){return}
    $script:desk.RunnerStart.Enabled=$false
    try {
        $script:runnerFailed=$false
        $script:runnerLaunch=Start-LapinouScript "$project\tool\local_runner.ps1" ('-Config "{0}"' -f $config)
        Write-LapinouWatchLog 'GitHub : lancement du service demande.'
    } catch {
        $script:runnerFailed=$true
        Write-LapinouWatchLog ('GitHub : '+$_.Exception.Message)
        [void][Windows.Forms.MessageBox]::Show("Impossible de lancer le service GitHub. Consulte le journal.",'Lapinou')
    }
    Update-LapinouRunner
}

function Refresh-Status {
    $c = $null; $logs = $null
    $engine = @(Get-Engine)
    $state=if($script:engineUnknown){"INCONNU"}elseif($engine.Count){"ACTIF"}else{"ARRETE"}
    Update-LapinouRunner
    $context = Get-LapinouContext
    $script:lapinouRenderedContext = $context
    $script:lapinouRenderedApi = $script:lapinouAiApi
    $ollama = if ($script:lapinouAiApi -eq "joignable") {
        "ACTIF"
    } elseif ($script:lapinouAiApi -eq "indisponible") {"INDISPONIBLE"} else {"VERIFICATION"}

    $lines = @(
        "Projet : CMR47"
        "Version Lapinou : 4.10"
        "Moteur Lapinou : $state"
        $script:desk.RunnerStatus.Text
        (Get-LapinouBridgeSummary)
        "Ollama : $ollama"
        "Actualisation : $(Get-Date -Format HH:mm:ss)"
        ""
    )

    try {
        $c = Get-Content $config -Raw | ConvertFrom-Json
        $lines += "Hot reload automatique : $($c.AutoDebug)"
        $logs = Get-ChildItem $c.StateRoot -Filter "console-*.log" |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1

        if ($logs) {
            $lines += ""
            $tail = @(Get-Content $logs.FullName -Tail 100)
            $lines += "Historique Android (ancien moteur) :"
            foreach($pattern in @("session\.json\s*:","applied\.json\s*:")){
                $last = $tail | Where-Object {$_ -match $pattern} | Select-Object -Last 1
                if($last){$lines += $last}
            }
            $lines += "Journal courant : bouton Journal."
        }
    } catch {
        $lines += $_.Exception.Message
    }

        $lines = @(Get-Cmr47GitStatus) + @($lines)
# LapinouSingleDiagnostic45 - no intermediate display
    if($context -eq "Android"){Update-LapinouDevices}
    else{
        Set-LapinouLight $lightUsb "ADB : NON REQUIS (WEB)" "NEUTRAL"
        Set-LapinouLight $lightFlutter "FLUTTER : NON REQUIS (WEB)" "NEUTRAL"
    }
    $contextButton.Text = "Mode "+$context
    $issues = @()

    if ($script:engineUnknown) {
        $issues += "MOTEUR : inventaire indisponible, aucune relance automatique."
    } elseif ($engine.Count -eq 0) {
        $issues += "MOTEUR : utiliser Demarrer le moteur."
    }

    if(@($engine | Where-Object {$_.CommandLine -match 'local_console\.ps1'}).Count){
        $issues += "MOTEUR : synchronisation locale active (ancienne session)."
    }
    if (!$c) {
        $issues += "CONFIG : fichier local.json inaccessible."
    } elseif ($context -eq "Android" -and $c.AutoDebug -eq $false) {
        $issues += "DEBUG : option AutoDebug desactivee."
    }

    switch ($lightUsb.Text) {
        "ADB DECONNECTE" {
            $issues += "USB : brancher le telephone et verifier le cable."
        }
        "ADB NON AUTORISE" {
            $issues += "USB : deverrouiller le telephone et autoriser le debogage."
        }
        "ADB INTROUVABLE" {
            $issues += "ADB : verifier Android SDK / platform-tools."
        }
        "ADB HORS LIGNE" {
            $issues += "ADB : debrancher puis rebrancher le telephone."
        }
        "ADB SANS REPONSE" {
            $issues += "ADB : le service ne repond pas."
        }
        "ERREUR ADB" {
            $issues += "ADB : consulter les journaux."
        }
        "ETAT ADB INCONNU" {
            $issues += "ADB : verification impossible."
        }
    }

    if ($lightFlutter.Text -eq "FLUTTER ARRETE") {
        $issues += "FLUTTER : aucune session run ou attach detectee."
    }

    if ($lightFlutter.Text -eq "FLUTTER ACTIF - A VERIFIER") {
        $issues += "FLUTTER : session active, hot reload a confirmer."
    }

    if ($script:gitSummary -match "^Etat : MODIFICATIONS LOCALES$") {
        $issues += "GIT : sauvegarder les modifications avant synchronisation."
    }

    if ($script:gitSummary -match "SYNCHRONISATION NECESSAIRE") {
        $issues += "GIT : depot local et distant differents."
    }

    if ($script:gitSummary -match "BRANCHE DIFFERENTE") {
        $issues += "GIT : verifier la branche de travail."
    }

    if ($script:gitSummary -match "VERIFICATION IMPOSSIBLE") {
        $issues += "GIT : diagnostic du depot impossible."
    }

    if ($ollama -eq "INDISPONIBLE") {
        $issues += "OLLAMA : API locale indisponible."
    }

    if ($c -and !$logs) {
        $issues += "JOURNAL : aucun fichier trouve."
    }

    if ($issues.Count -eq 0) {
        $issues += "Aucune anomalie detectee par les controles disponibles."
    }

    $report = @(
        "========== DIAGNOSTIC LAPINOU =========="
        "Analyse : $(Get-Date -Format HH:mm:ss)"
        "Mode : $context"
        $(if($context -eq "Web"){"USB et session Flutter Android non requis pour le portail Web."}else{"USB et Flutter : surveillance Android."})
        ""
    )

    foreach ($issue in $issues) {
        $report += "- $issue"
    }

    $report += ""
    $report += "========================================"
    $report += ""

    $report += "Relance automatique : moteur=$script:watchEngine | ADB=$script:watchAdb | Ollama=$script:watchOllama"
    $report += ""
    $script:lapinouDiagnosticRaw = (@($report) + @($lines)) -join [Environment]::NewLine

    if ($engine.Count -gt 0) {
        Set-LapinouLight $lightEngine "MOTEUR ACTIF" "OK"
    } elseif($script:engineUnknown){
        Set-LapinouLight $lightEngine "MOTEUR INCONNU" "UNKNOWN"

    } else {
        Set-LapinouLight $lightEngine "MOTEUR ARRETE" "OFF"
    }

    if ($ollama -eq "ACTIF") {
        Set-LapinouLight $lightOllama "OLLAMA / IA ACTIF" "OK"
    } elseif($ollama -eq "INDISPONIBLE") {
        Set-LapinouLight $lightOllama "OLLAMA INDISPONIBLE" "OFF"
    } else {
        Set-LapinouLight $lightOllama "OLLAMA : VERIFICATION" "NEUTRAL"
    }

    if($context -eq 'Web'){
        Set-LapinouLight $lightReload "AUTODEBUG : PAUSE WEB" "NEUTRAL"
    } elseif ($lines -contains "Hot reload automatique : True") {
        Set-LapinouLight $lightReload "AUTODEBUG ON" "OK"
    } elseif ($lines -contains "Hot reload automatique : False") {
        Set-LapinouLight $lightReload "AUTODEBUG OFF" "OFF"
    } else {
        Set-LapinouLight $lightReload "AUTODEBUG ?" "UNKNOWN"
    }

    if (Test-Path -LiteralPath $script:watchLog) {
        Set-LapinouLight $lightJournal "JOURNAL OK" "OK"
    } elseif ($c) {
        Set-LapinouLight $lightJournal "PAS DE JOURNAL" "OFF"
    } else {
        Set-LapinouLight $lightJournal "JOURNAL ?" "UNKNOWN"
    }
    $start.Enabled=($state -eq 'ARRETE' -and $null -ne $c)
    $start.Text=if($engine.Count){'En marche'}elseif($script:engineUnknown){'Indisponible'}else{[regex]::Unescape('D\u00e9marrer')}
    $restartButton.Enabled=$stopButton.Enabled=($state -eq 'ACTIF')
    $startMenuItem.Enabled=$start.Enabled
    Write-LapinouDiagnostic $script:lapinouDiagnosticRaw
    Update-LapinouOverview $issues $context
}

$start = New-Object Windows.Forms.Button
function Start-LapinouEngineManually {
    $script:watchEngine = $true
    $engineWatchItem.Checked = $true
    $script:engineMisses = 0
    Reset-LapinouDelay 'engine'
    Start-ManagedEngine
    Refresh-Status
    if($script:engineUnknown -or (!$script:engineProcess -and $lightEngine.Text -ne 'MOTEUR ACTIF')){
        [void][Windows.Forms.MessageBox]::Show('Lancement non confirme. Consulte le journal de surveillance.','Lapinou')
    }
}
$start.Add_Click({Start-LapinouEngineManually})
$form.Controls.Add($start)

$refresh = New-Object Windows.Forms.Button
$refresh.Add_Click({ Refresh-Status })
$form.Controls.Add($refresh)

$script:lapinouQuit = $false

function Show-Lapinou {
    $form.Opacity=1
    $form.ShowInTaskbar=$true
    $form.Show()
    $form.WindowState = 'Normal'
    $form.Activate()
}

function Open-LapinouJournal {
    if(!(Test-Path -LiteralPath $script:watchLog)){Write-LapinouWatchLog 'Journal initialise.'}
    Start-Process notepad.exe -ArgumentList ('"'+$script:watchLog+'"')
}
$journal = New-Object Windows.Forms.Button
$journal.Add_Click({ Open-LapinouJournal })
$form.Controls.Add($journal)

$reduce = New-Object Windows.Forms.Button
$reduce.Add_Click({ $form.Hide() })
$form.Controls.Add($reduce)

$tray = New-Object Windows.Forms.NotifyIcon
$tray.Icon = [Drawing.SystemIcons]::Application
$tray.Text = "Lapinou V4.10 - CMR47"
$tray.Visible = !$env:LAPINOU_TEST_ID

$menu = New-Object Windows.Forms.ContextMenuStrip

$openItem = $menu.Items.Add("Ouvrir Lapinou")
$openItem.Add_Click({ Show-Lapinou })

$logItem = $menu.Items.Add("Journal")
$logItem.Add_Click({ Open-LapinouJournal })

$quitItem = $menu.Items.Add("Quitter interface")
$quitItem.Add_Click({
    if(!$Smoke){[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'pause-session.txt'),[string]([Security.Principal.WindowsIdentity]::GetCurrent().Groups | Where-Object {$_.Value -like 'S-1-5-5-*'} | Select-Object -First 1 -ExpandProperty Value))}
    $script:lapinouQuit = $true
    $form.Close()
})

$tray.ContextMenuStrip = $menu
$tray.Add_DoubleClick({ Show-Lapinou })

$form.Add_FormClosing({
    param($sender,$eventArgs)

    if (!$script:lapinouQuit -and
        $eventArgs.CloseReason -eq 'UserClosing') {
        $eventArgs.Cancel = $true
        $form.Hide()
    }
})

function Stop-LapinouEngine {
    $engines = @(Get-Engine)
    if($script:engineUnknown){throw 'Inventaire indisponible.'}
    foreach ($engine in $engines) {
        $children = @(Get-CimInstance Win32_Process |
            Where-Object {
                $_.ParentProcessId -eq $engine.ProcessId
            })

        if ($children.Count -gt 0) {
            [void][Windows.Forms.MessageBox]::Show(
                "Le moteur a des processus enfants actifs. Arret refuse par securite.",
                "Lapinou"
            )
            return $false
        }
    }

    foreach ($engine in $engines) {
        Stop-Process -Id $engine.ProcessId -ErrorAction Stop
        Wait-Process -Id $engine.ProcessId -Timeout 10 -ErrorAction SilentlyContinue
    }

    return (@(Get-Engine).Count -eq 0)
}

$stopButton = New-Object Windows.Forms.Button
$stopButton.Add_Click({
    try {
        $result = Stop-LapinouEngine
        if ($result) {
            $script:watchEngine = $false
            $engineWatchItem.Checked = $false
            $script:engineMisses = 0
            Write-LapinouWatchLog 'Moteur : arret manuel, surveillance suspendue.'
        }
        Refresh-Status
    } catch {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message)
    }
})
$form.Controls.Add($stopButton)

$restartButton = New-Object Windows.Forms.Button
$restartButton.Add_Click({
    try {
        if (Stop-LapinouEngine) {
            Start-LapinouEngineManually
        }
        Refresh-Status
    } catch {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message)
    }
})
$form.Controls.Add($restartButton)

$lightEngine = New-LapinouLight "Moteur"
$lightOllama = New-LapinouLight "Ollama"
$lightReload = New-LapinouLight "AutoDebug"
$lightJournal = New-LapinouLight "Journal"

$lightUsb = New-LapinouLight "ADB"

$lightFlutter = New-LapinouLight "Flutter"

function Update-LapinouDevices {
    try {
        $adb = Get-Process adb -ErrorAction SilentlyContinue |
            Select-Object -First 1 -ExpandProperty Path

        if (!$adb) {
            $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
        }

        if (Test-Path -LiteralPath $adb) {
            $info = New-Object Diagnostics.ProcessStartInfo
            $info.FileName = $adb
            $info.Arguments = "devices -l"
            $info.UseShellExecute = $false
            $info.CreateNoWindow = $true
            $info.RedirectStandardOutput = $true

            $probe = [Diagnostics.Process]::Start($info)

            try {
                if ($probe.WaitForExit(2000)) {
                    $devices = $probe.StandardOutput.ReadToEnd()

                    if ($devices -match '(?m)^\S+\s+device\b') {
                        Set-LapinouLight $lightUsb "ADB CONNECTE" "OK"
                    } elseif ($devices -match '\bunauthorized\b') {
                        Set-LapinouLight $lightUsb "ADB NON AUTORISE" "UNKNOWN"
                    } elseif ($devices -match '\boffline\b') {
                        Set-LapinouLight $lightUsb "ADB HORS LIGNE" "UNKNOWN"
                    } elseif ($probe.ExitCode -ne 0) {
                        Set-LapinouLight $lightUsb "ERREUR ADB" "UNKNOWN"
                    } else {
                        Set-LapinouLight $lightUsb "ADB DECONNECTE" "UNKNOWN"
                    }
                } else {
                    $probe.Kill()
                    Set-LapinouLight $lightUsb "ADB SANS REPONSE" "UNKNOWN"
                }
            } finally {
                $probe.Dispose()
            }
        } else {
            Set-LapinouLight $lightUsb "ADB INTROUVABLE" "OFF"
        }
    } catch {
        Set-LapinouLight $lightUsb "ETAT ADB INCONNU" "UNKNOWN"
    }

    try {
        $flutter = @(Get-CimInstance Win32_Process |
            Where-Object {
                $_.Name -match '^dart(aotruntime)?\.exe$' -and
                $_.CommandLine -match 'flutter_tools' -and
                $_.CommandLine -match '\b(run|attach)\b'
            })

        if ($flutter.Count -gt 0) {
            Set-LapinouLight $lightFlutter "FLUTTER ACTIF - A VERIFIER" "UNKNOWN"
        } else {
            Set-LapinouLight $lightFlutter "FLUTTER ARRETE" "UNKNOWN"
        }
    } catch {
        Set-LapinouLight $lightFlutter "FLUTTER INCONNU" "UNKNOWN"
    }
}

$script:gitLastCheck = [datetime]::MinValue
$script:gitSummary = @("Git : verification en cours")

function Get-Cmr47GitStatus {

    # LapinouCadenceGit44
    if (((Get-Date) - $script:gitLastCheck).TotalSeconds -lt 300) {
        return $script:gitSummary
    }

    $script:gitLastCheck = Get-Date

    try {
        if(!(Test-Path -LiteralPath "$project\.git")){throw "Depot CMR47 absent."}
        $git=(Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $prefix='--no-optional-locks -C "'+$project+'" '
        $branch = Invoke-LapinouTool $git ($prefix+'branch --show-current')
        $localCommit = Invoke-LapinouTool $git ($prefix+'rev-parse --short HEAD')
        $remoteCommit = Invoke-LapinouTool $git ($prefix+'rev-parse --short origin/main')

        $localVersion = Get-Content "$project\pubspec.yaml" |
            Where-Object { $_ -match '^version:' } |
            Select-Object -First 1

        $remoteVersion = Invoke-LapinouTool $git ($prefix+'show origin/main:pubspec.yaml') |
            Where-Object { $_ -match '^version:' } |
            Select-Object -First 1

        $changes = @(Invoke-LapinouTool $git ($prefix+'status --porcelain'))
        $counts = Invoke-LapinouTool $git ($prefix+'rev-list --left-right --count HEAD...origin/main')

        $parts = $counts.Trim() -split '\s+'
        $ahead = [int]$parts[0]
        $behind = [int]$parts[1]

        if ($changes.Count -gt 0) {
            $sync = "MODIFICATIONS LOCALES"
        } elseif ($branch -ne "main") {
            $sync = "BRANCHE DIFFERENTE DE MAIN"
        } elseif ($behind -gt 0 -or $ahead -gt 0) {
            $sync = "SYNCHRONISATION NECESSAIRE"
        } else {
            $sync = "A JOUR SELON DERNIER FETCH"
        }

        $script:gitSummary = @(
            "========== CMR47 / GITHUB =========="
            "Local  : $localVersion ($localCommit)"
            "GitHub : $remoteVersion ($remoteCommit)"
            "Branche : $branch"
            "Retard : $behind | Avance : $ahead"
            "Modifications locales : $($changes.Count)"
            "Etat : $sync"
            "===================================="
            ""
        )
    } catch {
        $script:gitSummary = @(
            "Git : VERIFICATION IMPOSSIBLE"
            $_.Exception.Message
        )
    }

    return $script:gitSummary
}

function Enable-LapinouAutoDebug {
    $c = Get-Content $config -Raw | ConvertFrom-Json

    if (!$c.PSObject.Properties['AutoDebug']) {
        throw "Option AutoDebug introuvable."
    }

    if ($c.AutoDebug -eq $true) {
        [void][Windows.Forms.MessageBox]::Show(
            "AutoDebug est deja active."
        )
        return
    }

    $c.AutoDebug = $true

    $backup = "$config.backup-$(Get-Date -Format yyyyMMdd-HHmmssfff)"
    $temp = "$config.$([guid]::NewGuid()).tmp"

    try {
        $json = $c | ConvertTo-Json -Depth 100

        [IO.File]::WriteAllText(
            $temp,
            $json,
            [System.Text.UTF8Encoding]::new($false)
        )

        $null = Get-Content $temp -Raw | ConvertFrom-Json

        [IO.File]::Replace($temp,$config,$backup)
    } finally {
        if (Test-Path -LiteralPath $temp) {
            Remove-Item -LiteralPath $temp
        }
    }

    [void][Windows.Forms.MessageBox]::Show(
        "AutoDebug reactive. Connexion Flutter a verifier."
    )

    Refresh-Status
}

function Start-LapinouADB {
    $adb = Get-Process adb -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty Path

    if (!$adb) {
        $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
    }

    if (!(Test-Path -LiteralPath $adb)) {
        throw "ADB introuvable. Verifier Android SDK."
    }

    (Start-LapinouChild $adb 'start-server').Dispose()

    [void][Windows.Forms.MessageBox]::Show(
        "Demarrage ADB demande. Verifier ensuite le voyant USB."
    )

    Refresh-Status
}

$repairButton = New-Object Windows.Forms.Button
$form.Controls.Add($repairButton)

$repairMenu = New-Object Windows.Forms.ContextMenuStrip

$startMenuItem = $repairMenu.Items.Add("Demarrer le moteur local")
$startMenuItem.Add_Click({
    $start.PerformClick()
})

$item = $repairMenu.Items.Add("Reactiver AutoDebug")
$item.Add_Click({
    try {
        Enable-LapinouAutoDebug
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$item = $repairMenu.Items.Add("Demarrer le serveur ADB")
$item.Add_Click({
    try {
        Start-LapinouADB
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$item = $repairMenu.Items.Add("Gestionnaire de peripheriques")
$item.Add_Click({
    Start-Process devmgmt.msc
})

$item = $repairMenu.Items.Add("Ouvrir le depot CMR47")
$item.Add_Click({
    Invoke-Item -LiteralPath $project
})

$item = $repairMenu.Items.Add("Ouvrir les journaux")
$item.Add_Click({
    try {
        $settings = Get-Content $config -Raw | ConvertFrom-Json
        Invoke-Item -LiteralPath $settings.StateRoot
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$repairButton.Add_Click({
    $repairMenu.Show(
        $repairButton,
        [Drawing.Point]::new(0,$repairButton.Height)
    )
})

function Start-LapinouCommand {
    param([string]$action)

    $runner = "$env:LOCALAPPDATA\Lapinou\Lapinou-Commandes.ps1"

    try {
        if (!(Test-Path -LiteralPath $runner)) {
            throw "Centre de commandes introuvable."
        }

        $arguments = '-NoLogo -NoProfile -NoExit -ExecutionPolicy Bypass -File "{0}" -Action "{1}"' -f $runner,$action

        Start-Process powershell.exe `
            -ArgumentList $arguments `
            -WindowStyle Normal
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
}

$buildButton = New-Object Windows.Forms.Button

$form.Controls.Add($buildButton)

$buildMenu = New-Object Windows.Forms.ContextMenuStrip

$item = $buildMenu.Items.Add("Compiler APK")
$item.Add_Click({
    Start-LapinouCommand "APK"
})

$item = $buildMenu.Items.Add("Publier le portail CMR47")
$item.Add_Click({
    Start-LapinouCommand "PORTAIL"
})

$item = $buildMenu.Items.Add("Publier APK officielle")
$item.Add_Click({
    Start-LapinouCommand "OFFICIEL"
})

$null = $buildMenu.Items.Add("-")

$item = $buildMenu.Items.Add("Consulter le journal")
$item.Add_Click({
    Open-LapinouJournal
})

$buildButton.Add_Click({
    $buildMenu.Show(
        $buildButton,
        [Drawing.Point]::new(0,$buildButton.Height)
    )
})

$projectsButton = New-Object Windows.Forms.Button

# LapinouProjectsLaunch452
$projectsButton.Add_Click({
    $base=Join-Path $env:LOCALAPPDATA 'Lapinou'
    $manager=Join-Path $base 'Lapinou-Projets.ps1'
    $launchLog=$script:watchLog
    try{
        if(!(Test-Path -LiteralPath $manager -PathType Leaf)){throw 'Gestionnaire de projets introuvable.'}
        $options=if($Smoke){'-Smoke'}else{''}
        $child=Start-LapinouScript $manager $options
        if($Smoke){$script:projectsProbe=$child}else{$child.Dispose()}
    }catch{
        $message=$_.Exception.Message
        Write-LapinouWatchLog ('Mes projets : '+$message)
        [void][Windows.Forms.MessageBox]::Show(($message+[Environment]::NewLine+'Journal : '+$launchLog),'Lapinou - Mes projets')
    }
})

$form.Controls.Add($projectsButton)

$updateButton = New-Object Windows.Forms.Button

$updateMenu = New-Object Windows.Forms.ContextMenuStrip

$item = $updateMenu.Items.Add("Centre de mises a jour")

$item.Add_Click({
    try{(Start-LapinouScript "$PSScriptRoot\Lapinou-MiseAJour.ps1").Dispose()}
    catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message)}
})

$item = $updateMenu.Items.Add("Ouvrir les sauvegardes")

$item.Add_Click({
    $path = "$env:LOCALAPPDATA\Lapinou\Sauvegardes"

    New-Item -ItemType Directory -Path $path -Force |
        Out-Null

    Invoke-Item -LiteralPath $path
})

$item = $updateMenu.Items.Add("Ouvrir le dossier Lapinou")

$item.Add_Click({
    Invoke-Item "$env:LOCALAPPDATA\Lapinou"
})

$updateButton.Add_Click({
    $updateMenu.Show(
        $updateButton,
        [Drawing.Point]::new(0,$updateButton.Height)
    )
})

$form.Controls.Add($updateButton)

# V2.7 : surveillance locale, aucune action Git ni publication.
$script:watchEngine = $true
$script:watchAdb = $true
$script:watchOllama = $false
$script:engineMisses = 0
$script:adbRepair = $null
$script:watchLog = Join-Path $env:LOCALAPPDATA 'Lapinou\surveillance.log'

function Invoke-LapinouWatch {
    if($lightEngine.Text -eq 'MOTEUR ACTIF'){
        $script:engineMisses=0
        if(!$script:engineProcess -or (!$script:engineProcess.HasExited -and ((Get-Date)-$script:engineProcess.StartTime).TotalSeconds -ge 120)){Reset-LapinouDelay 'engine'}
    } elseif($script:watchEngine -and $lightEngine.Text -eq 'MOTEUR ARRETE'){
        $script:engineMisses++
        if($script:engineMisses -ge 2){Start-ManagedEngine}
    }
    if($lightUsb.Text -eq 'ADB CONNECTE'){Reset-LapinouDelay 'adb'}
    if($script:lapinouAiApi -eq 'joignable'){Reset-LapinouDelay 'ollama'}

    # Ne pas interrompre une session Flutter active ou inconnue.
    # Ne jamais tuer le serveur ADB ou contourner une autorisation USB.
    if ((Get-LapinouContext) -eq 'Android' -and $script:watchAdb -and $lightFlutter.Text -eq 'FLUTTER ARRETE' -and
        $lightUsb.Text -in @('ADB HORS LIGNE','ADB SANS REPONSE','ERREUR ADB') -and
        (Test-LapinouDue 'adb')) {
        try {
            if ($script:adbRepair -and !$script:adbRepair.HasExited) { return }
            if ($script:adbRepair) {
                $script:adbRepair.Dispose()
                $script:adbRepair = $null
            }
            Set-LapinouDelay 'adb' 60
            $adb = Get-Process adb -ErrorAction SilentlyContinue |
                Select-Object -First 1 -ExpandProperty Path
            if (!$adb) { $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" }
            if (Test-Path -LiteralPath $adb) {
                $argsAdb = if ($lightUsb.Text -eq 'ADB HORS LIGNE') {
                    'reconnect offline'
                } else { 'start-server' }
                $script:adbRepair=Start-LapinouChild $adb $argsAdb
                Write-LapinouWatchLog "ADB : $argsAdb"
            }
        } catch {
            Write-LapinouWatchLog ("ADB : " + $_.Exception.Message)
        }
    }

    if ($script:watchOllama -and $script:lapinouAiApi -eq 'indisponible' -and
        (Test-LapinouDue 'ollama') -and !(Test-Path -LiteralPath "$PSScriptRoot\Garde\Lapinou.lock")) {
        Set-LapinouDelay 'ollama' 120
        try {
            $exe = Get-Command ollama.exe -CommandType Application -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if (!$exe) { throw 'ollama.exe introuvable dans PATH.' }
            if (!(Get-Process ollama -ErrorAction SilentlyContinue)) {
                (Start-LapinouChild $exe.Source 'serve').Dispose()
                Write-LapinouWatchLog 'Ollama : demarrage demande.'
            }
        } catch {
            Write-LapinouWatchLog ("Ollama : " + $_.Exception.Message)
        }
    }
}

$null = $repairMenu.Items.Add('-')
$engineWatchItem = $repairMenu.Items.Add('Surveillance moteur automatique')
$engineWatchItem.CheckOnClick = $true
$engineWatchItem.Checked = $script:watchEngine
$engineWatchItem.Add_Click({
    $script:watchEngine = $engineWatchItem.Checked
    $script:engineMisses = 0
    Write-LapinouWatchLog "Surveillance moteur : $script:watchEngine"
})
$adbWatchItem = $repairMenu.Items.Add('Reparation ADB automatique')
$adbWatchItem.CheckOnClick = $true
$adbWatchItem.Checked = $script:watchAdb
$adbWatchItem.Add_Click({
    $script:watchAdb = $adbWatchItem.Checked
    Write-LapinouWatchLog "Surveillance ADB : $script:watchAdb"
})
$ollamaWatchItem = $repairMenu.Items.Add('Relancer Ollama automatiquement (session)')
$ollamaWatchItem.CheckOnClick = $true
$ollamaWatchItem.Checked = $false
$ollamaWatchItem.Add_Click({
    $script:watchOllama = $ollamaWatchItem.Checked
    Write-LapinouWatchLog "Surveillance Ollama : $script:watchOllama"
})
$watchLogItem = $repairMenu.Items.Add('Journal de surveillance')
$watchLogItem.Add_Click({
    if (!(Test-Path -LiteralPath $script:watchLog)) {
        Write-LapinouWatchLog 'Journal initialise.'
    }
    Start-Process notepad.exe -ArgumentList ('"' + $script:watchLog + '"')
})
Write-LapinouWatchLog 'Interface V4.10 lancee.'

$flutterButton = New-Object Windows.Forms.Button
$flutterButton.Add_Click({
    try {
        $panelPath = Join-Path $env:LOCALAPPDATA 'Lapinou\Lapinou-Flutter.ps1'
        if (!(Test-Path -LiteralPath $panelPath)) { throw 'Panneau Flutter introuvable.' }
        (Start-LapinouScript $panelPath).Dispose()
    } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message) }
})
$form.Controls.Add($flutterButton)

# V4.10 : tableau de surveillance independant du gestionnaire de projets existant.
. "$PSScriptRoot\Lapinou-Surveillance.ps1"
# Signal interprocessus : une seconde invocation demande a la premiere de se montrer.
$updateCloseEvent=[Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::AutoReset,(Get-LapinouObjectName 'LapinouCloseForUpdate31'))
. "$PSScriptRoot\Lapinou-Ollama.ps1"
Initialize-LapinouTheme
$script:desk.RunnerStart.Add_Click({Start-LapinouRunner})
$script:desk.RunnerJobs.Add_Click({
    try {
        $cfg=Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
        $registration=Get-Content -LiteralPath (Join-Path $cfg.RunnerRoot '.runner') -Raw | ConvertFrom-Json
        if($registration.gitHubUrl -notmatch '^https://github\.com/([a-z0-9_.-]+/Cmr47)/?$'){throw 'Depot CMR47 non reconnu.'}
        $url='https://github.com/'+$Matches[1]+'/actions'
        Start-Process -FilePath $url
    }catch{[void][Windows.Forms.MessageBox]::Show('Impossible d ouvrir le suivi GitHub. Verifie la configuration CMR47.','Lapinou')}
})
$runnerTimer=[Windows.Forms.Timer]::new()
$runnerTimer.Interval=5000
$runnerTimer.Add_Tick({Update-LapinouRunner})
if(!$env:LAPINOU_TEST_ID){$runnerTimer.Start()}
$form.Add_Disposed({
    $runnerTimer.Stop()
    $runnerTimer.Dispose()
    if($script:runnerLaunch){$script:runnerLaunch.Dispose()}
})
$form.ResumeLayout($true)
# LapinouBackgroundUpdates40
$script:lapinouUpdateWorker=$null
$script:lapinouUpdateAsync=$null
$script:lapinouUpdateNotice=$null
$script:lapinouUpdateNotified=''
$script:lapinouUpdateNext=[DateTime]::UtcNow.AddSeconds(10)
$script:lapinouUpdateTimer=New-Object Windows.Forms.Timer
$script:lapinouUpdateTimer.Interval=5000
$script:lapinouUpdateTimer.Add_Tick({
    try {
        if($script:lapinouUpdateWorker){
            if(!$script:lapinouUpdateAsync.IsCompleted){return}
            try {
                $results=@($script:lapinouUpdateWorker.EndInvoke($script:lapinouUpdateAsync))
                if($script:lapinouUpdateWorker.Streams.Error.Count){throw 'Recherche GitHub non aboutie.'}
                Reset-LapinouDelay 'github'
                $script:lapinouUpdateNext=[DateTime]::UtcNow.AddMinutes(5)
                if($results.Count -eq 1 -and $results[0] -and $script:lapinouUpdateNotified -ne [string]$results[0].Version){
                    $item=$results[0]
                    $base=Join-Path $env:LOCALAPPDATA 'Lapinou'
                    if(Test-Path -LiteralPath (Join-Path $base 'update-silent.flag')){return}
                    $busy=$false
                    $m=[Threading.Mutex]::new($false,'Local\LapinouUpdater')
                    try {
                        try {$owned=$m.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true}
                        if($owned){$m.ReleaseMutex()}else{$busy=$true}
                    }finally{$m.Dispose()}
                    if(!$busy){
                        $base=Join-Path $env:LOCALAPPDATA 'Lapinou'
                        $up=Join-Path $base 'Lapinou-MiseAJour.ps1'
                        $psi=New-Object Diagnostics.ProcessStartInfo
                        $psi.FileName=Join-Path $PSHOME 'powershell.exe'
                        $psi.Arguments='-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -AutoFile "{1}" -AutoHash "{2}"' -f $up,$item.Path,$item.Hash
                        $psi.UseShellExecute=$false
                        $psi.CreateNoWindow=$true
                        $child=[Diagnostics.Process]::Start($psi)
                        if(!$child){throw 'Centre de mises a jour non demarre.'}
                        $child.Dispose()
                        $script:lapinouUpdateNotified=[string]$item.Version
                    }
                }
            } finally {
                $script:lapinouUpdateWorker.Dispose()
                $script:lapinouUpdateWorker=$null
                $script:lapinouUpdateAsync=$null
            }
            return
        }
        if([DateTime]::UtcNow -lt $script:lapinouUpdateNext){return}
        $script:lapinouUpdateWorker=[PowerShell]::Create()
        $null=$script:lapinouUpdateWorker.AddScript(({
            param([string]$offered)
            $ErrorActionPreference='Stop'
            $base=Join-Path $env:LOCALAPPDATA 'Lapinou'
            $statusDir=Join-Path $base 'MisesAJour'
            $null=New-Item -ItemType Directory -Force -Path $statusDir
            function Set-UpdateStatus([string]$message){
                [IO.File]::WriteAllText((Join-Path $statusDir 'verification-etat.txt'),((Get-Date -Format 'dd/MM/yyyy HH:mm:ss')+' | '+$message),[Text.Encoding]::UTF8)
            }
            Set-UpdateStatus 'Recherche GitHub en cours...'
            $slug='Nanos47300/Lapinou'

            $localCode=[IO.File]::ReadAllText((Join-Path $base 'Lapinou-Interface.ps1'))
            if($localCode -notmatch '(?m)\$form\.Text\s*=\s*["'']Lapinou V(\d+\.\d+(?:\.\d+){0,2})\b'){throw 'Version locale inconnue.'}
            $local=[version]$Matches[1]
            [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $release=Invoke-RestMethod -Uri ('https://api.github.com/repos/'+$slug+'/releases/latest') -Headers @{'User-Agent'='Lapinou-4.0';'Accept'='application/vnd.github+json'} -TimeoutSec 15
            if([string]$release.tag_name -notmatch '^v?(\d+\.\d+(?:\.\d+){0,2})$'){throw 'Version distante invalide.'}
            $remoteName=$Matches[1]
            if([version]$remoteName -le $local){Set-UpdateStatus ('A jour - V'+$local);return}
            $assetName='Lapinou-V'+$remoteName+'-Installation.ps1'
            $assets=@($release.assets | Where-Object {$_.name -eq $assetName})
            if($assets.Count -ne 1){throw 'Installateur absent ou ambigu.'}
            $asset=$assets[0];$url=[uri]$asset.browser_download_url
            $expectedPath='/'+$slug+'/releases/download/'+[string]$release.tag_name+'/'+$assetName
            if($url.Scheme -ne 'https' -or $url.Host -ne 'github.com' -or !$url.IsDefaultPort -or $url.AbsolutePath -cne $expectedPath){throw 'URL installateur inattendue.'}
            if($asset.size -le 0 -or $asset.size -gt 20971520){throw 'Taille installateur inattendue.'}
            if([string]$asset.digest -notmatch '^sha256:([a-fA-F0-9]{64})$'){throw 'SHA256 absent : utiliser le centre manuellement.'}
            $hash=$Matches[1]
            $dir=Join-Path $base 'MisesAJour'
            $null=New-Item -ItemType Directory -Force -Path $dir
            $target=Join-Path $dir ('auto-'+$hash.Substring(0,12)+'-'+$assetName)
            if(!(Test-Path -LiteralPath $target -PathType Leaf) -or (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $hash){
                Set-UpdateStatus ('Telechargement V'+$remoteName+' en cours...')
                $temp=Join-Path $dir ([guid]::NewGuid().ToString('N')+'.part')
                try{
                    Invoke-WebRequest -UseBasicParsing -Uri $url.AbsoluteUri -OutFile $temp -TimeoutSec 60
                    if((Get-Item -LiteralPath $temp).Length -ne $asset.size -or (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $hash){throw 'Telechargement non conforme.'}
                    Move-Item -LiteralPath $temp -Destination $target -Force
                }finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Force}}
            }
            $tokens=$null;$errors=$null
            $null=[System.Management.Automation.Language.Parser]::ParseFile($target,[ref]$tokens,[ref]$errors)
            if($errors.Count){throw 'Syntaxe installateur invalide.'}
            Set-UpdateStatus ('V'+$remoteName+' telechargee et verifiee - disponible dans le centre de mises a jour.')
            [pscustomobject]@{Version=$remoteName;Path=$target;Hash=$hash}
        }).ToString()).AddArgument($script:lapinouUpdateNotified)
        $script:lapinouUpdateAsync=$script:lapinouUpdateWorker.BeginInvoke()
    } catch {
        if($script:lapinouUpdateWorker){$script:lapinouUpdateWorker.Dispose();$script:lapinouUpdateWorker=$null;$script:lapinouUpdateAsync=$null}
        Set-LapinouDelay 'github' 300
        $script:lapinouUpdateNext=$script:retryByService.github.Next
        try {
            $logDir=Join-Path $env:LOCALAPPDATA 'Lapinou\MisesAJour'
            $null=New-Item -ItemType Directory -Force -Path $logDir
            Add-Content -LiteralPath (Join-Path $logDir 'verification.log') -Value ((Get-Date -Format s)+' '+$_.Exception.Message)
            [IO.File]::WriteAllText((Join-Path $logDir 'verification-etat.txt'),((Get-Date -Format 'dd/MM/yyyy HH:mm:ss')+' | Erreur : '+$_.Exception.Message),[Text.Encoding]::UTF8)
        } catch {}
    }
})
$form.Add_Disposed({
    $script:lapinouUpdateTimer.Stop()
    $script:lapinouUpdateTimer.Dispose()
    if($script:lapinouUpdateNotice){$script:lapinouUpdateNotice.Visible=$false;$script:lapinouUpdateNotice.Dispose();$script:lapinouUpdateNotice=$null}
    if($script:lapinouUpdateWorker){$script:lapinouUpdateWorker.Dispose();$script:lapinouUpdateWorker=$null}
})
$script:lapinouUpdateTimer.Start()
$activationTimer=New-Object Windows.Forms.Timer
$activationTimer.Interval=300
$activationTimer.Add_Tick({
    if($updateCloseEvent.WaitOne(0)){
        $script:lapinouQuit=$true
        $form.Close()
        return
    }
    if($activationEvent.WaitOne(0)){
        Show-Lapinou
        $form.BringToFront()
        $form.Activate()
    }
})
$activationTimer.Start()

$timer = New-Object Windows.Forms.Timer
$timer.Interval = $script:lapinouCadence.Diagnostic * 1000
$script:lapinouDiagnosticTimer = $timer
$timer.Add_Tick({
    try {
        Refresh-Status
        Invoke-LapinouWatch
    } catch {
        Write-LapinouWatchLog ("Surveillance : " + $_.Exception.Message)
    }
})
$timer.Start()

$form.Add_Shown({
    if($Smoke){
        $previousTheme=$script:desk.Mode
        if($script:desk.ThemeMenu.Items.Count -lt 7){throw 'Themes manquants'}
        foreach($item in $script:desk.ThemeMenu.Items){
            $item.PerformClick()
            if($script:desk.Mode -ne $item.Text -or (Read-LapinouTheme) -ne $item.Text){throw 'Theme non applique'}
            $testWindow=[Windows.Forms.Form]::new()
            try {
                $testInput=[Windows.Forms.TextBox]::new()
                $testWindow.Controls.Add($testInput)
                Apply-LapinouWindowTheme $testWindow
                $p=Get-LapinouPalette $item.Text
                if($testWindow.BackColor -ne $p.Base -or $testInput.BackColor -ne $p.Panel){throw 'Theme secondaire'}
            }finally{$testWindow.Dispose()}
        }
        Set-LapinouThemePreference $previousTheme
        Set-DeskMode $previousTheme
        $script:desk.Full.PerformClick()
        if(!$status.Visible -or $script:desk.Summary.Visible -or $status.Text -notmatch 'DIAGNOSTIC LAPINOU'){throw 'Diagnostic'}
        $script:desk.Simple.PerformClick()
        if($status.Visible -or !$script:desk.Summary.Visible -or !$script:desk.Rows.Count){throw 'Synthese'}
        $form.Size=$form.MinimumSize
        foreach($button in $script:desk.Buttons){
            if(!$script:desk.Tips.GetToolTip($button)){throw ('Aide absente : '+$button.Text)}
            if(!$button.Visible -or !$button.Parent.ClientRectangle.Contains($button.Bounds)){throw ('Hors cadre : '+$button.Text)}
            if($button.Tag.Role -eq 'Rail' -and $form.Controls.GetChildIndex($button) -gt $form.Controls.GetChildIndex($script:desk.Rail)){throw ('Bouton masque : '+$button.Text)}
        }
        if($script:desk.RunnerStart.Enabled -or $script:desk.RunnerState -ne 'Missing'){throw 'Service actif en profil isole'}
        if($script:desk.RunnerStatus.Bounds.IntersectsWith($script:desk.RunnerStart.Bounds) -or
           $script:desk.Report.Bounds.IntersectsWith($script:desk.RunnerStart.Bounds)){throw 'Chevauchement du service GitHub'}
        $projectsButton.PerformClick()
        if(!$script:projectsProbe -or !$script:projectsProbe.WaitForExit(15000) -or $script:projectsProbe.ExitCode -ne 0){throw 'Mes projets en echec'}
        $contextButton.PerformClick()
        if((Get-LapinouContext) -ne 'Android'){throw 'Android'}
        $contextButton.PerformClick()
        if((Get-LapinouContext) -ne 'Web'){throw 'Web'}
        $script:lapinouQuit=$true
        $form.Close()
        return
    }
    if($Background){$form.Hide()}
    Write-LapinouWatchLog "Interface prete."
    if($ReadyEvent){
        $signal=[Threading.EventWaitHandle]::OpenExisting($ReadyEvent)
        try{$null=$signal.Set()}finally{$signal.Dispose()}
    }
    if(!$env:LAPINOU_TEST_ID){Start-ManagedEngine}
})
if($Smoke -or $env:LAPINOU_TEST_ID){
    $form.Opacity=0
    $form.ShowInTaskbar=$false
    $timer.Stop()
    $script:lapinouAiTimer.Stop()
    $script:lapinouUpdateTimer.Stop()
}

Refresh-Status

try {
    [Windows.Forms.Application]::Run($form)
} finally {
    $activationTimer.Stop(); $activationTimer.Dispose(); $activationEvent.Dispose(); $updateCloseEvent.Dispose(); if($script:dashboard -and !$script:dashboard.IsDisposed){$script:dashboard.Close()}; $tray.Visible = $false; $tray.Dispose(); $menu.Dispose(); $timer.Dispose()
    if($script:desk.Icon){$script:desk.Icon.Dispose()}
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}){
                    $detail=switch([string]$a.phase){
                        'executing' {'Execution'}
                        'technical_failure' {'Erreur technique'}
                        'execution_returned' {'Execution rendue'}
                        default {'Etat non reconnu'}
                    }
                    $label+=' | '+$a.mission_id+' : '+$detail
                }
            } catch {}
        }
        if($age -gt 120){$label+=' (etat ancien, a verifier)'}
        return ('Passerelle : '+$label)
    } catch {return 'Passerelle : etat illisible'}
}

function Update-LapinouRunner {
    $desk=$script:desk
    $state=Get-LapinouRunnerState
    if($state -in 'Busy','Idle'){
        $script:runnerFailed=$false
        if($script:runnerLaunch){$script:runnerLaunch.Dispose();$script:runnerLaunch=$null}
    }
    $label=switch($state){
        'Busy'     {'Travail en cours'}
        'Idle'     {'En attente de travail'}
        'Starting' {'D\u00e9marrage en cours'}
        'Failed'   {'Service interrompu'}
        'Missing'  {'Non configur\u00e9'}
        'Off'      {'Service arr\u00eat\u00e9'}
        default    {'\u00c9tat inconnu'}
    }
    $desk.RunnerStatus.Text='GitHub  '+[char]0x00B7+'  '+[regex]::Unescape($label)
    $desk.RunnerStatus.ForeColor=switch($state){
        'Busy' {$desk.Palette.Accent}
        'Idle' {$desk.Palette.OK}
        default {$desk.Palette.Ink}
    }
    $desk.RunnerStart.Enabled=$state -in 'Off','Failed'
    $desk.RunnerStart.Text=if($state -eq 'Failed'){'Relancer GitHub'}else{'Lancer GitHub'}
    $desk.RunnerStatus.AccessibleName=$desk.RunnerStatus.Text
    $form.Text='Lapinou V4.10 - CMR47  |  '+$desk.RunnerStatus.Text+'  |  '+(Get-LapinouBridgeSummary)
    $tray.Text='Lapinou  |  '+$desk.RunnerStatus.Text
    $desk.RunnerState=$state
}

function Start-LapinouRunner {
    Update-LapinouRunner
    if($env:LAPINOU_TEST_ID -or !$script:desk.RunnerStart.Enabled){return}
    $script:desk.RunnerStart.Enabled=$false
    try {
        $script:runnerFailed=$false
        $script:runnerLaunch=Start-LapinouScript "$project\tool\local_runner.ps1" ('-Config "{0}"' -f $config)
        Write-LapinouWatchLog 'GitHub : lancement du service demande.'
    } catch {
        $script:runnerFailed=$true
        Write-LapinouWatchLog ('GitHub : '+$_.Exception.Message)
        [void][Windows.Forms.MessageBox]::Show("Impossible de lancer le service GitHub. Consulte le journal.",'Lapinou')
    }
    Update-LapinouRunner
}

function Refresh-Status {
    $c = $null; $logs = $null
    $engine = @(Get-Engine)
    $state=if($script:engineUnknown){"INCONNU"}elseif($engine.Count){"ACTIF"}else{"ARRETE"}
    Update-LapinouRunner
    $context = Get-LapinouContext
    $script:lapinouRenderedContext = $context
    $script:lapinouRenderedApi = $script:lapinouAiApi
    $ollama = if ($script:lapinouAiApi -eq "joignable") {
        "ACTIF"
    } elseif ($script:lapinouAiApi -eq "indisponible") {"INDISPONIBLE"} else {"VERIFICATION"}

    $lines = @(
        "Projet : CMR47"
        "Version Lapinou : 4.10"
        "Moteur Lapinou : $state"
        $script:desk.RunnerStatus.Text
        (Get-LapinouBridgeSummary)
        "Ollama : $ollama"
        "Actualisation : $(Get-Date -Format HH:mm:ss)"
        ""
    )

    try {
        $c = Get-Content $config -Raw | ConvertFrom-Json
        $lines += "Hot reload automatique : $($c.AutoDebug)"
        $logs = Get-ChildItem $c.StateRoot -Filter "console-*.log" |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1

        if ($logs) {
            $lines += ""
            $tail = @(Get-Content $logs.FullName -Tail 100)
            $lines += "Historique Android (ancien moteur) :"
            foreach($pattern in @("session\.json\s*:","applied\.json\s*:")){
                $last = $tail | Where-Object {$_ -match $pattern} | Select-Object -Last 1
                if($last){$lines += $last}
            }
            $lines += "Journal courant : bouton Journal."
        }
    } catch {
        $lines += $_.Exception.Message
    }

        $lines = @(Get-Cmr47GitStatus) + @($lines)
# LapinouSingleDiagnostic45 - no intermediate display
    if($context -eq "Android"){Update-LapinouDevices}
    else{
        Set-LapinouLight $lightUsb "ADB : NON REQUIS (WEB)" "NEUTRAL"
        Set-LapinouLight $lightFlutter "FLUTTER : NON REQUIS (WEB)" "NEUTRAL"
    }
    $contextButton.Text = "Mode "+$context
    $issues = @()

    if ($script:engineUnknown) {
        $issues += "MOTEUR : inventaire indisponible, aucune relance automatique."
    } elseif ($engine.Count -eq 0) {
        $issues += "MOTEUR : utiliser Demarrer le moteur."
    }

    if(@($engine | Where-Object {$_.CommandLine -match 'local_console\.ps1'}).Count){
        $issues += "MOTEUR : synchronisation locale active (ancienne session)."
    }
    if (!$c) {
        $issues += "CONFIG : fichier local.json inaccessible."
    } elseif ($context -eq "Android" -and $c.AutoDebug -eq $false) {
        $issues += "DEBUG : option AutoDebug desactivee."
    }

    switch ($lightUsb.Text) {
        "ADB DECONNECTE" {
            $issues += "USB : brancher le telephone et verifier le cable."
        }
        "ADB NON AUTORISE" {
            $issues += "USB : deverrouiller le telephone et autoriser le debogage."
        }
        "ADB INTROUVABLE" {
            $issues += "ADB : verifier Android SDK / platform-tools."
        }
        "ADB HORS LIGNE" {
            $issues += "ADB : debrancher puis rebrancher le telephone."
        }
        "ADB SANS REPONSE" {
            $issues += "ADB : le service ne repond pas."
        }
        "ERREUR ADB" {
            $issues += "ADB : consulter les journaux."
        }
        "ETAT ADB INCONNU" {
            $issues += "ADB : verification impossible."
        }
    }

    if ($lightFlutter.Text -eq "FLUTTER ARRETE") {
        $issues += "FLUTTER : aucune session run ou attach detectee."
    }

    if ($lightFlutter.Text -eq "FLUTTER ACTIF - A VERIFIER") {
        $issues += "FLUTTER : session active, hot reload a confirmer."
    }

    if ($script:gitSummary -match "^Etat : MODIFICATIONS LOCALES$") {
        $issues += "GIT : sauvegarder les modifications avant synchronisation."
    }

    if ($script:gitSummary -match "SYNCHRONISATION NECESSAIRE") {
        $issues += "GIT : depot local et distant differents."
    }

    if ($script:gitSummary -match "BRANCHE DIFFERENTE") {
        $issues += "GIT : verifier la branche de travail."
    }

    if ($script:gitSummary -match "VERIFICATION IMPOSSIBLE") {
        $issues += "GIT : diagnostic du depot impossible."
    }

    if ($ollama -eq "INDISPONIBLE") {
        $issues += "OLLAMA : API locale indisponible."
    }

    if ($c -and !$logs) {
        $issues += "JOURNAL : aucun fichier trouve."
    }

    if ($issues.Count -eq 0) {
        $issues += "Aucune anomalie detectee par les controles disponibles."
    }

    $report = @(
        "========== DIAGNOSTIC LAPINOU =========="
        "Analyse : $(Get-Date -Format HH:mm:ss)"
        "Mode : $context"
        $(if($context -eq "Web"){"USB et session Flutter Android non requis pour le portail Web."}else{"USB et Flutter : surveillance Android."})
        ""
    )

    foreach ($issue in $issues) {
        $report += "- $issue"
    }

    $report += ""
    $report += "========================================"
    $report += ""

    $report += "Relance automatique : moteur=$script:watchEngine | ADB=$script:watchAdb | Ollama=$script:watchOllama"
    $report += ""
    $script:lapinouDiagnosticRaw = (@($report) + @($lines)) -join [Environment]::NewLine

    if ($engine.Count -gt 0) {
        Set-LapinouLight $lightEngine "MOTEUR ACTIF" "OK"
    } elseif($script:engineUnknown){
        Set-LapinouLight $lightEngine "MOTEUR INCONNU" "UNKNOWN"

    } else {
        Set-LapinouLight $lightEngine "MOTEUR ARRETE" "OFF"
    }

    if ($ollama -eq "ACTIF") {
        Set-LapinouLight $lightOllama "OLLAMA / IA ACTIF" "OK"
    } elseif($ollama -eq "INDISPONIBLE") {
        Set-LapinouLight $lightOllama "OLLAMA INDISPONIBLE" "OFF"
    } else {
        Set-LapinouLight $lightOllama "OLLAMA : VERIFICATION" "NEUTRAL"
    }

    if($context -eq 'Web'){
        Set-LapinouLight $lightReload "AUTODEBUG : PAUSE WEB" "NEUTRAL"
    } elseif ($lines -contains "Hot reload automatique : True") {
        Set-LapinouLight $lightReload "AUTODEBUG ON" "OK"
    } elseif ($lines -contains "Hot reload automatique : False") {
        Set-LapinouLight $lightReload "AUTODEBUG OFF" "OFF"
    } else {
        Set-LapinouLight $lightReload "AUTODEBUG ?" "UNKNOWN"
    }

    if (Test-Path -LiteralPath $script:watchLog) {
        Set-LapinouLight $lightJournal "JOURNAL OK" "OK"
    } elseif ($c) {
        Set-LapinouLight $lightJournal "PAS DE JOURNAL" "OFF"
    } else {
        Set-LapinouLight $lightJournal "JOURNAL ?" "UNKNOWN"
    }
    $start.Enabled=($state -eq 'ARRETE' -and $null -ne $c)
    $start.Text=if($engine.Count){'En marche'}elseif($script:engineUnknown){'Indisponible'}else{[regex]::Unescape('D\u00e9marrer')}
    $restartButton.Enabled=$stopButton.Enabled=($state -eq 'ACTIF')
    $startMenuItem.Enabled=$start.Enabled
    Write-LapinouDiagnostic $script:lapinouDiagnosticRaw
    Update-LapinouOverview $issues $context
}

$start = New-Object Windows.Forms.Button
function Start-LapinouEngineManually {
    $script:watchEngine = $true
    $engineWatchItem.Checked = $true
    $script:engineMisses = 0
    Reset-LapinouDelay 'engine'
    Start-ManagedEngine
    Refresh-Status
    if($script:engineUnknown -or (!$script:engineProcess -and $lightEngine.Text -ne 'MOTEUR ACTIF')){
        [void][Windows.Forms.MessageBox]::Show('Lancement non confirme. Consulte le journal de surveillance.','Lapinou')
    }
}
$start.Add_Click({Start-LapinouEngineManually})
$form.Controls.Add($start)

$refresh = New-Object Windows.Forms.Button
$refresh.Add_Click({ Refresh-Status })
$form.Controls.Add($refresh)

$script:lapinouQuit = $false

function Show-Lapinou {
    $form.Opacity=1
    $form.ShowInTaskbar=$true
    $form.Show()
    $form.WindowState = 'Normal'
    $form.Activate()
}

function Open-LapinouJournal {
    if(!(Test-Path -LiteralPath $script:watchLog)){Write-LapinouWatchLog 'Journal initialise.'}
    Start-Process notepad.exe -ArgumentList ('"'+$script:watchLog+'"')
}
$journal = New-Object Windows.Forms.Button
$journal.Add_Click({ Open-LapinouJournal })
$form.Controls.Add($journal)

$reduce = New-Object Windows.Forms.Button
$reduce.Add_Click({ $form.Hide() })
$form.Controls.Add($reduce)

$tray = New-Object Windows.Forms.NotifyIcon
$tray.Icon = [Drawing.SystemIcons]::Application
$tray.Text = "Lapinou V4.10 - CMR47"
$tray.Visible = !$env:LAPINOU_TEST_ID

$menu = New-Object Windows.Forms.ContextMenuStrip

$openItem = $menu.Items.Add("Ouvrir Lapinou")
$openItem.Add_Click({ Show-Lapinou })

$logItem = $menu.Items.Add("Journal")
$logItem.Add_Click({ Open-LapinouJournal })

$quitItem = $menu.Items.Add("Quitter interface")
$quitItem.Add_Click({
    if(!$Smoke){[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'pause-session.txt'),[string]([Security.Principal.WindowsIdentity]::GetCurrent().Groups | Where-Object {$_.Value -like 'S-1-5-5-*'} | Select-Object -First 1 -ExpandProperty Value))}
    $script:lapinouQuit = $true
    $form.Close()
})

$tray.ContextMenuStrip = $menu
$tray.Add_DoubleClick({ Show-Lapinou })

$form.Add_FormClosing({
    param($sender,$eventArgs)

    if (!$script:lapinouQuit -and
        $eventArgs.CloseReason -eq 'UserClosing') {
        $eventArgs.Cancel = $true
        $form.Hide()
    }
})

function Stop-LapinouEngine {
    $engines = @(Get-Engine)
    if($script:engineUnknown){throw 'Inventaire indisponible.'}
    foreach ($engine in $engines) {
        $children = @(Get-CimInstance Win32_Process |
            Where-Object {
                $_.ParentProcessId -eq $engine.ProcessId
            })

        if ($children.Count -gt 0) {
            [void][Windows.Forms.MessageBox]::Show(
                "Le moteur a des processus enfants actifs. Arret refuse par securite.",
                "Lapinou"
            )
            return $false
        }
    }

    foreach ($engine in $engines) {
        Stop-Process -Id $engine.ProcessId -ErrorAction Stop
        Wait-Process -Id $engine.ProcessId -Timeout 10 -ErrorAction SilentlyContinue
    }

    return (@(Get-Engine).Count -eq 0)
}

$stopButton = New-Object Windows.Forms.Button
$stopButton.Add_Click({
    try {
        $result = Stop-LapinouEngine
        if ($result) {
            $script:watchEngine = $false
            $engineWatchItem.Checked = $false
            $script:engineMisses = 0
            Write-LapinouWatchLog 'Moteur : arret manuel, surveillance suspendue.'
        }
        Refresh-Status
    } catch {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message)
    }
})
$form.Controls.Add($stopButton)

$restartButton = New-Object Windows.Forms.Button
$restartButton.Add_Click({
    try {
        if (Stop-LapinouEngine) {
            Start-LapinouEngineManually
        }
        Refresh-Status
    } catch {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message)
    }
})
$form.Controls.Add($restartButton)

$lightEngine = New-LapinouLight "Moteur"
$lightOllama = New-LapinouLight "Ollama"
$lightReload = New-LapinouLight "AutoDebug"
$lightJournal = New-LapinouLight "Journal"

$lightUsb = New-LapinouLight "ADB"

$lightFlutter = New-LapinouLight "Flutter"

function Update-LapinouDevices {
    try {
        $adb = Get-Process adb -ErrorAction SilentlyContinue |
            Select-Object -First 1 -ExpandProperty Path

        if (!$adb) {
            $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
        }

        if (Test-Path -LiteralPath $adb) {
            $info = New-Object Diagnostics.ProcessStartInfo
            $info.FileName = $adb
            $info.Arguments = "devices -l"
            $info.UseShellExecute = $false
            $info.CreateNoWindow = $true
            $info.RedirectStandardOutput = $true

            $probe = [Diagnostics.Process]::Start($info)

            try {
                if ($probe.WaitForExit(2000)) {
                    $devices = $probe.StandardOutput.ReadToEnd()

                    if ($devices -match '(?m)^\S+\s+device\b') {
                        Set-LapinouLight $lightUsb "ADB CONNECTE" "OK"
                    } elseif ($devices -match '\bunauthorized\b') {
                        Set-LapinouLight $lightUsb "ADB NON AUTORISE" "UNKNOWN"
                    } elseif ($devices -match '\boffline\b') {
                        Set-LapinouLight $lightUsb "ADB HORS LIGNE" "UNKNOWN"
                    } elseif ($probe.ExitCode -ne 0) {
                        Set-LapinouLight $lightUsb "ERREUR ADB" "UNKNOWN"
                    } else {
                        Set-LapinouLight $lightUsb "ADB DECONNECTE" "UNKNOWN"
                    }
                } else {
                    $probe.Kill()
                    Set-LapinouLight $lightUsb "ADB SANS REPONSE" "UNKNOWN"
                }
            } finally {
                $probe.Dispose()
            }
        } else {
            Set-LapinouLight $lightUsb "ADB INTROUVABLE" "OFF"
        }
    } catch {
        Set-LapinouLight $lightUsb "ETAT ADB INCONNU" "UNKNOWN"
    }

    try {
        $flutter = @(Get-CimInstance Win32_Process |
            Where-Object {
                $_.Name -match '^dart(aotruntime)?\.exe$' -and
                $_.CommandLine -match 'flutter_tools' -and
                $_.CommandLine -match '\b(run|attach)\b'
            })

        if ($flutter.Count -gt 0) {
            Set-LapinouLight $lightFlutter "FLUTTER ACTIF - A VERIFIER" "UNKNOWN"
        } else {
            Set-LapinouLight $lightFlutter "FLUTTER ARRETE" "UNKNOWN"
        }
    } catch {
        Set-LapinouLight $lightFlutter "FLUTTER INCONNU" "UNKNOWN"
    }
}

$script:gitLastCheck = [datetime]::MinValue
$script:gitSummary = @("Git : verification en cours")

function Get-Cmr47GitStatus {

    # LapinouCadenceGit44
    if (((Get-Date) - $script:gitLastCheck).TotalSeconds -lt 300) {
        return $script:gitSummary
    }

    $script:gitLastCheck = Get-Date

    try {
        if(!(Test-Path -LiteralPath "$project\.git")){throw "Depot CMR47 absent."}
        $git=(Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $prefix='--no-optional-locks -C "'+$project+'" '
        $branch = Invoke-LapinouTool $git ($prefix+'branch --show-current')
        $localCommit = Invoke-LapinouTool $git ($prefix+'rev-parse --short HEAD')
        $remoteCommit = Invoke-LapinouTool $git ($prefix+'rev-parse --short origin/main')

        $localVersion = Get-Content "$project\pubspec.yaml" |
            Where-Object { $_ -match '^version:' } |
            Select-Object -First 1

        $remoteVersion = Invoke-LapinouTool $git ($prefix+'show origin/main:pubspec.yaml') |
            Where-Object { $_ -match '^version:' } |
            Select-Object -First 1

        $changes = @(Invoke-LapinouTool $git ($prefix+'status --porcelain'))
        $counts = Invoke-LapinouTool $git ($prefix+'rev-list --left-right --count HEAD...origin/main')

        $parts = $counts.Trim() -split '\s+'
        $ahead = [int]$parts[0]
        $behind = [int]$parts[1]

        if ($changes.Count -gt 0) {
            $sync = "MODIFICATIONS LOCALES"
        } elseif ($branch -ne "main") {
            $sync = "BRANCHE DIFFERENTE DE MAIN"
        } elseif ($behind -gt 0 -or $ahead -gt 0) {
            $sync = "SYNCHRONISATION NECESSAIRE"
        } else {
            $sync = "A JOUR SELON DERNIER FETCH"
        }

        $script:gitSummary = @(
            "========== CMR47 / GITHUB =========="
            "Local  : $localVersion ($localCommit)"
            "GitHub : $remoteVersion ($remoteCommit)"
            "Branche : $branch"
            "Retard : $behind | Avance : $ahead"
            "Modifications locales : $($changes.Count)"
            "Etat : $sync"
            "===================================="
            ""
        )
    } catch {
        $script:gitSummary = @(
            "Git : VERIFICATION IMPOSSIBLE"
            $_.Exception.Message
        )
    }

    return $script:gitSummary
}

function Enable-LapinouAutoDebug {
    $c = Get-Content $config -Raw | ConvertFrom-Json

    if (!$c.PSObject.Properties['AutoDebug']) {
        throw "Option AutoDebug introuvable."
    }

    if ($c.AutoDebug -eq $true) {
        [void][Windows.Forms.MessageBox]::Show(
            "AutoDebug est deja active."
        )
        return
    }

    $c.AutoDebug = $true

    $backup = "$config.backup-$(Get-Date -Format yyyyMMdd-HHmmssfff)"
    $temp = "$config.$([guid]::NewGuid()).tmp"

    try {
        $json = $c | ConvertTo-Json -Depth 100

        [IO.File]::WriteAllText(
            $temp,
            $json,
            [System.Text.UTF8Encoding]::new($false)
        )

        $null = Get-Content $temp -Raw | ConvertFrom-Json

        [IO.File]::Replace($temp,$config,$backup)
    } finally {
        if (Test-Path -LiteralPath $temp) {
            Remove-Item -LiteralPath $temp
        }
    }

    [void][Windows.Forms.MessageBox]::Show(
        "AutoDebug reactive. Connexion Flutter a verifier."
    )

    Refresh-Status
}

function Start-LapinouADB {
    $adb = Get-Process adb -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty Path

    if (!$adb) {
        $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
    }

    if (!(Test-Path -LiteralPath $adb)) {
        throw "ADB introuvable. Verifier Android SDK."
    }

    (Start-LapinouChild $adb 'start-server').Dispose()

    [void][Windows.Forms.MessageBox]::Show(
        "Demarrage ADB demande. Verifier ensuite le voyant USB."
    )

    Refresh-Status
}

$repairButton = New-Object Windows.Forms.Button
$form.Controls.Add($repairButton)

$repairMenu = New-Object Windows.Forms.ContextMenuStrip

$startMenuItem = $repairMenu.Items.Add("Demarrer le moteur local")
$startMenuItem.Add_Click({
    $start.PerformClick()
})

$item = $repairMenu.Items.Add("Reactiver AutoDebug")
$item.Add_Click({
    try {
        Enable-LapinouAutoDebug
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$item = $repairMenu.Items.Add("Demarrer le serveur ADB")
$item.Add_Click({
    try {
        Start-LapinouADB
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$item = $repairMenu.Items.Add("Gestionnaire de peripheriques")
$item.Add_Click({
    Start-Process devmgmt.msc
})

$item = $repairMenu.Items.Add("Ouvrir le depot CMR47")
$item.Add_Click({
    Invoke-Item -LiteralPath $project
})

$item = $repairMenu.Items.Add("Ouvrir les journaux")
$item.Add_Click({
    try {
        $settings = Get-Content $config -Raw | ConvertFrom-Json
        Invoke-Item -LiteralPath $settings.StateRoot
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$repairButton.Add_Click({
    $repairMenu.Show(
        $repairButton,
        [Drawing.Point]::new(0,$repairButton.Height)
    )
})

function Start-LapinouCommand {
    param([string]$action)

    $runner = "$env:LOCALAPPDATA\Lapinou\Lapinou-Commandes.ps1"

    try {
        if (!(Test-Path -LiteralPath $runner)) {
            throw "Centre de commandes introuvable."
        }

        $arguments = '-NoLogo -NoProfile -NoExit -ExecutionPolicy Bypass -File "{0}" -Action "{1}"' -f $runner,$action

        Start-Process powershell.exe `
            -ArgumentList $arguments `
            -WindowStyle Normal
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
}

$buildButton = New-Object Windows.Forms.Button

$form.Controls.Add($buildButton)

$buildMenu = New-Object Windows.Forms.ContextMenuStrip

$item = $buildMenu.Items.Add("Compiler APK")
$item.Add_Click({
    Start-LapinouCommand "APK"
})

$item = $buildMenu.Items.Add("Publier le portail CMR47")
$item.Add_Click({
    Start-LapinouCommand "PORTAIL"
})

$item = $buildMenu.Items.Add("Publier APK officielle")
$item.Add_Click({
    Start-LapinouCommand "OFFICIEL"
})

$null = $buildMenu.Items.Add("-")

$item = $buildMenu.Items.Add("Consulter le journal")
$item.Add_Click({
    Open-LapinouJournal
})

$buildButton.Add_Click({
    $buildMenu.Show(
        $buildButton,
        [Drawing.Point]::new(0,$buildButton.Height)
    )
})

$projectsButton = New-Object Windows.Forms.Button

# LapinouProjectsLaunch452
$projectsButton.Add_Click({
    $base=Join-Path $env:LOCALAPPDATA 'Lapinou'
    $manager=Join-Path $base 'Lapinou-Projets.ps1'
    $launchLog=$script:watchLog
    try{
        if(!(Test-Path -LiteralPath $manager -PathType Leaf)){throw 'Gestionnaire de projets introuvable.'}
        $options=if($Smoke){'-Smoke'}else{''}
        $child=Start-LapinouScript $manager $options
        if($Smoke){$script:projectsProbe=$child}else{$child.Dispose()}
    }catch{
        $message=$_.Exception.Message
        Write-LapinouWatchLog ('Mes projets : '+$message)
        [void][Windows.Forms.MessageBox]::Show(($message+[Environment]::NewLine+'Journal : '+$launchLog),'Lapinou - Mes projets')
    }
})

$form.Controls.Add($projectsButton)

$updateButton = New-Object Windows.Forms.Button

$updateMenu = New-Object Windows.Forms.ContextMenuStrip

$item = $updateMenu.Items.Add("Centre de mises a jour")

$item.Add_Click({
    try{(Start-LapinouScript "$PSScriptRoot\Lapinou-MiseAJour.ps1").Dispose()}
    catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message)}
})

$item = $updateMenu.Items.Add("Ouvrir les sauvegardes")

$item.Add_Click({
    $path = "$env:LOCALAPPDATA\Lapinou\Sauvegardes"

    New-Item -ItemType Directory -Path $path -Force |
        Out-Null

    Invoke-Item -LiteralPath $path
})

$item = $updateMenu.Items.Add("Ouvrir le dossier Lapinou")

$item.Add_Click({
    Invoke-Item "$env:LOCALAPPDATA\Lapinou"
})

$updateButton.Add_Click({
    $updateMenu.Show(
        $updateButton,
        [Drawing.Point]::new(0,$updateButton.Height)
    )
})

$form.Controls.Add($updateButton)

# V2.7 : surveillance locale, aucune action Git ni publication.
$script:watchEngine = $true
$script:watchAdb = $true
$script:watchOllama = $false
$script:engineMisses = 0
$script:adbRepair = $null
$script:watchLog = Join-Path $env:LOCALAPPDATA 'Lapinou\surveillance.log'

function Invoke-LapinouWatch {
    if($lightEngine.Text -eq 'MOTEUR ACTIF'){
        $script:engineMisses=0
        if(!$script:engineProcess -or (!$script:engineProcess.HasExited -and ((Get-Date)-$script:engineProcess.StartTime).TotalSeconds -ge 120)){Reset-LapinouDelay 'engine'}
    } elseif($script:watchEngine -and $lightEngine.Text -eq 'MOTEUR ARRETE'){
        $script:engineMisses++
        if($script:engineMisses -ge 2){Start-ManagedEngine}
    }
    if($lightUsb.Text -eq 'ADB CONNECTE'){Reset-LapinouDelay 'adb'}
    if($script:lapinouAiApi -eq 'joignable'){Reset-LapinouDelay 'ollama'}

    # Ne pas interrompre une session Flutter active ou inconnue.
    # Ne jamais tuer le serveur ADB ou contourner une autorisation USB.
    if ((Get-LapinouContext) -eq 'Android' -and $script:watchAdb -and $lightFlutter.Text -eq 'FLUTTER ARRETE' -and
        $lightUsb.Text -in @('ADB HORS LIGNE','ADB SANS REPONSE','ERREUR ADB') -and
        (Test-LapinouDue 'adb')) {
        try {
            if ($script:adbRepair -and !$script:adbRepair.HasExited) { return }
            if ($script:adbRepair) {
                $script:adbRepair.Dispose()
                $script:adbRepair = $null
            }
            Set-LapinouDelay 'adb' 60
            $adb = Get-Process adb -ErrorAction SilentlyContinue |
                Select-Object -First 1 -ExpandProperty Path
            if (!$adb) { $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" }
            if (Test-Path -LiteralPath $adb) {
                $argsAdb = if ($lightUsb.Text -eq 'ADB HORS LIGNE') {
                    'reconnect offline'
                } else { 'start-server' }
                $script:adbRepair=Start-LapinouChild $adb $argsAdb
                Write-LapinouWatchLog "ADB : $argsAdb"
            }
        } catch {
            Write-LapinouWatchLog ("ADB : " + $_.Exception.Message)
        }
    }

    if ($script:watchOllama -and $script:lapinouAiApi -eq 'indisponible' -and
        (Test-LapinouDue 'ollama') -and !(Test-Path -LiteralPath "$PSScriptRoot\Garde\Lapinou.lock")) {
        Set-LapinouDelay 'ollama' 120
        try {
            $exe = Get-Command ollama.exe -CommandType Application -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if (!$exe) { throw 'ollama.exe introuvable dans PATH.' }
            if (!(Get-Process ollama -ErrorAction SilentlyContinue)) {
                (Start-LapinouChild $exe.Source 'serve').Dispose()
                Write-LapinouWatchLog 'Ollama : demarrage demande.'
            }
        } catch {
            Write-LapinouWatchLog ("Ollama : " + $_.Exception.Message)
        }
    }
}

$null = $repairMenu.Items.Add('-')
$engineWatchItem = $repairMenu.Items.Add('Surveillance moteur automatique')
$engineWatchItem.CheckOnClick = $true
$engineWatchItem.Checked = $script:watchEngine
$engineWatchItem.Add_Click({
    $script:watchEngine = $engineWatchItem.Checked
    $script:engineMisses = 0
    Write-LapinouWatchLog "Surveillance moteur : $script:watchEngine"
})
$adbWatchItem = $repairMenu.Items.Add('Reparation ADB automatique')
$adbWatchItem.CheckOnClick = $true
$adbWatchItem.Checked = $script:watchAdb
$adbWatchItem.Add_Click({
    $script:watchAdb = $adbWatchItem.Checked
    Write-LapinouWatchLog "Surveillance ADB : $script:watchAdb"
})
$ollamaWatchItem = $repairMenu.Items.Add('Relancer Ollama automatiquement (session)')
$ollamaWatchItem.CheckOnClick = $true
$ollamaWatchItem.Checked = $false
$ollamaWatchItem.Add_Click({
    $script:watchOllama = $ollamaWatchItem.Checked
    Write-LapinouWatchLog "Surveillance Ollama : $script:watchOllama"
})
$watchLogItem = $repairMenu.Items.Add('Journal de surveillance')
$watchLogItem.Add_Click({
    if (!(Test-Path -LiteralPath $script:watchLog)) {
        Write-LapinouWatchLog 'Journal initialise.'
    }
    Start-Process notepad.exe -ArgumentList ('"' + $script:watchLog + '"')
})
Write-LapinouWatchLog 'Interface V4.10 lancee.'

$flutterButton = New-Object Windows.Forms.Button
$flutterButton.Add_Click({
    try {
        $panelPath = Join-Path $env:LOCALAPPDATA 'Lapinou\Lapinou-Flutter.ps1'
        if (!(Test-Path -LiteralPath $panelPath)) { throw 'Panneau Flutter introuvable.' }
        (Start-LapinouScript $panelPath).Dispose()
    } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message) }
})
$form.Controls.Add($flutterButton)

# V4.10 : tableau de surveillance independant du gestionnaire de projets existant.
. "$PSScriptRoot\Lapinou-Surveillance.ps1"
# Signal interprocessus : une seconde invocation demande a la premiere de se montrer.
$updateCloseEvent=[Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::AutoReset,(Get-LapinouObjectName 'LapinouCloseForUpdate31'))
. "$PSScriptRoot\Lapinou-Ollama.ps1"
Initialize-LapinouTheme
$script:desk.RunnerStart.Add_Click({Start-LapinouRunner})
$script:desk.RunnerJobs.Add_Click({
    try {
        $cfg=Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
        $registration=Get-Content -LiteralPath (Join-Path $cfg.RunnerRoot '.runner') -Raw | ConvertFrom-Json
        if($registration.gitHubUrl -notmatch '^https://github\.com/([a-z0-9_.-]+/Cmr47)/?$'){throw 'Depot CMR47 non reconnu.'}
        $url='https://github.com/'+$Matches[1]+'/actions'
        Start-Process -FilePath $url
    }catch{[void][Windows.Forms.MessageBox]::Show('Impossible d ouvrir le suivi GitHub. Verifie la configuration CMR47.','Lapinou')}
})
$runnerTimer=[Windows.Forms.Timer]::new()
$runnerTimer.Interval=5000
$runnerTimer.Add_Tick({Update-LapinouRunner})
if(!$env:LAPINOU_TEST_ID){$runnerTimer.Start()}
$form.Add_Disposed({
    $runnerTimer.Stop()
    $runnerTimer.Dispose()
    if($script:runnerLaunch){$script:runnerLaunch.Dispose()}
})
$form.ResumeLayout($true)
# LapinouBackgroundUpdates40
$script:lapinouUpdateWorker=$null
$script:lapinouUpdateAsync=$null
$script:lapinouUpdateNotice=$null
$script:lapinouUpdateNotified=''
$script:lapinouUpdateNext=[DateTime]::UtcNow.AddSeconds(10)
$script:lapinouUpdateTimer=New-Object Windows.Forms.Timer
$script:lapinouUpdateTimer.Interval=5000
$script:lapinouUpdateTimer.Add_Tick({
    try {
        if($script:lapinouUpdateWorker){
            if(!$script:lapinouUpdateAsync.IsCompleted){return}
            try {
                $results=@($script:lapinouUpdateWorker.EndInvoke($script:lapinouUpdateAsync))
                if($script:lapinouUpdateWorker.Streams.Error.Count){throw 'Recherche GitHub non aboutie.'}
                Reset-LapinouDelay 'github'
                $script:lapinouUpdateNext=[DateTime]::UtcNow.AddMinutes(5)
                if($results.Count -eq 1 -and $results[0] -and $script:lapinouUpdateNotified -ne [string]$results[0].Version){
                    $item=$results[0]
                    $base=Join-Path $env:LOCALAPPDATA 'Lapinou'
                    if(Test-Path -LiteralPath (Join-Path $base 'update-silent.flag')){return}
                    $busy=$false
                    $m=[Threading.Mutex]::new($false,'Local\LapinouUpdater')
                    try {
                        try {$owned=$m.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true}
                        if($owned){$m.ReleaseMutex()}else{$busy=$true}
                    }finally{$m.Dispose()}
                    if(!$busy){
                        $base=Join-Path $env:LOCALAPPDATA 'Lapinou'
                        $up=Join-Path $base 'Lapinou-MiseAJour.ps1'
                        $psi=New-Object Diagnostics.ProcessStartInfo
                        $psi.FileName=Join-Path $PSHOME 'powershell.exe'
                        $psi.Arguments='-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -AutoFile "{1}" -AutoHash "{2}"' -f $up,$item.Path,$item.Hash
                        $psi.UseShellExecute=$false
                        $psi.CreateNoWindow=$true
                        $child=[Diagnostics.Process]::Start($psi)
                        if(!$child){throw 'Centre de mises a jour non demarre.'}
                        $child.Dispose()
                        $script:lapinouUpdateNotified=[string]$item.Version
                    }
                }
            } finally {
                $script:lapinouUpdateWorker.Dispose()
                $script:lapinouUpdateWorker=$null
                $script:lapinouUpdateAsync=$null
            }
            return
        }
        if([DateTime]::UtcNow -lt $script:lapinouUpdateNext){return}
        $script:lapinouUpdateWorker=[PowerShell]::Create()
        $null=$script:lapinouUpdateWorker.AddScript(({
            param([string]$offered)
            $ErrorActionPreference='Stop'
            $base=Join-Path $env:LOCALAPPDATA 'Lapinou'
            $statusDir=Join-Path $base 'MisesAJour'
            $null=New-Item -ItemType Directory -Force -Path $statusDir
            function Set-UpdateStatus([string]$message){
                [IO.File]::WriteAllText((Join-Path $statusDir 'verification-etat.txt'),((Get-Date -Format 'dd/MM/yyyy HH:mm:ss')+' | '+$message),[Text.Encoding]::UTF8)
            }
            Set-UpdateStatus 'Recherche GitHub en cours...'
            $slug='Nanos47300/Lapinou'

            $localCode=[IO.File]::ReadAllText((Join-Path $base 'Lapinou-Interface.ps1'))
            if($localCode -notmatch '(?m)\$form\.Text\s*=\s*["'']Lapinou V(\d+\.\d+(?:\.\d+){0,2})\b'){throw 'Version locale inconnue.'}
            $local=[version]$Matches[1]
            [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $release=Invoke-RestMethod -Uri ('https://api.github.com/repos/'+$slug+'/releases/latest') -Headers @{'User-Agent'='Lapinou-4.0';'Accept'='application/vnd.github+json'} -TimeoutSec 15
            if([string]$release.tag_name -notmatch '^v?(\d+\.\d+(?:\.\d+){0,2})$'){throw 'Version distante invalide.'}
            $remoteName=$Matches[1]
            if([version]$remoteName -le $local){Set-UpdateStatus ('A jour - V'+$local);return}
            $assetName='Lapinou-V'+$remoteName+'-Installation.ps1'
            $assets=@($release.assets | Where-Object {$_.name -eq $assetName})
            if($assets.Count -ne 1){throw 'Installateur absent ou ambigu.'}
            $asset=$assets[0];$url=[uri]$asset.browser_download_url
            $expectedPath='/'+$slug+'/releases/download/'+[string]$release.tag_name+'/'+$assetName
            if($url.Scheme -ne 'https' -or $url.Host -ne 'github.com' -or !$url.IsDefaultPort -or $url.AbsolutePath -cne $expectedPath){throw 'URL installateur inattendue.'}
            if($asset.size -le 0 -or $asset.size -gt 20971520){throw 'Taille installateur inattendue.'}
            if([string]$asset.digest -notmatch '^sha256:([a-fA-F0-9]{64})$'){throw 'SHA256 absent : utiliser le centre manuellement.'}
            $hash=$Matches[1]
            $dir=Join-Path $base 'MisesAJour'
            $null=New-Item -ItemType Directory -Force -Path $dir
            $target=Join-Path $dir ('auto-'+$hash.Substring(0,12)+'-'+$assetName)
            if(!(Test-Path -LiteralPath $target -PathType Leaf) -or (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $hash){
                Set-UpdateStatus ('Telechargement V'+$remoteName+' en cours...')
                $temp=Join-Path $dir ([guid]::NewGuid().ToString('N')+'.part')
                try{
                    Invoke-WebRequest -UseBasicParsing -Uri $url.AbsoluteUri -OutFile $temp -TimeoutSec 60
                    if((Get-Item -LiteralPath $temp).Length -ne $asset.size -or (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $hash){throw 'Telechargement non conforme.'}
                    Move-Item -LiteralPath $temp -Destination $target -Force
                }finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Force}}
            }
            $tokens=$null;$errors=$null
            $null=[System.Management.Automation.Language.Parser]::ParseFile($target,[ref]$tokens,[ref]$errors)
            if($errors.Count){throw 'Syntaxe installateur invalide.'}
            Set-UpdateStatus ('V'+$remoteName+' telechargee et verifiee - disponible dans le centre de mises a jour.')
            [pscustomobject]@{Version=$remoteName;Path=$target;Hash=$hash}
        }).ToString()).AddArgument($script:lapinouUpdateNotified)
        $script:lapinouUpdateAsync=$script:lapinouUpdateWorker.BeginInvoke()
    } catch {
        if($script:lapinouUpdateWorker){$script:lapinouUpdateWorker.Dispose();$script:lapinouUpdateWorker=$null;$script:lapinouUpdateAsync=$null}
        Set-LapinouDelay 'github' 300
        $script:lapinouUpdateNext=$script:retryByService.github.Next
        try {
            $logDir=Join-Path $env:LOCALAPPDATA 'Lapinou\MisesAJour'
            $null=New-Item -ItemType Directory -Force -Path $logDir
            Add-Content -LiteralPath (Join-Path $logDir 'verification.log') -Value ((Get-Date -Format s)+' '+$_.Exception.Message)
            [IO.File]::WriteAllText((Join-Path $logDir 'verification-etat.txt'),((Get-Date -Format 'dd/MM/yyyy HH:mm:ss')+' | Erreur : '+$_.Exception.Message),[Text.Encoding]::UTF8)
        } catch {}
    }
})
$form.Add_Disposed({
    $script:lapinouUpdateTimer.Stop()
    $script:lapinouUpdateTimer.Dispose()
    if($script:lapinouUpdateNotice){$script:lapinouUpdateNotice.Visible=$false;$script:lapinouUpdateNotice.Dispose();$script:lapinouUpdateNotice=$null}
    if($script:lapinouUpdateWorker){$script:lapinouUpdateWorker.Dispose();$script:lapinouUpdateWorker=$null}
})
$script:lapinouUpdateTimer.Start()
$activationTimer=New-Object Windows.Forms.Timer
$activationTimer.Interval=300
$activationTimer.Add_Tick({
    if($updateCloseEvent.WaitOne(0)){
        $script:lapinouQuit=$true
        $form.Close()
        return
    }
    if($activationEvent.WaitOne(0)){
        Show-Lapinou
        $form.BringToFront()
        $form.Activate()
    }
})
$activationTimer.Start()

$timer = New-Object Windows.Forms.Timer
$timer.Interval = $script:lapinouCadence.Diagnostic * 1000
$script:lapinouDiagnosticTimer = $timer
$timer.Add_Tick({
    try {
        Refresh-Status
        Invoke-LapinouWatch
    } catch {
        Write-LapinouWatchLog ("Surveillance : " + $_.Exception.Message)
    }
})
$timer.Start()

$form.Add_Shown({
    if($Smoke){
        $previousTheme=$script:desk.Mode
        if($script:desk.ThemeMenu.Items.Count -lt 7){throw 'Themes manquants'}
        foreach($item in $script:desk.ThemeMenu.Items){
            $item.PerformClick()
            if($script:desk.Mode -ne $item.Text -or (Read-LapinouTheme) -ne $item.Text){throw 'Theme non applique'}
            $testWindow=[Windows.Forms.Form]::new()
            try {
                $testInput=[Windows.Forms.TextBox]::new()
                $testWindow.Controls.Add($testInput)
                Apply-LapinouWindowTheme $testWindow
                $p=Get-LapinouPalette $item.Text
                if($testWindow.BackColor -ne $p.Base -or $testInput.BackColor -ne $p.Panel){throw 'Theme secondaire'}
            }finally{$testWindow.Dispose()}
        }
        Set-LapinouThemePreference $previousTheme
        Set-DeskMode $previousTheme
        $script:desk.Full.PerformClick()
        if(!$status.Visible -or $script:desk.Summary.Visible -or $status.Text -notmatch 'DIAGNOSTIC LAPINOU'){throw 'Diagnostic'}
        $script:desk.Simple.PerformClick()
        if($status.Visible -or !$script:desk.Summary.Visible -or !$script:desk.Rows.Count){throw 'Synthese'}
        $form.Size=$form.MinimumSize
        foreach($button in $script:desk.Buttons){
            if(!$script:desk.Tips.GetToolTip($button)){throw ('Aide absente : '+$button.Text)}
            if(!$button.Visible -or !$button.Parent.ClientRectangle.Contains($button.Bounds)){throw ('Hors cadre : '+$button.Text)}
            if($button.Tag.Role -eq 'Rail' -and $form.Controls.GetChildIndex($button) -gt $form.Controls.GetChildIndex($script:desk.Rail)){throw ('Bouton masque : '+$button.Text)}
        }
        if($script:desk.RunnerStart.Enabled -or $script:desk.RunnerState -ne 'Missing'){throw 'Service actif en profil isole'}
        if($script:desk.RunnerStatus.Bounds.IntersectsWith($script:desk.RunnerStart.Bounds) -or
           $script:desk.Report.Bounds.IntersectsWith($script:desk.RunnerStart.Bounds)){throw 'Chevauchement du service GitHub'}
        $projectsButton.PerformClick()
        if(!$script:projectsProbe -or !$script:projectsProbe.WaitForExit(15000) -or $script:projectsProbe.ExitCode -ne 0){throw 'Mes projets en echec'}
        $contextButton.PerformClick()
        if((Get-LapinouContext) -ne 'Android'){throw 'Android'}
        $contextButton.PerformClick()
        if((Get-LapinouContext) -ne 'Web'){throw 'Web'}
        $script:lapinouQuit=$true
        $form.Close()
        return
    }
    if($Background){$form.Hide()}
    Write-LapinouWatchLog "Interface prete."
    if($ReadyEvent){
        $signal=[Threading.EventWaitHandle]::OpenExisting($ReadyEvent)
        try{$null=$signal.Set()}finally{$signal.Dispose()}
    }
    if(!$env:LAPINOU_TEST_ID){Start-ManagedEngine}
})
if($Smoke -or $env:LAPINOU_TEST_ID){
    $form.Opacity=0
    $form.ShowInTaskbar=$false
    $timer.Stop()
    $script:lapinouAiTimer.Stop()
    $script:lapinouUpdateTimer.Stop()
}

Refresh-Status

try {
    [Windows.Forms.Application]::Run($form)
} finally {
    $activationTimer.Stop(); $activationTimer.Dispose(); $activationEvent.Dispose(); $updateCloseEvent.Dispose(); if($script:dashboard -and !$script:dashboard.IsDisposed){$script:dashboard.Close()}; $tray.Visible = $false; $tray.Dispose(); $menu.Dispose(); $timer.Dispose()
    if($script:desk.Icon){$script:desk.Icon.Dispose()}
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}