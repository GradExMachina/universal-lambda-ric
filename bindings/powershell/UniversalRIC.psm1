# The .NET binding already owns and releases all C ABI handles.
Add-Type -Path "$PSScriptRoot/../../dist/dotnet/Fadews.Ric.dll"
function New-RuntimeClient {
    param([string] $Endpoint = $env:AWS_LAMBDA_RUNTIME_API)
    [Fadews.Client]::new($Endpoint, 'powershell')
}

function Initialize-RuntimeSnapshot {
    param([Fadews.Client] $Client, [scriptblock] $Before, [scriptblock] $After)
    $ErrorActionPreference = 'Stop'
    $Client.SnapStart([Action]$Before, [Action[byte[]]]$After)
}
Export-ModuleMember -Function New-RuntimeClient, Initialize-RuntimeSnapshot
