$ErrorActionPreference = 'Stop'
$helper = Join-Path $PSScriptRoot '..\assets\desktop_update_glitch\desktop_update_glitch.ps1'
foreach ($success in @($true, $false)) {
    $root = Join-Path $env:TEMP ('glitch update [] ' + [Guid]::NewGuid().ToString('N'))
    $target = Join-Path $root 'app'
    $work = Join-Path $root '.mangayomi-update-test'
    $new = Join-Path $work 'new'
    New-Item -ItemType Directory -Path $target, $new | Out-Null
    [IO.File]::WriteAllText((Join-Path $target 'personal.db'), 'keep')
    [IO.File]::WriteAllText((Join-Path $target 'old.dll'), 'previous')
    (Get-Item -LiteralPath (Join-Path $target 'old.dll')).IsReadOnly = $true
    New-Item -ItemType Directory -Path (Join-Path $target 'data') | Out-Null
    $lockedPath = Join-Path $target 'data\personal-cache.lock'
    [IO.File]::WriteAllText($lockedPath, 'preserve locked personal file')
    $locked = [IO.File]::Open($lockedPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)

    $oldType = 'Old' + [Guid]::NewGuid().ToString('N')
    $compiled = Join-Path $env:TEMP ($oldType + '.exe')
    Add-Type -TypeDefinition "public class $oldType { public static void Main() {} }" -OutputAssembly $compiled -OutputType ConsoleApplication
    Move-Item -LiteralPath $compiled -Destination (Join-Path $target 'mangayomi-glitch.exe')
    $newType = 'New' + [Guid]::NewGuid().ToString('N')
    $body = if ($success) { 'System.IO.File.WriteAllText(System.IO.Path.Combine(System.Environment.GetEnvironmentVariable("MANGAYOMI_UPDATE_WORK"), "app-ready"), "ready"); System.Threading.Thread.Sleep(15000);' } else { 'System.Environment.Exit(9);' }
    $compiled = Join-Path $env:TEMP ($newType + '.exe')
    Add-Type -TypeDefinition "public class $newType { public static void Main() { $body } }" -OutputAssembly $compiled -OutputType ConsoleApplication
    Move-Item -LiteralPath $compiled -Destination (Join-Path $new 'mangayomi-glitch.exe')
    $oldHash = (Get-FileHash -LiteralPath (Join-Path $target 'mangayomi-glitch.exe')).Hash
    $newHash = (Get-FileHash -LiteralPath (Join-Path $new 'mangayomi-glitch.exe')).Hash
    [IO.File]::WriteAllText((Join-Path $new 'old.dll'), 'replacement')
    New-Item -ItemType Directory -Path (Join-Path $new 'data') | Out-Null
    [IO.File]::WriteAllText((Join-Path $new 'data\app.so'), 'assets')
    [IO.File]::WriteAllText((Join-Path $work 'config.json'), (@{target=$target;pid=0} | ConvertTo-Json))
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($new, (Join-Path $work 'package.zip'))
    Remove-Item -LiteralPath $new -Recurse -Force
    $prepared = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $helper + '"'), '-Work', ('"' + $work + '"'), '-Prepare') -PassThru -Wait -WindowStyle Hidden
    if ($prepared.ExitCode -ne 0) { throw 'Package preparation failed' }
    $parent = Start-Process powershell.exe -ArgumentList '-NoProfile -NonInteractive -Command Start-Sleep -Seconds 2' -PassThru -WindowStyle Hidden
    [IO.File]::WriteAllText((Join-Path $work 'config.json'), (@{target=$target;pid=$parent.Id} | ConvertTo-Json))
    $process = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $helper + '"'), '-Work', ('"' + $work + '"')) -PassThru -WindowStyle Hidden
    try {
        Start-Sleep -Milliseconds 200
        if ((Get-FileHash -LiteralPath (Join-Path $target 'mangayomi-glitch.exe')).Hash -ne $oldHash) { throw 'Changed a running app' }
        if (!$process.WaitForExit(20000)) { throw 'Helper timed out' }
        $errorLog = Join-Path $work 'install-error.txt'
        if (Test-Path -LiteralPath $errorLog) { Write-Host ([IO.File]::ReadAllText($errorLog)) }
        $expected = if ($success) { $newHash } else { $oldHash }
        if ((Get-FileHash -LiteralPath (Join-Path $target 'mangayomi-glitch.exe')).Hash -ne $expected) { throw 'Replacement or rollback failed' }
        if ([IO.File]::ReadAllText((Join-Path $target 'personal.db')) -ne 'keep') { throw 'Personal file changed' }
        if ([IO.File]::ReadAllText($lockedPath) -ne 'preserve locked personal file') { throw 'Locked personal file changed' }

        $content = [IO.File]::ReadAllText((Join-Path $target 'old.dll'))
        if ($content -ne $(if ($success) { 'replacement' } else { 'previous' })) { throw 'DLL replacement or rollback failed' }
        if ($process.ExitCode -ne $(if ($success) { 0 } else { 1 })) { throw 'Wrong helper exit status' }
        Write-Host "PASS: replacement check (startup succeeds: $success)"
    } finally {
        $locked.Dispose()
        if (!$parent.HasExited) { $parent.Kill() }
        if (!$process.HasExited) { $process.Kill() }
        Get-Process -Name mangayomi-glitch -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $target 'mangayomi-glitch.exe') } | ForEach-Object { $_.Kill(); $_.WaitForExit() }
        for ($attempt = 0; ; $attempt++) {
            try { Remove-Item -LiteralPath $root -Recurse -Force; break }
            catch { if ($attempt -ge 30) { throw }; Start-Sleep -Milliseconds 500 }
        }
    }
}
Write-Host 'PASS: Windows update waits, preserves personal files, restarts and rolls back.'

