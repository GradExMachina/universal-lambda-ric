$ErrorActionPreference = 'Stop'
Add-Type -Path 'json/generated/Model.cs'
$data = Get-Content -Raw 'json/tests/event.json'
$event = [System.Text.Json.JsonSerializer]::Deserialize(
    $data, [Fadews.Model.LambdaEvent[int[]]], [System.Text.Json.JsonSerializerOptions]::new())
if ($event.Context.Identity.IdentityPoolId -ne 'pool' -or
    $event.Context.Deadline -ne 1900000000000 -or
    $null -ne $event.Context.XrayTraceId -or
    $event.Payload[2] -ne 3) { throw 'Unexpected event' }
