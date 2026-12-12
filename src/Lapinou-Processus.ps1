# Windows PowerShell 5.1. No shell for background work, even during startup.
$script:watchLog = Join-Path $PSScriptRoot 'surveillance.log'
function Write-LapinouWatchLog([string]$message) {
    try {
        $message=$message -replace '(?i)(https?://)[^/\s@]+@','$1***@' -replace '(?i)(token|secret|password|authorization)\s*[:=]\s*.*','$1=***'
        if ((Test-Path -LiteralPath $script:watchLog) -and (Get-Item -LiteralPath $script:watchLog).Length -gt 524288) {
            Move-Item -LiteralPath $script:watchLog -Destination "$script:watchLog.old" -Force
        }
        Add-Content -LiteralPath $script:watchLog -Encoding UTF8 -Value ("{0:s} [{1}] {2}" -f (Get-Date),$PID,$message)
    } catch {}
}
function Start-LapinouChild([string]$file,[string]$arguments,[string]$directory=$PSScriptRoot,[switch]$Capture) {
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$file
    $psi.WorkingDirectory=$directory
    $psi.Arguments=$arguments
    $psi.CreateNoWindow=$true
    $psi.UseShellExecute=$false
    $psi.RedirectStandardOutput=$Capture.IsPresent
    $psi.RedirectStandardError=$Capture.IsPresent
    $psi.EnvironmentVariables['GIT_TERMINAL_PROMPT']='0'
    $psi.EnvironmentVariables['GH_PROMPT_DISABLED']='1'
    try {
        $p=[Diagnostics.Process]::Start($psi)
        if(!$p){throw 'Processus non demarre.'}
        return $p
    } catch {
        Write-LapinouWatchLog ("Echec du lancement de "+[IO.Path]::GetFileName($file)+" : "+$_.Exception.Message)
        throw
    }
}
function Start-LapinouScript([string]$path,[string]$options='') {
    if(!(Test-Path -LiteralPath $path -PathType Leaf)){throw "Module introuvable : $path"}
    Start-LapinouChild (Join-Path $PSHOME 'powershell.exe') ('-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File "{0}" {1}' -f $path,$options)
}
function Invoke-LapinouTool([string]$file,[string]$arguments,[int]$timeout=5000) {
    $child=Start-LapinouChild $file $arguments -Capture
    try {
        $output=$child.StandardOutput.ReadToEndAsync()
        $errors=$child.StandardError.ReadToEndAsync()
        if(!$child.WaitForExit($timeout)){
            try{$child.Kill()}catch{}
            throw "Delai depasse : $file"
        }
        if($child.ExitCode -ne 0){throw ("{0} : code {1}" -f $file,$child.ExitCode)}
        if(!$output.Wait(2000) -or !$errors.Wait(2000)){throw "Flux non ferme : $file"}
        if($output.Result){$output.Result.TrimEnd() -split '\r?\n'}
    } finally {$child.Dispose()}
}
$script:retryByService=@{}
function Test-LapinouDue([string]$name) {
    !$script:retryByService.ContainsKey($name) -or [datetime]::UtcNow -ge $script:retryByService[$name].Next
}
function Set-LapinouDelay([string]$name,[int]$initial=30) {
    $delay=$initial
    if($script:retryByService.ContainsKey($name)){
        $delay=[math]::Min(900,2*[int]$script:retryByService[$name].Delay)
    }
    $script:retryByService[$name]=@{Delay=$delay;Next=[datetime]::UtcNow.AddSeconds($delay)}
}
function Reset-LapinouDelay([string]$name) {$script:retryByService.Remove($name)}
function Test-LapinouAndroid {
    $mode=Join-Path $PSScriptRoot 'work-context.txt'
    (Test-Path -LiteralPath $mode) -and [IO.File]::ReadAllText($mode).Trim() -eq 'Android'
}
function Get-LapinouObjectName([string]$name) {
    if($env:LAPINOU_TEST_ID -match '^[a-f0-9]{32}$'){return "Local\Test$env:LAPINOU_TEST_ID$name"}
    "Local\$name"
}
