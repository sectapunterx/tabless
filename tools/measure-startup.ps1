# Run with PowerShell 7 on Windows. The app copies only this synthetic
# state.json to a temporary directory. --smoke disables updates and hotkeys.
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Exe,
    [ValidateRange(1, 21)] [int] $Runs = 5,
    [ValidateRange(6, 100000)] [int] $TaskCount = 1000
)
$ErrorActionPreference = 'Stop'
$binary = Get-Item -LiteralPath $Exe
if ($binary.Name -ine 'tabless.exe') { throw 'Point -Exe at the Tabless desktop executable.' }
$dir = Join-Path ([IO.Path]::GetTempPath()) ('tabless-startup-' + [Guid]::NewGuid().ToString('N'))
[void] (New-Item -Path $dir -ItemType Directory)
$log = Join-Path $dir 'logs/smoke.log'
$state = Join-Path $dir 'state.json'
$err = Join-Path $dir 'stderr.txt'
try {
    $tasks = for ($i = 1; $i -le $TaskCount; ++$i) {
        $task = @{
            id = "DEV-$i"
            title = "Check retry after response $i"
            priority = 'P2'
            rank = $i
            status = @('backlog', 'prog', 'review')[$i % 3]
            estimateMinutes = 5 * (1 + $i % 12)
        }
        if ($i % 4 -eq 0) {
            $task.links = @(@{type = 'blocks'; targetId = "DEV-$($i - 1)"})
        }
        $task
    }
    $columns = foreach ($key in 'backlog', 'prog', 'review', 'done') {
        @{id = $key; category = $key; name = $key; color = '#7090bc'}
    }
    @{
        schemaVersion = 12
        activeProfileId = 'bench'
        profiles = @(@{id = 'bench'; name = 'Benchmark'; statuses = $columns; tasks = $tasks})
        settings = @{currentView = 'board'; welcomeSeen = $true; language = 'en'; lastRunVersion = $binary.VersionInfo.ProductVersion}
        taskSeq = $TaskCount + 1
    } | ConvertTo-Json -Depth 12 -Compress | Set-Content -LiteralPath $state -Encoding utf8NoBOM

    $results = foreach ($i in 1..$Runs) {
        if (Test-Path -LiteralPath $log) { Remove-Item -LiteralPath $log }
        $process = Start-Process -FilePath $binary.FullName -WorkingDirectory $binary.DirectoryName -PassThru -WindowStyle Hidden `
            -ArgumentList @('--smoke', '--perf-log', '--view', 'board', '--data-dir', ('"' + $dir + '"')) -RedirectStandardError $err
        $peak = 0L
        try {
            while (!$process.WaitForExit(100)) {
                $process.Refresh()
                try {
                    $peak = [Math]::Max($peak, $process.PeakWorkingSet64)
                } catch {
                    if (!$process.HasExited) { throw }
                }
            }
            if ($process.ExitCode -ne 0) { throw "Smoke failed. $(Get-Content -LiteralPath $err -Raw)" }
        } finally {
            $process.Dispose()
        }
        $report = Get-Content -LiteralPath $log -Raw
        if ($report -notmatch "perf: smoke view board, $TaskCount tasks" -or $report -notmatch 'smoke: OK') {
            throw 'The benchmark did not load the expected test board.'
        }
        if (!$peak -or $report -notmatch 'perf: startup first-frame (\d+) ms') {
            throw 'No first frame or working set was recorded.'
        }
        [pscustomobject]@{
            Run = $i
            FirstFrameMs = [int]$Matches[1]
            PeakWorkingSetMiB = [Math]::Round($peak / 1MB, 1)
        }
    }
    $results | Format-Table -AutoSize
    $mid = [Math]::Floor($Runs / 2)
    if ($Runs % 2 -eq 1) {
        $frame = @($results.FirstFrameMs | Sort-Object)[$mid]
        $peak = @($results.PeakWorkingSetMiB | Sort-Object)[$mid]
        $summary = "Windows $($binary.VersionInfo.ProductVersion), $TaskCount local tasks, $Runs launches. Median main() to first frame $frame ms. Median peak working set during smoke $peak MiB."
        Write-Output $summary
        if ($env:GITHUB_STEP_SUMMARY) { Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $summary }
    }
} finally {
    foreach ($path in @($log, $state, $err)) {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    }
    $logDir = Split-Path -LiteralPath $log
    if (Test-Path -LiteralPath $logDir) { [IO.Directory]::Delete($logDir) }
    [IO.Directory]::Delete($dir)
}
