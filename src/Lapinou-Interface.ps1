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
$form.Text = "Lapinou V4.7 - CMR47"
$form.Size = New-Object Drawing.Size(780,520)
$form.StartPosition = "CenterScreen"
$form.BackColor = [Drawing.Color]::FromArgb(24,27,34)
$form.ForeColor = [Drawing.Color]::White

$title = New-Object Windows.Forms.Label
$title.Text = "LAPINOU V4.7"
$title.Font = New-Object Drawing.Font("Segoe UI",24)
$title.ForeColor = [Drawing.Color]::Orange
$title.Location = New-Object Drawing.Point(20,15)
$title.AutoSize = $true
$form.Controls.Add($title)

$status = New-Object Windows.Forms.TextBox
$status.Multiline = $true
$status.ReadOnly = $true
$status.ScrollBars = "Vertical"
$status.Location = New-Object Drawing.Point(20,75)
$status.Size = New-Object Drawing.Size(720,320)
$status.BackColor = [Drawing.Color]::FromArgb(35,40,49)
$status.ForeColor = [Drawing.Color]::White
$status.Font = New-Object Drawing.Font("Consolas",11)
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

function Refresh-Status {
    $c = $null; $logs = $null
    $engine = @(Get-Engine)
    $state=if($script:engineUnknown){"INCONNU"}elseif($engine.Count){"ACTIF"}else{"ARRETE"}
    $context = Get-LapinouContext
    $script:lapinouRenderedContext = $context
    $script:lapinouRenderedApi = $script:lapinouAiApi
    $ollama = if ($script:lapinouAiApi -eq "joignable") {
        "ACTIF"
    } elseif ($script:lapinouAiApi -eq "indisponible") {"INDISPONIBLE"} else {"VERIFICATION"}

    $lines = @(
        "Projet : CMR47"
        "Version Lapinou : 4.7"
        "Moteur Lapinou : $state"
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
    $contextButton.Text = "MODE "+$context.ToUpperInvariant()
    $issues = @()

    if ($script:engineUnknown) {
        $issues += "MOTEUR : inventaire indisponible, aucune relance automatique."
    } elseif ($engine.Count -eq 0) {
        $issues += "MOTEUR : utiliser Demarrer le moteur."
    }

    if(@($engine | Where-Object {$_.CommandLine -match 'local_console\.ps1'}).Count){
        $issues += "MOTEUR : ancienne session. Redemarrer Windows pour activer le moteur 4.7."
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
    Write-LapinouDiagnostic $script:lapinouDiagnosticRaw
}

$start = New-Object Windows.Forms.Button
$start.Text = "Demarrer le moteur"
$start.Location = New-Object Drawing.Point(20,415)
$start.Size = New-Object Drawing.Size(200,40)
$start.ForeColor = [Drawing.Color]::Black
$start.BackColor = [Drawing.Color]::Orange
$start.UseVisualStyleBackColor = $false
$start.FlatStyle = 'Flat'
$start.Font = New-Object Drawing.Font("Segoe UI", 11, [Drawing.FontStyle]::Bold)
$start.Add_Click({
    $script:watchEngine = $true
    $engineWatchItem.Checked = $true
    $script:engineMisses = 0
    Reset-LapinouDelay 'engine'
    Start-ManagedEngine
    Refresh-Status
})
$form.Controls.Add($start)

$refresh = New-Object Windows.Forms.Button
$refresh.Text = "Actualiser"
$refresh.Location = New-Object Drawing.Point(240,415)
$refresh.Size = New-Object Drawing.Size(150,40)
$refresh.ForeColor = [Drawing.Color]::Black
$refresh.BackColor = [Drawing.Color]::Gainsboro
$refresh.UseVisualStyleBackColor = $false
$refresh.FlatStyle = 'Flat'
$refresh.Font = New-Object Drawing.Font("Segoe UI", 11, [Drawing.FontStyle]::Bold)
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
$journal.Text = "Journal"
$journal.Location = New-Object Drawing.Point(410,415)
$journal.Size = New-Object Drawing.Size(150,40)
$journal.BackColor = [Drawing.Color]::Gainsboro
$journal.ForeColor = [Drawing.Color]::Black
$journal.UseVisualStyleBackColor = $false
$journal.FlatStyle = 'Flat'
$journal.Font = New-Object Drawing.Font("Segoe UI",11,[Drawing.FontStyle]::Bold)
$journal.Add_Click({ Open-LapinouJournal })
$form.Controls.Add($journal)

$reduce = New-Object Windows.Forms.Button
$reduce.Text = "Reduire"
$reduce.Location = New-Object Drawing.Point(580,415)
$reduce.Size = New-Object Drawing.Size(160,40)
$reduce.BackColor = [Drawing.Color]::Gainsboro
$reduce.ForeColor = [Drawing.Color]::Black
$reduce.UseVisualStyleBackColor = $false
$reduce.FlatStyle = 'Flat'
$reduce.Font = New-Object Drawing.Font("Segoe UI",11,[Drawing.FontStyle]::Bold)
$reduce.Add_Click({ $form.Hide() })
$form.Controls.Add($reduce)

$tray = New-Object Windows.Forms.NotifyIcon
$tray.Icon = [Drawing.SystemIcons]::Application
$tray.Text = "Lapinou V4.7 - CMR47"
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


$form.ClientSize = New-Object Drawing.Size(760,520)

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
$stopButton.Text = "Arreter le moteur"
$stopButton.Location = New-Object Drawing.Point(20,465)
$stopButton.Size = New-Object Drawing.Size(350,40)
$stopButton.BackColor = [Drawing.Color]::Firebrick
$stopButton.ForeColor = [Drawing.Color]::White
$stopButton.UseVisualStyleBackColor = $false
$stopButton.FlatStyle = 'Flat'
$stopButton.Font = New-Object Drawing.Font("Segoe UI",12,[Drawing.FontStyle]::Bold)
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
$restartButton.Text = "Redemarrer le moteur"
$restartButton.Location = New-Object Drawing.Point(390,465)
$restartButton.Size = New-Object Drawing.Size(350,40)
$restartButton.BackColor = [Drawing.Color]::Orange
$restartButton.ForeColor = [Drawing.Color]::Black
$restartButton.UseVisualStyleBackColor = $false
$restartButton.FlatStyle = 'Flat'
$restartButton.Font = New-Object Drawing.Font("Segoe UI",12,[Drawing.FontStyle]::Bold)
$restartButton.Add_Click({
    try {
        if (Stop-LapinouEngine) {
            $start.PerformClick()
        }
        Refresh-Status
    } catch {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message)
    }
})
$form.Controls.Add($restartButton)


$status.Location = New-Object Drawing.Point(20,125)
$status.Size = New-Object Drawing.Size(720,270)

function New-LapinouLight {
    param([string]$name,[int]$x)

    $label = New-Object Windows.Forms.Label
    $label.Text = "$name : ..."
    $label.Location = New-Object Drawing.Point($x,75)
    $label.Size = New-Object Drawing.Size(172,38)
    $label.TextAlign = 'MiddleCenter'
    $label.BackColor = [Drawing.Color]::DarkOrange
    $label.ForeColor = [Drawing.Color]::Black
    $label.Font = New-Object Drawing.Font("Segoe UI",10,[Drawing.FontStyle]::Bold)
    $form.Controls.Add($label)
    return $label
}

function Set-LapinouLight {
    param($label,[string]$caption,[string]$level)

    $label.Text = $caption
    switch ($level) {
        'OK' {
            $label.BackColor = [Drawing.Color]::ForestGreen
            $label.ForeColor = [Drawing.Color]::White
        }
        'OFF' {
            $label.BackColor = [Drawing.Color]::Firebrick
            $label.ForeColor = [Drawing.Color]::White
        }
        "NEUTRAL" {
            $label.BackColor = [Drawing.Color]::DimGray
            $label.ForeColor = [Drawing.Color]::White
        }
        default {
            $label.BackColor = [Drawing.Color]::Orange
            $label.ForeColor = [Drawing.Color]::Black
        }
    }
}

$lightEngine = New-LapinouLight "Moteur" 20
$lightOllama = New-LapinouLight "Ollama" 202
$lightReload = New-LapinouLight "AutoDebug" 384
$lightJournal = New-LapinouLight "Journal" 566


$status.Location = New-Object Drawing.Point(20,175)
$status.Size = New-Object Drawing.Size(720,220)

$lightUsb = New-LapinouLight "ADB" 20
$lightUsb.Location = New-Object Drawing.Point(20,125)
$lightUsb.Size = New-Object Drawing.Size(350,38)

$lightFlutter = New-LapinouLight "Flutter" 390
$lightFlutter.Location = New-Object Drawing.Point(390,125)
$lightFlutter.Size = New-Object Drawing.Size(350,38)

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


$form.ClientSize = New-Object Drawing.Size(760,570)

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
$repairButton.Text = "REPARER LAPINOU"
$repairButton.Location = New-Object Drawing.Point(20,515)
$repairButton.Size = New-Object Drawing.Size(720,40)
$repairButton.BackColor = [Drawing.Color]::FromArgb(100,45,160)
$repairButton.ForeColor = [Drawing.Color]::White
$repairButton.UseVisualStyleBackColor = $false
$repairButton.FlatStyle = 'Flat'
$repairButton.Font = New-Object Drawing.Font(
    "Segoe UI",12,[Drawing.FontStyle]::Bold
)
$form.Controls.Add($repairButton)

$repairMenu = New-Object Windows.Forms.ContextMenuStrip

$item = $repairMenu.Items.Add("Demarrer le moteur")
$item.Add_Click({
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


$form.ClientSize = New-Object Drawing.Size(760,620)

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
$buildButton.Text = "COMPILATION ET PUBLICATION"
$buildButton.Location = New-Object Drawing.Point(20,565)
$buildButton.Size = New-Object Drawing.Size(720,40)
$buildButton.BackColor = [Drawing.Color]::FromArgb(20,95,170)
$buildButton.ForeColor = [Drawing.Color]::White
$buildButton.UseVisualStyleBackColor = $false
$buildButton.FlatStyle = 'Flat'
$buildButton.Font = New-Object Drawing.Font(
    "Segoe UI",12,[Drawing.FontStyle]::Bold
)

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
$projectsButton.Text = "MES PROJETS"
$projectsButton.Location = [Drawing.Point]::new(465,20)
$projectsButton.Size = [Drawing.Size]::new(275,40)
$projectsButton.BackColor = [Drawing.Color]::Orange
$projectsButton.ForeColor = [Drawing.Color]::Black
$projectsButton.UseVisualStyleBackColor = $false
$projectsButton.FlatStyle = 'Flat'
$projectsButton.Font = [Drawing.Font]::new(
    "Segoe UI",12,[Drawing.FontStyle]::Bold
)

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


$projectsButton.Location = [Drawing.Point]::new(540,20)
$projectsButton.Size = [Drawing.Size]::new(200,40)

$updateButton = New-Object Windows.Forms.Button
$updateButton.Text = "MISES A JOUR"
$updateButton.Location = [Drawing.Point]::new(325,20)
$updateButton.Size = [Drawing.Size]::new(200,40)
$updateButton.BackColor = [Drawing.Color]::FromArgb(20,95,170)
$updateButton.ForeColor = [Drawing.Color]::White
$updateButton.UseVisualStyleBackColor = $false
$updateButton.FlatStyle = 'Flat'
$updateButton.Font = [Drawing.Font]::new(
    "Segoe UI",11,[Drawing.FontStyle]::Bold
)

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
Write-LapinouWatchLog 'Interface V4.7 lancee.'

$form.ClientSize = [Drawing.Size]::new(760,670)
$flutterButton = New-Object Windows.Forms.Button
$flutterButton.Text = 'HOT RELOAD / FLUTTER'
$flutterButton.Location = [Drawing.Point]::new(20,615)
$flutterButton.Size = [Drawing.Size]::new(720,40)
$flutterButton.BackColor = [Drawing.Color]::FromArgb(20,95,170)
$flutterButton.ForeColor = [Drawing.Color]::White
$flutterButton.UseVisualStyleBackColor = $false
$flutterButton.FlatStyle = 'Flat'
$flutterButton.Font = [Drawing.Font]::new('Segoe UI',12,[Drawing.FontStyle]::Bold)
$flutterButton.Add_Click({
    try {
        $panelPath = Join-Path $env:LOCALAPPDATA 'Lapinou\Lapinou-Flutter.ps1'
        if (!(Test-Path -LiteralPath $panelPath)) { throw 'Panneau Flutter introuvable.' }
        (Start-LapinouScript $panelPath).Dispose()
    } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message) }
})
$form.Controls.Add($flutterButton)

# V4.7 : tableau de surveillance independant du gestionnaire de projets existant.
. "$PSScriptRoot\Lapinou-Surveillance.ps1"
# Signal interprocessus : une seconde invocation demande a la premiere de se montrer.
$updateCloseEvent=[Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::AutoReset,(Get-LapinouObjectName 'LapinouCloseForUpdate31'))
. "$PSScriptRoot\Lapinou-Ollama.ps1"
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
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
