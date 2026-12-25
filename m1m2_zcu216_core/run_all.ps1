# Run full Vivado 2023.1 Verification (xsim) + SVG Waveform + ZCU216 307.20 MHz Synthesis
$VivadoBin = "C:\Xilinx\Vivado\2023.1\bin"
$env:PATH = "$VivadoBin;$env:PATH"
$Root = $PSScriptRoot

$SimDir = Join-Path $Root "sim_work"
New-Item -ItemType Directory -Force -Path $SimDir | Out-Null
Set-Location $SimDir

Write-Host "=== [1/3] Vivado 2023.1 xsim 5-Test Verification ===" -ForegroundColor Cyan
& "$VivadoBin\xvlog.bat" --sv ..\qtx_cmd_pkg.sv ..\qtx_gapless_xy.sv ..\qtx_flux_predistort.sv ..\qtx_ro_mux_sweep.sv ..\qrx_dyn_ddc.sv ..\qrx_mux_pipeline.sv ..\qsys_m1m2_top.sv ..\tb_qsys_m1m2.sv
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

& "$VivadoBin\xelab.bat" tb_qsys_m1m2 -debug typical -s sim_m1m2
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

& "$VivadoBin\xsim.bat" sim_m1m2 -runall
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Set-Location $Root
Write-Host "=== [2/3] Generating Vector Waveform Screenshot (SVG) ===" -ForegroundColor Cyan
$py = "c:\Users\zx123\Desktop\qick-main\.venv\Scripts\python.exe"
if (-not (Test-Path $py)) { $py = "python" }
& $py "$Root\plot_waveforms.py"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "=== [3/3] Vivado 2023.1 ZCU216 Synthesis (307.20 MHz Timing & Utilization) ===" -ForegroundColor Cyan
& "$VivadoBin\vivado.bat" -mode batch -nojournal -nolog -source "$Root\synth_zcu216.tcl"
exit $LASTEXITCODE
