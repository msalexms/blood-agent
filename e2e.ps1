# Runs exec and wait against real shells on real ConPTYs: builds e2e\host.blood.in, starts it and
# drives it over HTTP. Needs a Blood checkout for blood.exe's `pkg/pty`.
#
# WARNING: antivirus software can take the test host for malware, since it is a freshly built,
# unsigned program that listens on a port and types commands into shells. On one machine Avira
# flagged host.exe (Drop.Win64.FakeProgSelfRun) and programs the run had started (pwsh.exe, some
# of Git's tools, WSL's wsl.exe) were removed. Run it only where that is acceptable, such as a
# virtual machine or with an exclusion for %TEMP%\blood-agent-e2e.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File e2e.ps1 -AcceptAntivirusRisk [-Blood <dir with blood.ps1>]
param([string]$Blood = "$env:USERPROFILE\blood-port", [switch]$AcceptAntivirusRisk)
$ErrorActionPreference = 'Stop'
if (-not $AcceptAntivirusRisk) {
    Write-Host 'Not run: antivirus software may flag the test host and remove programs it starts.'
    Write-Host 'Read the warning at the top of e2e.ps1, then pass -AcceptAntivirusRisk.'
    exit 2
}
$build = Join-Path $env:TEMP 'blood-agent-e2e'
if (Test-Path $build) { Remove-Item -Recurse -Force $build }
New-Item -ItemType Directory -Force "$build\agent", "$build\host", "$build\pty" | Out-Null
Copy-Item "$Blood\blood\pkg\pty\*" "$build\pty" -Exclude '*_tests.blood'
Get-ChildItem $PSScriptRoot -File -Filter *.blood | Where-Object { $_.Name -notlike '*_tests.blood' } |
    Copy-Item -Destination "$build\agent"
Copy-Item "$PSScriptRoot\e2e\host.blood.in" "$build\host\host.blood"
# pkg/pty declares batches with paths inside the Blood checkout; the copy does without them.
$manifest = Get-Content -Raw "$build\pty\package.blood"
$manifest = $manifest -replace '(?s)\s*batches: \[.*?\n    \]', ''
$manifest | Out-File -Encoding ascii "$build\pty\package.blood"
'Workspace { members: ["agent", "pty", "host"] }' | Out-File -Encoding ascii "$build\workspace.blood"
@"
Package {
    name: "host"
    src: "."
    entry: "host.main"
    ffi: Ffi { symbols: [] }
    deps: [
        Dep { name: "agent", source: .Path { path: "../agent" }, caps: [.Clock, .Net] },
        Dep { name: "pty", source: .Path { path: "../pty" }, allow_ffi: true },
    ]
}
"@ | Out-File -Encoding ascii "$build\host\package.blood"

Push-Location "$build\host"
$exe = "$build\host\host.exe"
& powershell -NoProfile -ExecutionPolicy Bypass -File "$Blood\blood.ps1" build host.main -o $exe
Pop-Location
if (-not (Test-Path $exe)) { throw 'the test host did not build' }

$log = "$build\host.log"
$server = Start-Process $exe -PassThru -WindowStyle Hidden -RedirectStandardOutput $log
$port = 0
for ($i = 0; $i -lt 100 -and $port -eq 0; $i++) {
    Start-Sleep -Milliseconds 100
    $line = Get-Content $log -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($line -match '^port (\d+)') { $port = [int]$Matches[1] }
}
$base = "http://127.0.0.1:$port"
$headers = @{ Authorization = 'Bearer e2e-token' }
$script:failed = 0
$script:passed = 0

function Call($method, $path, $body) {
    $a = @{ Method = $method; Uri = "$base$path"; Headers = $headers; TimeoutSec = 90 }
    if ($null -ne $body) {
        $a.ContentType = 'application/json'
        $a.Body = [Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Compress))
    }
    Invoke-RestMethod @a
}
function Check($name, $ok, $seen) {
    if ($ok) { $script:passed++; Write-Host "  ok    $name" }
    else { $script:failed++; Write-Host "  FAIL  $name  $($seen | ConvertTo-Json -Compress)" }
}
function Exec($id, $command, $timeout = 20000, $max = 65536) {
    Call Post "/api/v1/sessions/$id/exec" @{ command = $command; timeout_ms = $timeout; max_bytes = $max }
}

