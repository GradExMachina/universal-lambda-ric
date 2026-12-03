function Invoke-Example {
    param($event, $context)
    & /var/task/app.ps1 $event $context
}
