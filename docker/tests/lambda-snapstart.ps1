function Before-Snapshot { $script:paused = $true }
function After-Restore($seed) {
    if (!$script:paused -or $seed.Length -ne 32) { throw 'invalid restore' }
}