function Test-Shell($name, $program, $arguments, $cases) {
    Write-Host "== $name ($program)"
    $s = Call Post '/api/v1/sessions/local' @{ shell = $name; command = $program; args = @($arguments) }
    $id = $s.id
    # Let the prompt appear before typing.
    Call Post "/api/v1/sessions/$id/wait" @{ idle_ms = 1500; timeout_ms = 20000; since_seq = 0 } | Out-Null

    $r = Exec $id $cases.hello
    Check 'output and exit 0' ($r.output -ceq 'hello agent' -and $r.exit_code -eq 0 -and -not $r.timed_out) $r
    $r = Exec $id $cases.fail
    Check 'exit code 3' ($r.exit_code -eq 3 -and -not $r.timed_out) $r
    $r = Exec $id $cases.lines
    $got = @($r.output -split "`n" | ForEach-Object { $_.Trim() })
    Check 'three lines' (($got -join ',') -eq 'one,two,three' -and $r.exit_code -eq 0) $r
    $r = Exec $id $cases.long
    # ConPTY may break it at the width and repeat the character it wrapped on.
    $plain = $r.output -replace '\s', ''
    Check 'a line wider than the terminal' ($plain -match '^x{300,303}$') @{ length = $plain.Length }
    $r = Exec $id $cases.many
    Check '200 lines' (@($r.output -split "`n").Count -eq 200 -and $r.exit_code -eq 0) @{ n = @($r.output -split "`n").Count; code = $r.exit_code }
    $r = Exec $id $cases.many 20000 100
    Check 'max_bytes' ($r.truncated -and $r.output.Length -le 100 -and $r.exit_code -eq 0) $r
    $r = Exec $id $cases.hello
    Check 'still in step' ($r.output -ceq 'hello agent') $r

    $seq = (Call Get '/api/v1/sessions' $null | Where-Object id -eq $id).output_seq
    Call Post "/api/v1/sessions/$id/input" @{ text = $cases.hello; keys = @() } | Out-Null
    Call Post "/api/v1/sessions/$id/input" @{ keys = @('Enter') } | Out-Null
    $w = Call Post "/api/v1/sessions/$id/wait" @{ pattern = 'hello agent'; timeout_ms = 15000; since_seq = $seq }
    Check 'wait for a substring' ($w.matched -and -not $w.timed_out -and $w.next_seq -gt $seq) $w
    $w = Call Post "/api/v1/sessions/$id/wait" @{ pattern = 'never printed'; timeout_ms = 500 }
    Check 'wait times out' (-not $w.matched -and $w.timed_out) $w

    $r = Exec $id $cases.sleep 1500
    Check 'exec times out' ($r.timed_out -and $null -eq $r.exit_code -and $r.duration_ms -ge 1500) $r

    $d = Call Delete "/api/v1/sessions/$id" $null
    Check 'delete' ($d.closed -and $d.session_id -eq $id) $d
}

try {
    $posix = @{
        hello = 'echo "hello agent"'; fail = '(exit 3)'; lines = "printf 'one\ntwo\nthree\n'"
        long = "printf 'x%.0s' {1..300}; echo"; many = 'seq 1 200'; sleep = 'sleep 4'
    }
    $ps = @{
        hello = "Write-Output 'hello agent'"; fail = 'cmd /c exit 3'; lines = "'one','two','three'"
        long = "'x' * 300"; many = '1..200'; sleep = 'Start-Sleep 4'
    }
    $cmd = @{
        hello = 'echo hello agent'; fail = 'cmd /c exit 3'; lines = 'echo one& echo two& echo three'
        long = "echo $('x' * 300)"; many = 'for /l %i in (1,1,200) do @echo %i'; sleep = 'ping -n 5 127.0.0.1 >nul'
    }
    $sys = "$env:SystemRoot\System32"
    Test-Shell 'cmd' "$sys\cmd.exe" @() $cmd
    Test-Shell 'powershell' "$sys\WindowsPowerShell\v1.0\powershell.exe" @('-NoLogo') $ps
    $pwsh = (Get-Command pwsh.exe -ErrorAction SilentlyContinue).Source
    if (-not $pwsh -and (Test-Path "$Blood\tools\pwsh\pwsh.exe")) { $pwsh = "$Blood\tools\pwsh\pwsh.exe" }
    if ($pwsh) { Test-Shell 'pwsh' $pwsh @('-NoLogo') $ps } else { Write-Host '== pwsh: not installed, skipped' }
    $bash = "$env:ProgramFiles\Git\bin\bash.exe"
    if (Test-Path $bash) {
        Test-Shell 'bash' $bash @('--login', '-i') $posix
        # The wrapper used over SSH, on the same POSIX shell.
        Test-Shell 'posix_ssh' $bash @('--login', '-i') $posix
    } else { Write-Host '== Git bash: not installed, skipped' }
    $distros = @(try { (& "$sys\wsl.exe" -l -q) -replace "`0", '' | Where-Object { $_ -and $_ -notlike 'docker*' } } catch { })
    if ($distros) { Test-Shell 'wsl' "$sys\wsl.exe" @('-d', $distros[0].Trim()) $posix } else { Write-Host '== WSL: no distribution, skipped' }

    Write-Host '== client disconnect'
    $s = Call Post '/api/v1/sessions/local' @{ shell = 'cmd'; command = "$sys\cmd.exe" }
    try {
        Invoke-RestMethod -Method Post -Uri "$base/api/v1/sessions/$($s.id)/exec" -Headers $headers -TimeoutSec 1 `
            -ContentType 'application/json' -Body '{"command":"ping -n 30 127.0.0.1 >nul"}' | Out-Null
    } catch { }
    $seen = $false
    for ($i = 0; $i -lt 50 -and -not $seen; $i++) {
        Start-Sleep -Milliseconds 100
        $seen = [bool](Get-Content $log | Select-String 'abandoned exec')
    }
    Check 'a pending exec is dropped' $seen $null
} finally {
    Stop-Process -Id $server.Id -Force -Confirm:$false
}
Write-Host "e2e: $script:passed passed, $script:failed failed"
if ($script:failed) { exit 1 }
