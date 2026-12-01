# 서버 노트북: 메모리 기록 + 연결기 켜 두기. 작업 스케줄러 "infra 메모리·연결기"가 5분마다 실행한다.
# watchdog.cmd(1분, WSL·health)와 나눈 까닭: cmd로는 프로세스 명령줄·메모리를 읽기 어렵고,
# 이 부분은 실패하거나 PowerShell이 늦게 떠도 WSL 살리기(watchdog.cmd)에 영향이 없어야 해서.
# 써봄 scripts/server/watchdog.ps1의 3)·4)를 옮긴 것(메모리 줄 형식 그대로).
#   1) memory.log에 메모리 한 줄(1MB 넘으면 memory.prev.log로). 커밋 90% 넘으면 watchdog.log에도(1시간에 한 번)
#   2) 연결기가 꺼져 있으면 켠다. 배포 중 표시가 있으면(30분 안) 건드리지 않는다(배포가 연결기를 다시 켜는 중일 수 있음)
#        써봄 "blog-auto 체험단 연결기": 작업 상태가 Running이 아니면 켬(써봄 watchdog과 같음)
#        루다 "import-auto 연결기": 작업은 창을 띄우고 바로 끝나서 상태로는 알 수 없다 →
#            run_agent.cmd 루프나 python scripts\agent.py serve 프로세스가 없으면 켬
#   3) agents.prom(그라파나): 연결기 켜짐 여부
# %LOCALAPPDATA%\infra-watchdog·textfile 폴더의 자기 파일 말고는 지우거나 옮기지 않는다.
param(
    [string]$StateDir = (Join-Path $env:LOCALAPPDATA 'infra-watchdog'),
    [string]$MetricsDir = 'C:\ProgramData\infra-metrics',
    [string]$DeployFlag = 'C:\ProgramData\infra-deploy\deploying',
    [string]$SseobomTask = 'blog-auto 체험단 연결기',
    [string]$RudaTask = 'import-auto 연결기',
    [switch]$NoStart   # 시험용: 켜지 않고 상태만 기록
)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
$log = Join-Path $StateDir 'watchdog.log'
$memLog = Join-Path $StateDir 'memory.log'
$memWarn = Join-Path $StateDir 'memory.warn'

function Say($m) {
    # watchdog.cmd와 같은 파일. 크기 관리(1MB)는 watchdog.cmd가 한다
    Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date -Format 's'), $m) -Encoding utf8
}
function Format-GB($bytes) { '{0:N1}GB' -f ($bytes / 1GB) }

# 예: 2026-11-26T12:00:00 램 여유 3.2GB/11.9GB · 커밋 14.1GB/26.0GB(54%) · WSL 3.8GB · 프로세스 밖 2.1GB(커널 풀 1.5GB) · 커밋 상위: … · 핸들 상위: …
function Write-MemoryLine($procs) {
    $os = Get-CimInstance Win32_OperatingSystem
    $free = [double]$os.FreePhysicalMemory * 1KB
    $total = [double]$os.TotalVisibleMemorySize * 1KB
    $limit = [double]$os.TotalVirtualMemorySize * 1KB
    $used = $limit - [double]$os.FreeVirtualMemory * 1KB
    $pct = [int](100 * $used / $limit)
    $wsl = ($procs | Where-Object { $_.ProcessName -like 'vmmem*' } | Measure-Object WorkingSet64 -Sum).Sum
    $top = $procs | Where-Object { $_.ProcessName -notlike 'vmmem*' } | Group-Object ProcessName | ForEach-Object {
        [pscustomobject]@{ Name = $_.Name; Count = $_.Count; Bytes = ($_.Group | Measure-Object PrivateMemorySize64 -Sum).Sum }
    } | Sort-Object Bytes -Descending | Select-Object -First 8
    $names = ($top | ForEach-Object { '{0} {1}x{2}' -f $_.Name, (Format-GB $_.Bytes), $_.Count }) -join ', '
    $private = ($procs | Measure-Object PrivateMemorySize64 -Sum).Sum
    $perf = Get-CimInstance Win32_PerfRawData_PerfOS_Memory
    $pool = [double]$perf.PoolPagedBytes + [double]$perf.PoolNonpagedBytes
    $outside = $used - $private - $pool
    $handles = ($procs | Group-Object ProcessName | ForEach-Object {
        [pscustomobject]@{ Name = $_.Name; Handles = ($_.Group | Measure-Object HandleCount -Sum).Sum }
    } | Sort-Object Handles -Descending | Select-Object -First 3 | ForEach-Object { '{0} {1}' -f $_.Name, $_.Handles }) -join ', '
    $line = '{0} 램 여유 {1}/{2} · 커밋 {3}/{4}({5}%) · WSL {6} · 프로세스 밖 {7}(커널 풀 {8}) · 커밋 상위: {9} · 핸들 상위: {10}' -f (Get-Date -Format 's'),
        (Format-GB $free), (Format-GB $total), (Format-GB $used), (Format-GB $limit), $pct, (Format-GB $wsl),
        (Format-GB $outside), (Format-GB $pool), $names, $handles
    if ((Test-Path $memLog) -and (Get-Item $memLog).Length -gt 1MB) {
        Move-Item -Force -Path $memLog -Destination (Join-Path $StateDir 'memory.prev.log')
    }
    Add-Content -Path $memLog -Value $line -Encoding utf8
    if ($pct -ge 90) {
        $last = Get-Content $memWarn -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $last -or ((Get-Date) - [datetime]$last -gt (New-TimeSpan -Hours 1))) {
            Set-Content -Path $memWarn -Value (Get-Date -Format 's') -Encoding utf8
            Say ("메모리 경고: 커밋 {0}% · 커밋 상위: {1}" -f $pct, $names)
        }
    }
}

