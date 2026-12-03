param([string]$HandlerName = $env:_HANDLER)
$ErrorActionPreference = 'Stop'
if (!$env:LAMBDA_TASK_ROOT) { $env:LAMBDA_TASK_ROOT = $PWD.Path }
$env:_HANDLER = $HandlerName
Add-Type -Path /opt/ric/dist/Fadews.Ric.dll
$ric = [Fadews.Client]::new($env:AWS_LAMBDA_RUNTIME_API, "fadews-pwsh/0.1")
function ErrorBytes($err) {
    $msg = @{errorMessage=$err.Exception.Message; errorType=$err.Exception.GetType().Name}
    return ,([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $msg -Compress)))
}
try {
    Add-Type -Path /opt/ric/aws/PowerShellLambdaContext.cs
    foreach ($fn in 'Get-Handler','Set-LambdaContext','Set-HandlerEnvironmentVariables','Invoke-FunctionHandler') {
        . "/opt/ric/aws/modules/Private/$fn.ps1"
    }
    $env:PSModulePath = "$env:LAMBDA_TASK_ROOT/modules:" + $env:PSModulePath
    $app = Get-Handler
    switch ($app.handlerType) {
        'Function' { . $app.scriptFilePath }
        'Module' { Import-Module $app.moduleName }
        'Script' { $null = Get-Item $app.scriptFilePath }
    }
} catch {
    $ric.InitError("PowerShell.InitError", (ErrorBytes $_))
    throw
}
if (Test-Path ./lambda-snapstart.ps1) {
    . ./lambda-snapstart.ps1
    $ric.SnapStart({ Before-Snapshot }, {param($seed) After-Restore $seed})
}
while ($true) {
    $e = $ric.Poll()
    Set-HandlerEnvironmentVariables @{
        'Lambda-Runtime-Aws-Request-Id'=$e.RequestId
        'Lambda-Runtime-Invoked-Function-Arn'=$e.Arn
        'Lambda-Runtime-Deadline-Ms'=$e.Deadline
        'Lambda-Runtime-Client-Context'=$e.Context
        'Lambda-Runtime-Cognito-Identity'=$e.Identity
        'Lambda-Runtime-Trace-Id'=$e.Trace
    }
    try {
        $request = @{incomingEvent=[Text.Encoding]::UTF8.GetString($e.Body)}
        $response = Invoke-FunctionHandler $request $app (Set-LambdaContext)
    } catch {
        $ric.InvocationError($e, (ErrorBytes $_), 'PowerShell.Error', '')
        continue
    }
    $ric.Respond($e, [Text.Encoding]::UTF8.GetBytes([string]$response), 'application/json')
}
