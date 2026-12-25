"""
QICK 2.0 Two-Tier Wideband Relay Sweep Planner (0.11 GHz - 8.00 GHz Zero-Hole Coverage).

Automatically partitions any wideband frequency sweep into:
  - Zone 1 @ 9.8304 GSPS (0.11 - 4.50 GHz): coarse RFDC NCO hops + FPGA HW sweep
  - Bridge @ 6.88128 GSPS (4.50 - 5.30 GHz): DynamicPLLConfig avoids the fs/2=4.915 GHz fold!
  - Zone 2 @ 9.8304 GSPS (5.30 - 8.00 GHz): Gen3 Mix-Mode coarse NCO hops + FPGA HW sweep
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


def plan_wideband_sweep(f_start_ghz: float, f_stop_ghz: float, duc_bw_ghz: float = 1.8) -> List[SweepSegment]:
    """
    Plan zero-hole wideband sweep segments across 0.11 - 8.00 GHz (and up to 9.34 GHz).
    Each coarse RFDC NCO hop takes ~0.1 ms; the single DynamicPLLConfig bridge takes ~2 ms.
    """
    if f_start_ghz >= f_stop_ghz:
        raise ValueError("f_start_ghz must be strictly less than f_stop_ghz")

    # Physical band definitions (zero dead zone around fs/2 = 4.9152 GHz)
    bands = [
        (0.11, 4.50, 9.83040, 1),  # Zone 1 @ 9.8304 GSPS
        (4.50, 5.30, 6.88128, 2),  # Bridge Zone 2 @ 6.88128 GSPS (centers 4.915 GHz!)
        (5.30, 9.34, 9.83040, 2),  # Zone 2 @ 9.8304 GSPS (Gen3 Mix-Mode)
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
