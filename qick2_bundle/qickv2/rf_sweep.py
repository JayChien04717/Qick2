"""
QICK 2.0 Two-Tier Wideband Relay Sweep Planner (0.10 GHz - 7.50 GHz Zero-Hole Coverage).

Optimized for the Golden 245.76 MHz ZCU216 DAC Clock Tree (fs = 7.86432 GSPS, fs/2 = 3.932 GHz):
  - Zone 1 @ 7.86432 GSPS (0.10 - 3.55 GHz): Fluxonium & low-freq qubits (zero PLL change)
  - Bridge @ 9.83040 GSPS (3.55 - 4.30 GHz): DynamicPLLConfig covers the 3.932 GHz fold if needed
  - Zone 2 @ 7.86432 GSPS (4.30 - 7.50 GHz): ALL 4.3-6.0 GHz Transmons & 5.5-7.5 GHz Resonators!
"""
from dataclasses import dataclass
from typing import List


@dataclass
class SweepSegment:
    f_start_ghz: float
    f_stop_ghz: float
    dac_fs_gsps: float
    nyquist_zone: int
    nco_center_ghz: float
    fpga_f0_mhz: float
    fpga_f1_mhz: float


def plan_wideband_sweep(f_start_ghz: float, f_stop_ghz: float, duc_bw_ghz: float = 1.6) -> List[SweepSegment]:
    """
    Plan zero-hole wideband sweep segments across 0.10 - 7.50 GHz.
    Inside each segment, run standard qickv2.asm_v2 QickSweep1D (or 8-tone lockstep Mux HW sweep).
    """
    if f_start_ghz >= f_stop_ghz:
        raise ValueError("f_start_ghz must be strictly less than f_stop_ghz")

    bands = [
        (0.10, 3.55, 7.86432, 1),  # Zone 1 @ 7.86432 GSPS (245.76 MHz)
        (3.55, 4.30, 9.83040, 1),  # Bridge Zone 1 @ 9.83040 GSPS (avoids 3.932 GHz fold)
        (4.30, 7.50, 7.86432, 2),  # Zone 2 @ 7.86432 GSPS (Transmons 4.3-6.0G + Mux 5.5-7.5G)
    ]

    segments: List[SweepSegment] = []
    for b_lo, b_hi, fs, nqz in bands:
        lo = max(f_start_ghz, b_lo)
        hi = min(f_stop_ghz, b_hi)
        if lo >= hi:
            continue

        cur = lo
        while cur < hi - 1e-9:
            nxt = min(hi, cur + duc_bw_ghz)
            center = 0.5 * (cur + nxt)
            segments.append(
                SweepSegment(
                    f_start_ghz=round(cur, 6),
                    f_stop_ghz=round(nxt, 6),
                    dac_fs_gsps=fs,
                    nyquist_zone=nqz,
                    nco_center_ghz=round(center, 6),
                    fpga_f0_mhz=round((cur - center) * 1e3, 3),
                    fpga_f1_mhz=round((nxt - center) * 1e3, 3),
                )
            )
            cur = nxt
    return segments