$procs = Get-Process
try { Write-MemoryLine $procs } catch { Say ("메모리 기록 실패: {0}" -f $_.Exception.Message) }

# ---- 연결기 ----
$deploying = $false
if (Test-Path $DeployFlag) {
    $age = (Get-Date) - (Get-Item $DeployFlag).LastWriteTime
    $deploying = $age -lt (New-TimeSpan -Minutes 30)
}

function Test-SseobomAgent {
    $t = Get-ScheduledTask -TaskName $SseobomTask -ErrorAction SilentlyContinue
    if (-not $t) { return $null }   # 작업이 없음(이 노트북에 안 깔림)
    return ($t.State -eq 'Running')
}
function Test-RudaAgent {
    $t = Get-ScheduledTask -TaskName $RudaTask -ErrorAction SilentlyContinue
    if (-not $t) { return $null }
    $cl = Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name LIKE 'python%'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*\scripts\server\run_agent.cmd*' -or $_.CommandLine -like '*scripts\agent.py*serve*' }
    return [bool]$cl
}

$state = @{}
foreach ($a in @(
        @{ App = 'sseobom'; Task = $SseobomTask; Test = ${function:Test-SseobomAgent} },
        @{ App = 'ruda'; Task = $RudaTask; Test = ${function:Test-RudaAgent} })) {
    try {
        $running = & $a.Test
        if ($null -eq $running) { continue }
        if (-not $running -and -not $deploying -and -not $NoStart) {
            Say ("{0} 연결기 꺼져 있음 → 켬({1})" -f $a.App, $a.Task)
            Start-ScheduledTask -TaskName $a.Task
        }
        $state[$a.App] = [int]$running
    } catch { Say ("{0} 연결기 확인 실패: {1}" -f $a.App, $_.Exception.Message) }
}

# ---- agents.prom ----
try {
    New-Item -ItemType Directory -Force -Path $MetricsDir | Out-Null
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("# HELP laptop_agent_running 1 if the Windows connector (agent) for the app was running at the last check.`n")
    [void]$sb.Append("# TYPE laptop_agent_running gauge`n")
    foreach ($k in $state.Keys) { [void]$sb.Append(("laptop_agent_running{{app=""{0}""}} {1}`n" -f $k, $state[$k])) }
    [void]$sb.Append("# HELP laptop_agent_deploy_paused 1 if connector starts were skipped because a deploy is running.`n")
    [void]$sb.Append("# TYPE laptop_agent_deploy_paused gauge`n")
    [void]$sb.Append(("laptop_agent_deploy_paused {0}`n" -f [int]$deploying))
    $tmp = Join-Path $MetricsDir 'agents.prom.tmp'
    [IO.File]::WriteAllText($tmp, $sb.ToString(), (New-Object System.Text.UTF8Encoding $false))
    Move-Item -Force -Path $tmp -Destination (Join-Path $MetricsDir 'agents.prom')
} catch { Say ("agents.prom 쓰기 실패: {0}" -f $_.Exception.Message) }
