param([string] $Mode, [int] $Count)
$ErrorActionPreference = 'Stop'
$utf8 = [Text.Encoding]::UTF8

function Measure-Payload([string]$InputJson) {
    $eventData = ConvertFrom-Json -AsHashtable -InputObject $InputJson
    $ops = $eventData.InitialExecutionState.Operations
    $sum = $ops.Count
    foreach ($op in $ops) {
        if ($null -ne $op.StepDetails) { $sum += $op.StepDetails.Result.Length }
    }
    return [string]$sum
}

if ($env:BENCH_UPSTREAM) {
    $dir = 'dist/up/aws-lambda-powershell-runtime/powershell-runtime/source/modules/Private'
    . "$dir/Get-LambdaNextInvocation.ps1"
    . "$dir/Send-FunctionHandlerResponse.ps1"
    . "$dir/_SendRuntimeApiPost.ps1"
    $env:POWERSHELL_VERSION = $PSVersionTable.PSVersion.ToString()
    $http = [System.Net.Http.HttpClient]::new()
    for ($i=0; $i -lt $Count; ++$i) {
        $e = Get-LambdaNextInvocation $http
        $env:AWS_LAMBDA_RUNTIME_AWS_REQUEST_ID = $e.headers['Lambda-Runtime-Aws-Request-Id'][0]
        Send-FunctionHandlerResponse $http (Measure-Payload $e.incomingEvent)
    }
    return
}

Import-Module "$PSScriptRoot/../../bindings/powershell/UniversalRIC.psm1"
$c = New-RuntimeClient
try {
    if ($env:SNAP_TEST) {
        Initialize-RuntimeSnapshot $c {
            [Console]::WriteLine('before')
            if ($env:SNAP_TEST -eq 'before') { throw 'before' }
        } {
            param([byte[]] $seed)
            if ($seed.Length -ne 32) { throw 'seed' }
            [Console]::WriteLine('after ' + [Convert]::ToHexString($seed,0,8))
            if ($env:SNAP_TEST -eq 'after') { throw 'after' }
        }
        [Console]::WriteLine('ready')
        return
    }
    if ($Mode -eq 'binary') {
        $chunks = [int]$args[0]
        for ($i=0; $i -lt $Count; ++$i) {
            $e=$c.Poll()
            if (!$chunks) { $c.Respond($e,$e.Body,$e.ContentType) }
            else {
                $s=$c.Stream($e,$e.ContentType)
                try {
                    for ($j=0; $j -lt $chunks; ++$j) { $s.Write($e.Body) }
                    $s.Finish()
                } finally { $s.Dispose() }
            }
        }
        return
    }
    if ($Mode -eq 'replay') {
        for ($i=0; $i -lt $Count; ++$i) {
            $e=$c.Poll()
            $sum=Measure-Payload ($utf8.GetString($e.Body))
            $c.Respond($e,$utf8.GetBytes($sum),'application/json')
        }
        return
    }
    $msg=$utf8.GetBytes('{}')
    $c.InitError('Init',$msg)
    $c.RestoreNext()
    $c.RestoreError('Restore',$msg)
    foreach ($i in 1..4) {
        $e=$c.Poll()
        if (($e.Tenant,$e.Trace,$e.Arn,$e.Context,$e.Identity,$e.Deadline -join ',') -ne 'tenant,trace-123,arn:example,context,identity,1900000000000') { throw 'metadata' }
        if ($i -eq 1) { $c.Respond($e,$e.Body,$e.ContentType) }
        elseif ($i -eq 2) { $c.InvocationError($e,$msg,'Handler','trace') }
        else {
            $s=$c.Stream($e,$e.ContentType)
            try {
                $s.Write($utf8.GetBytes('first'))
                if ([Console]::OpenStandardInput().ReadByte() -ne 121) { throw 'ack' }
                if ($i -eq 3) {
                    $s.Write([byte[]]@())
                    foreach ($j in 1..4) { $s.Write($e.Body) }
                    $s.Finish()
                } else { $s.Fail('Midstream',$msg) }
            } finally { $s.Dispose() }
        }
    }
} finally { $c.Dispose() }
