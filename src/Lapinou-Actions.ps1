param(
    [Parameter(Mandatory=$true)]
    [ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')]
    [string]$Repo
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. "$PSScriptRoot\Lapinou-Theme.ps1"

$ErrorActionPreference = 'Stop'

$gh = Get-Command gh.exe -ErrorAction SilentlyContinue

if (!$gh) {
    [void][Windows.Forms.MessageBox]::Show(
        "GitHub CLI absent. Installer avec : winget install --id GitHub.cli"
    )
    return
}

$window = New-Object Windows.Forms.Form
$window.Text = "Lapinou V$script:LapinouDisplayVersion - GitHub Actions - $Repo"
$window.ClientSize = [Drawing.Size]::new(1080,620)
$window.StartPosition = 'CenterScreen'
$window.BackColor = [Drawing.Color]::FromArgb(24,27,34)

$title = New-Object Windows.Forms.Label
$title.Text = "GITHUB ACTIONS - $Repo"
$title.Font = [Drawing.Font]::new("Segoe UI",22)
$title.ForeColor = [Drawing.Color]::Orange
$title.Location = [Drawing.Point]::new(20,15)
$title.AutoSize = $true
$window.Controls.Add($title)

$table = New-Object Windows.Forms.ListView
$table.Location = [Drawing.Point]::new(20,75)
$table.Size = [Drawing.Size]::new(1040,440)
$table.View = 'Details'
$table.FullRowSelect = $true
$table.GridLines = $true
$table.Font = [Drawing.Font]::new("Segoe UI",10)
$table.Anchor = 'Top,Bottom,Left,Right'

[void]$table.Columns.Add("Etat",130)
[void]$table.Columns.Add("Operation",300)
[void]$table.Columns.Add("Branche",120)
[void]$table.Columns.Add("Date",160)
[void]$table.Columns.Add("Description",300)

$window.Controls.Add($table)

$state = New-Object Windows.Forms.Label
$state.Location = [Drawing.Point]::new(20,525)
$state.Size = [Drawing.Size]::new(1040,25)
$state.ForeColor = [Drawing.Color]::White
$state.Anchor = 'Bottom,Left,Right'
$window.Controls.Add($state)

$refresh = New-Object Windows.Forms.Button
$refresh.Text = "ACTUALISER"
$refresh.Location = [Drawing.Point]::new(20,565)
$refresh.Size = [Drawing.Size]::new(280,40)
$refresh.BackColor = [Drawing.Color]::Orange
$refresh.ForeColor = [Drawing.Color]::Black
$refresh.Font = [Drawing.Font]::new(
    "Segoe UI",12,[Drawing.FontStyle]::Bold
)
$refresh.UseVisualStyleBackColor = $false
$refresh.Anchor = 'Bottom,Left'
$window.Controls.Add($refresh)

$browser = New-Object Windows.Forms.Button
$browser.Text = "OUVRIR GITHUB ACTIONS"
$browser.Location = [Drawing.Point]::new(320,565)
$browser.Size = [Drawing.Size]::new(350,40)
$browser.BackColor = [Drawing.Color]::Gainsboro
$browser.ForeColor = [Drawing.Color]::Black
$browser.Font = [Drawing.Font]::new(
    "Segoe UI",12,[Drawing.FontStyle]::Bold
)
$browser.UseVisualStyleBackColor = $false
$browser.Anchor = 'Bottom,Left'
$window.Controls.Add($browser)

$browser.Add_Click({
    Start-Process "https://github.com/$Repo/actions"
})

$script:probe = $null
$script:lastCheck = [datetime]::MinValue
$script:started = [datetime]::MinValue

function Refresh-Actions {
    if ($script:probe) { return }

    try {
        $state.Text = "Interrogation de GitHub..."
        $refresh.Enabled = $false

        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $gh.Source
        $info.Arguments = "run list --repo github.com/$Repo --limit 15 --json databaseId,status,conclusion,workflowName,displayTitle,headBranch,createdAt"
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.EnvironmentVariables["GH_PROMPT_DISABLED"] = "1"

        $script:probe = [Diagnostics.Process]::Start($info)
        $script:stdout = $script:probe.StandardOutput.ReadToEndAsync()
        $script:stderr = $script:probe.StandardError.ReadToEndAsync()
        $script:started = Get-Date
        $script:lastCheck = Get-Date

    } catch {
        $state.Text = $_.Exception.Message
        $refresh.Enabled = $true
        $script:lastCheck = Get-Date
    }
}

function Show-ActionsResults {
    param($runs)

    $table.BeginUpdate()

    try {
        $table.Items.Clear()

        foreach ($run in $runs) {
            $color = [Drawing.Color]::DimGray
            $label = $run.status

            if ($run.status -eq "completed") {
                switch ($run.conclusion) {
                    "success" {
                        $label = "REUSSI"
                        $color = [Drawing.Color]::ForestGreen
                    }
                    "failure" {
                        $label = "ECHEC"
                        $color = [Drawing.Color]::Firebrick
                    }
                    "cancelled" {
                        $label = "ANNULE"
                    }
                    "timed_out" {
                        $label = "DELAI DEPASSE"
                        $color = [Drawing.Color]::Firebrick
                    }
                    default {
                        $label = $run.conclusion
                    }
                }
            } elseif ($run.status -eq "in_progress") {
                $label = "EN COURS"
                $color = [Drawing.Color]::RoyalBlue
            } elseif ($run.status -in @(
                "queued","waiting","pending","requested"
            )) {
                $label = "EN ATTENTE"
                $color = [Drawing.Color]::DarkOrange
            }

            $row = New-Object Windows.Forms.ListViewItem(
                [string]$label
            )

            $row.ForeColor = $color
            $row.Tag = [string]$run.databaseId

            [void]$row.SubItems.Add([string]$run.workflowName)
            [void]$row.SubItems.Add([string]$run.headBranch)
            [void]$row.SubItems.Add(
                ([datetime]$run.createdAt).ToLocalTime().ToString("dd/MM HH:mm")
            )
            [void]$row.SubItems.Add([string]$run.displayTitle)

            [void]$table.Items.Add($row)
        }
    } finally {
        $table.EndUpdate()
    }

    $state.Text = "$($table.Items.Count) operations - Actualise a $(Get-Date -Format HH:mm:ss)"
}

$table.Add_DoubleClick({
    if ($table.SelectedItems.Count -gt 0) {
        $id = [string]$table.SelectedItems[0].Tag
        if ($id -match '^\d+$') {
            Start-Process "https://github.com/$Repo/actions/runs/$id"
        }
    }
})

$refresh.Add_Click({ Refresh-Actions })

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 1000

$timer.Add_Tick({
    if ($script:probe) {
        try {
            if ($script:probe.HasExited) {
                if ($script:probe.ExitCode -ne 0) {
                    throw $script:stderr.Result
                }

                $runs = @(
                    $script:stdout.Result | ConvertFrom-Json
                ) | Where-Object { $_ }

                Show-ActionsResults $runs
            } elseif (((Get-Date) - $script:started).TotalSeconds -gt 25) {
                $script:probe.Kill()
                throw "GitHub ne repond pas."
            } else {
                return
            }
        } catch {
            $state.Text = "Verification impossible : " + $_.Exception.Message
        }

        $script:probe.Dispose()
        $script:probe = $null
        $refresh.Enabled = $true

    } elseif (((Get-Date) - $script:lastCheck).TotalSeconds -ge 60) {
        Refresh-Actions
    }
})

$window.Add_Shown({
    Refresh-Actions
    $timer.Start()
})

try {
    Start-LapinouWindowThemes $window
    [Windows.Forms.Application]::Run($window)
} finally {
    $timer.Stop()
    $timer.Dispose()

    if ($script:probe) {
        if (!$script:probe.HasExited) {
            $script:probe.Kill()
        }
        $script:probe.Dispose()
    }
}
