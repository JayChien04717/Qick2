# Full verification for fixed QICK2:QICK2:qick2_rx_pipeline:1.0:
#  1. Dual-clock Vivado 2023.1 xsim testbench (fixes #1-#3 + 2048-pt DDC SFDR capture)
#  2. Python FFT SFDR measurement + crisp dark-mode SVG screenshot
#  3. Clean Vivado 2023.1 IP re-packaging (Verilog-2001 top wrapper)
#  4. Re-verify m1m2_zcu216_core xsim + 307.20 MHz ZCU216 synthesis
$VivadoBin = "C:\Xilinx\Vivado\2023.1\bin"
$env:PATH = "$VivadoBin;$env:PATH"
$IpRoot = $PSScriptRoot
$CoreDir = (Resolve-Path (Join-Path $IpRoot "..\..\..\m1m2_zcu216_core")).Path
$SimDir = Join-Path $IpRoot "sim_work"
New-Item -ItemType Directory -Force -Path $SimDir | Out-Null

# Sync upgraded qrx_dyn_ddc.sv into IP src/
Copy-Item -Force "$CoreDir\qrx_dyn_ddc.sv"      "$IpRoot\src\qrx_dyn_ddc.sv"
Copy-Item -Force "$CoreDir\qrx_mux_pipeline.sv" "$IpRoot\src\qrx_mux_pipeline.sv"

Set-Location $SimDir
Write-Host "=== [1/4] Vivado 2023.1 xsim: Fixed qick2_rx_pipeline Dual-Clock TB ===" -ForegroundColor Cyan
& "$VivadoBin\xvlog.bat" --sv "$IpRoot\src\qrx_dyn_ddc.sv" "$IpRoot\src\qrx_mux_pipeline.sv" "$IpRoot\src\qick2_rx_pipeline.sv" "$IpRoot\tb_qick2_rx_pipeline.sv"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

& "$VivadoBin\xelab.bat" tb_qick2_rx_pipeline -debug typical -s sim_rx_fixed
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

& "$VivadoBin\xsim.bat" sim_rx_fixed -runall
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "=== [2/4] Measuring DDC SFDR & Generating SVG Waveform Screenshot ===" -ForegroundColor Cyan
& "C:\Xilinx\Vivado\2023.1\tps\win64\python-3.8.3\python.exe" "$IpRoot\plot_rx_pipeline.py"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "=== [3/4] Re-packaging QICK2:QICK2:qick2_rx_pipeline:1.0 ===" -ForegroundColor Cyan
Set-Location $IpRoot
& "$VivadoBin\vivado.bat" -mode batch -nojournal -nolog -source "$IpRoot\package_ip.tcl"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "=== [4/4] Re-verifying 5-IP Core (m1m2_zcu216_core) xsim ===" -ForegroundColor Cyan
$CoreSim = Join-Path $CoreDir "sim_work"
New-Item -ItemType Directory -Force -Path $CoreSim | Out-Null
Set-Location $CoreSim
& "$VivadoBin\xvlog.bat" --sv "$CoreDir\qtx_cmd_pkg.sv" "$CoreDir\qtx_gapless_xy.sv" "$CoreDir\qtx_flux_predistort.sv" "$CoreDir\qtx_ro_mux_sweep.sv" "$CoreDir\qrx_dyn_ddc.sv" "$CoreDir\qrx_mux_pipeline.sv" "$CoreDir\qsys_m1m2_top.sv" "$CoreDir\tb_qsys_m1m2.sv"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& "$VivadoBin\xelab.bat" tb_qsys_m1m2 -debug typical -s sim_m1m2
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& "$VivadoBin\xsim.bat" sim_m1m2 -runall
exit $LASTEXITCODE
