# Exercise the exact F8 worker, replacing only the HTTP transport in memory.
$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText("$PSScriptRoot\..\src\Lapinou-Ollama.ps1")
$begin=$source.IndexOf('$script:lapinouAiWorkerSource=({')
$end=$source.IndexOf('function Get-LapinouAiControls',$begin)
if($begin -lt 0 -or $end -le $begin){throw 'Worker not found'}
. ([scriptblock]::Create($source.Substring($begin,$end-$begin)))
$worker=$script:lapinouAiWorkerSource
$start=$worker.IndexOf('        $request=[Net.HttpWebRequest]')
$stop=$worker.IndexOf('        try{',$worker.IndexOf('$response=$request.GetResponse()'))
if($start -lt 0 -or $stop -le $start){throw 'Unexpected HTTP adapter'}
$fixture=@'
        if($session.Cancelled){throw 'Annulation'}
        if($path -eq '/api/tags'){
            return [pscustomobject]@{models=@(@{name='qwen2.5-coder:7b';size=1;details=@{format='gguf'}},
                @{name='not-local';size=1;details=@{format='gguf'};remote_host='invalid'})}
        }
        if(!$body.stream -or $body.messages.Count -ne 4 -or $body.messages[1].content -ne 'first' -or
           $body.messages[3].content -ne 'next'){throw 'Invalid chat context'}
        $response=[pscustomobject]@{}
        $response|Add-Member ScriptMethod GetResponseStream {
            $lines=@('{"message":{"content":"bon"},"done":false}','{"message":{"content":"jour"},"done":true}')
            [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes(($lines -join [char]10)))
        }
        $response|Add-Member ScriptMethod Dispose {}
'@
$mock=[scriptblock]::Create($worker.Substring(0,$start)+$fixture+[char]10+$worker.Substring($stop))
$session=[hashtable]::Synchronized(@{Turns=@(@{role='user';content='first'},@{role='assistant';content='answer'});Cancelled=$false})
$reply=& $mock chat 'qwen2.5-coder:7b' next $session
if($reply.Answer -cne 'bonjour' -or $session.Partial -cne 'bonjour'){throw 'Stream incomplete'}
try{& $mock chat 'not-local' next $session;throw 'Remote model accepted'}catch{if($_.Exception.Message -notlike 'Choisir un modele*'){throw}}
$session.Cancelled=$true
try{& $mock chat 'qwen2.5-coder:7b' next $session;throw 'Cancel failed'}catch{if($_.Exception.Message -ne 'Annulation'){throw}}
Write-Output 'PASS F8 bounded history, two fragments, local model filter and cancellation'
