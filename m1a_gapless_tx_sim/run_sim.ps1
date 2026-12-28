# One-click Vivado 2023.1 xsim simulation script for M1-a Gapless TX Core
param(
    [switch]$Gui
)

$VivadoBin = "C:\Xilinx\Vivado\2023.1\bin"
$env:PATH = "$VivadoBin;$env:PATH"

$SimDir = Join-Path $PSScriptRoot "sim_work"
New-Item -ItemType Directory -Force -Path $SimDir | Out-Null
Set-Location $SimDir

Write-Host "=== 1. Compiling SystemVerilog (xvlog) ===" -ForegroundColor Cyan
& "$VivadoBin\xvlog.bat" --sv ..\gapless_cmd_pkg.sv ..\axis_gapless_signal_gen_v1.sv ..\tb_axis_gapless_signal_gen_v1.sv
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "=== 2. Elaborating design (xelab) ===" -ForegroundColor Cyan
& "$VivadoBin\xelab.bat" tb_axis_gapless_signal_gen_v1 -debug typical -s sim_gapless
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "=== 3. Running simulation (xsim) ===" -ForegroundColor Cyan
if ($Gui) {
    & "$VivadoBin\xsim.bat" sim_gapless -gui
} else {
    & "$VivadoBin\xsim.bat" sim_gapless -runall
}
exit $LASTEXITCODE