$root = Join-Path $env:TEMP ('glitch recovery [] ' + [Guid]::NewGuid().ToString('N'))
$target = Join-Path $root 'app'
$work = Join-Path $root '.mangayomi-update-test'
$new = Join-Path $work 'new'
$backup = Join-Path $work 'previous'
New-Item -ItemType Directory -Path $target, $new, $backup | Out-Null
try {
    [IO.File]::WriteAllText((Join-Path $target 'a.dll'), 'new-a')
    [IO.File]::WriteAllText((Join-Path $backup 'a.dll'), 'old-a')
    [IO.File]::WriteAllText((Join-Path $target 'b.dll'), 'old-b')
    [IO.File]::WriteAllText((Join-Path $new 'b.dll'), 'new-b')
    [IO.File]::WriteAllText((Join-Path $work 'config.json'), (@{target=$target;pid=0} | ConvertTo-Json))
    @{saved=@('a.dll');installed=@('a.dll')} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $work 'journal.json')
    foreach ($action in @('-Replace', '-Rollback')) {
        $worker = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $helper + '"'), '-Work', ('"' + $work + '"'), $action) -PassThru -Wait -WindowStyle Hidden
        if ($worker.ExitCode -ne 0) { throw "Recovery worker failed: $action" }
        $prefix = if ($action -eq '-Replace') { 'new-' } else { 'old-' }
        foreach ($name in @('a', 'b')) {
            if ([IO.File]::ReadAllText((Join-Path $target ($name + '.dll'))) -ne ($prefix + $name)) { throw "Lost $name during $action" }
        }
    }
    Write-Host 'PASS: interrupted rollback recovery preserves original backup'
} finally {
    Remove-Item -LiteralPath $root -Recurse -Force
}

$root = Join-Path $env:TEMP ('glitch denied [] ' + [Guid]::NewGuid().ToString('N'))
$target = Join-Path $root 'app'
$work = Join-Path $root '.mangayomi-update-test'
$new = Join-Path $work 'new'
New-Item -ItemType Directory -Path $target, $new | Out-Null
$blocked = Join-Path $target 'z.dll'
$held = $null
$worker = $null
$acl = $null
try {
    foreach ($name in @('a', 'z')) {
        [IO.File]::WriteAllText((Join-Path $target ($name + '.dll')), ('old-' + $name))
        [IO.File]::WriteAllText((Join-Path $new ($name + '.dll')), ('new-' + $name))
    }
    [IO.File]::WriteAllText((Join-Path $work 'config.json'), (@{target=$target;pid=0} | ConvertTo-Json))
    (Get-Item -LiteralPath $blocked).IsReadOnly = $true
    $acl = Get-Acl -LiteralPath $blocked
    $deniedAcl = Get-Acl -LiteralPath $blocked
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $rule = [Security.AccessControl.FileSystemAccessRule]::new($identity, 'Delete, WriteAttributes', 'Deny')
    $deniedAcl.AddAccessRule($rule)
    Set-Acl -LiteralPath $blocked -AclObject $deniedAcl
    $worker = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $helper + '"'), '-Work', ('"' + $work + '"'), '-Replace') -PassThru -WindowStyle Hidden
    $deadline = [DateTime]::UtcNow.AddSeconds(15)
    $installedPath = Join-Path $target 'a.dll'
    while (!$held -and !$worker.HasExited -and [DateTime]::UtcNow -lt $deadline) {
        try {
            if ([IO.File]::ReadAllText($installedPath) -eq 'new-a') {
                $held = [IO.File]::Open($installedPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            }
        } catch {}
        if (!$held) { Start-Sleep -Milliseconds 20 }
    }
    if (!$held) { throw 'Could not lock the partially installed file' }
    if (!$worker.WaitForExit(20000)) { throw 'Denied worker timed out' }
    if ($worker.ExitCode -eq 0) { throw 'ACL-denied replacement unexpectedly succeeded' }
    Write-Host ([IO.File]::ReadAllText((Join-Path $work 'install-error.txt')))
    if (!(Test-Path -LiteralPath (Join-Path $work 'needs-admin'))) { throw 'Rollback failure lost elevation request' }
    $held.Dispose(); $held = $null
    Set-Acl -LiteralPath $blocked -AclObject $acl
    foreach ($action in @('-Replace', '-Rollback')) {
        $worker = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $helper + '"'), '-Work', ('"' + $work + '"'), $action) -PassThru -Wait -WindowStyle Hidden
        if ($worker.ExitCode -ne 0) { throw "Denied recovery failed: $action" }
    }
    foreach ($name in @('a', 'z')) {
        if ([IO.File]::ReadAllText((Join-Path $target ($name + '.dll'))) -ne ('old-' + $name)) { throw 'Original file lost after denied recovery' }
    }
    Write-Host 'PASS: ACL denial and locked rollback preserve elevation and recover'
} finally {
    if ($held) { $held.Dispose() }
    if ($worker -and !$worker.HasExited) { $worker.Kill(); $worker.WaitForExit() }
    if ($acl -and (Test-Path -LiteralPath $blocked)) { Set-Acl -LiteralPath $blocked -AclObject $acl }
    Remove-Item -LiteralPath $root -Recurse -Force
}
