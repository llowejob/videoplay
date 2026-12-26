# run_laptop_tests.ps1 -- VHS signal pipeline: full test suite + benchmark on a real laptop GPU.
#
# Usage (from the repo folder):
#   powershell -ExecutionPolicy Bypass -File .\run_laptop_tests.ps1
#   .\run_laptop_tests.ps1 -GodotExe "C:\Tools\godot-4.5.exe"
#   .\run_laptop_tests.ps1 -SkipBenchmark          # tests only
#   .\run_laptop_tests.ps1 -RealAudio              # audio engine tests through your actual speakers/mic driver
#
# What it does:
#   0. Finds Godot, prints renderer/GPU/audio-driver info (forces Forward+/Vulkan).
#   1. Headless CPU suites: signal, tape, audio (logic + save/load, no rendering).
#   2. Windowed GPU suites: gpu_tests, fidelity_tests, tape_tests, audio_tests.
#      Each opens a small window for a few seconds and exits by itself with a pass/fail code.
#   3. Benchmark: examples/benchmark on Iris graphics, writes user://vhs_benchmark.json
#      -> %LOCALAPPDATA%\Godot\app_userdata\vhs_signal\vhs_benchmark.json
#   4. Summary table + log in .\testlogs\. Exit code = number of failed stages.

param(
    [string]$GodotExe = "",
    [int]$Frames = 900,
    [int]$Warmup = 150,
    [switch]$SkipBenchmark,
    [switch]$RealAudio
)

$ErrorActionPreference = "Continue"
$RepoRoot = $PSScriptRoot
Set-Location $RepoRoot

# ---- helpers ----------------------------------------------------------------
function Find-Godot {
    if ($GodotExe) {
        if (Test-Path $GodotExe) { return (Resolve-Path $GodotExe).Path }
        Write-Host "!! -GodotExe not found: $GodotExe" -ForegroundColor Red; exit 2
    }
    $cmd = Get-Command godot, godot4, "godot*4*" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        "$env:LOCALAPPDATA\Programs\Godot\*4*.exe",
        "$env:ProgramFiles\Godot\*4*.exe",
        "$env:USERPROFILE\Downloads\Godot*4*.exe",
        "$RepoRoot\..\godot*4*.exe", "$RepoRoot\godot*4*.exe"
    )
    foreach ($c in $candidates) {
        $f = Get-ChildItem $c -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
        if ($f) { return $f.FullName }
    }
    return $null
}

function Invoke-GodotStage {
    param([string]$Name, [string[]]$GodotArgs, [switch]$NoLog)
    Write-Host ""
    Write-Host "== $Name" -ForegroundColor Cyan
    Write-Host "   godot $($GodotArgs -join ' ')" -ForegroundColor DarkGray
    $t0 = Get-Date
    $output = & $script:Godot @GodotArgs 2>&1
    $code = $LASTEXITCODE
    $secs = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
    $output | ForEach-Object { Write-Host "   $_" }
    if (-not $NoLog) { $output | Out-File -Encoding utf8 (Join-Path $LogDir "$($Name -replace '[^A-Za-z0-9]+','_').log") }
    $status = if ($code -eq 0) { "PASS" } else { "FAIL (exit $code)" }
    $color  = if ($code -eq 0) { "Green" } else { "Red" }
    Write-Host ("-> {0}: {1}  [{2}s]" -f $Name, $status, $secs) -ForegroundColor $color
    $script:Results += [pscustomobject]@{ Stage = $Name; Result = $status; Seconds = $secs }
    if ($code -ne 0) { $script:FailCount++ }
}

# ---- find Godot --------------------------------------------------------------
$script:Godot = Find-Godot
if (-not $script:Godot) {
    Write-Host "!! Could not find a Godot 4 binary." -ForegroundColor Red
    Write-Host "   Download https://godotengine.org/download/windows/ (4.4+ standard, NOT .NET)" -ForegroundColor Yellow
    Write-Host "   then re-run with:  .\run_laptop_tests.ps1 -GodotExe 'C:\path\to\Godot_v4.x.exe'" -ForegroundColor Yellow
    exit 2
}
Write-Host "Godot : $script:Godot"
Write-Host "Repo  : $RepoRoot"

$script:Results = @()
$script:FailCount = 0
$LogDir = Join-Path $RepoRoot "testlogs"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

# ---- stage 0: environment report ---------------------------------------------
$ver = (& $script:Godot --version 2>&1 | Select-Object -Last 1)
Write-Host "Version: $ver"
$envLog = Join-Path $LogDir "environment.log"
& $script:Godot --rendering-driver vulkan --path . --quit 2>&1 | Out-File -Encoding utf8 $envLog
foreach ($pat in @("Vulkan.*device|Device.*:|driver name|Forward\+|GPU:|renderer")) {
    Select-String -Path $envLog -Pattern $pat -AllMatches | ForEach-Object { Write-Host "   $($_.Line.Trim())" -ForegroundColor DarkGray }
}
Write-Host "   (full env log: $envLog)" -ForegroundColor DarkGray

# ---- stage 1: headless CPU suites ---------------------------------------------
Invoke-GodotStage "CPU signal tests" @("--headless","--path",".","-s","res://tests/run_cpu_tests.gd")
Invoke-GodotStage "CPU tape tests"   @("--headless","--path",".","-s","res://tests/run_tape_cpu_tests.gd")
Invoke-GodotStage "CPU audio tests"  @("--headless","--path",".","-s","res://tests/run_audio_cpu_tests.gd")

# ---- stage 2: windowed GPU suites (real Iris rendering) ------------------------
$winArgs = @("--rendering-driver","vulkan","--path",".","--resolution","640x480")
$audioFlag = if ($RealAudio) { @() } else { @("--audio-driver","Dummy") }  # Dummy keeps timing stable; -RealAudio tests your actual driver

Invoke-GodotStage "GPU pipeline tests"  ($winArgs + @("res://tests/gpu_tests.tscn"))
Invoke-GodotStage "Fidelity tests"      ($winArgs + @("res://tests/fidelity_tests.tscn"))
Invoke-GodotStage "Tape GPU tests"      ($winArgs + @("res://tests/tape_tests.tscn"))
Invoke-GodotStage "Audio engine tests"  (($winArgs + $audioFlag) + @("res://tests/audio_tests.tscn"))

# ---- stage 3: benchmark ---------------------------------------------------------
if (-not $SkipBenchmark) {
    Invoke-GodotStage "Benchmark (Iris)" (@winArgs + @("res://examples/benchmark/benchmark.tscn","--","--frames=$Frames","--warmup=$Warmup"))
    $json = Join-Path $env:APPDATA "..\Local\Godot\app_userdata\VHS Signal (v0.1)\vhs_benchmark.json"
    $json = [System.IO.Path]::GetFullPath($json)
    if (Test-Path $json) {
        Write-Host ""
        Write-Host "Benchmark JSON: $json" -ForegroundColor Green
        Get-Content $json | ForEach-Object { Write-Host "   $_" }
    } else {
        Write-Host "!! Benchmark JSON not found at $json" -ForegroundColor Yellow
    }
}

# ---- summary --------------------------------------------------------------------
Write-Host ""
Write-Host "================= SUMMARY =================" -ForegroundColor Magenta
$script:Results | Format-Table -AutoSize
if ($script:FailCount -eq 0) {
    Write-Host "ALL STAGES PASSED on real hardware. Update docs/GATE1.md + BENCHMARKS.md with these numbers." -ForegroundColor Green
} else {
    Write-Host "$script:FailCount stage(s) FAILED -- see $LogDir\*.log" -ForegroundColor Red
}
exit $script:FailCount
