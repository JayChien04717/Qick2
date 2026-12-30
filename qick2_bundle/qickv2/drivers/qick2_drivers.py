"""
QICK 2.0 Custom Hardware Drivers (SocIP subclasses).
Auto-bound by PYNQ from qick2_216.hwh VLNV tags.
Register maps match the AXI-Lite wrappers in firmware/ip/qick2_*.
"""
import numpy as np
from ..ip import SocIP


class QrxMuxPipeline(SocIP):
    """
    Driver for QICK 2.0 Unified Dual-Mode 4-Tap Readout IP (qrx_dyn_ddc + qrx_mux_pipeline).

    AXI-Lite Register Map (byte offsets):
      0x00 : CTRL       [0]=ddc_bypass, [1]=fb_en, [2]=sweep_reset, [3]=step_sweep, [5:4]=mode
      0x04 : WIN_CFG    [15:0]=win_delay, [21:16]=win_len
      0x08 : RX_F0      32-bit NCO start frequency word
      0x0C : RX_DFREQ   32-bit NCO hardware sweep step word
      0x10 : TH_01      32-bit signed |0>/|1> threshold
      0x14 : TH_12      32-bit signed |1>/|2> leakage threshold
      0x18 : W_ADDR     [5:0]=weight BRAM write address
      0x1C : W_DATA     [31:16]=w_i (signed 16b Q1.14), [15:0]=w_q (signed 16b Q1.14) (write triggers WE)
      0x20 : LAST_I     (RO) 32-bit signed last Tap-B integrated I
      0x24 : LAST_Q     (RO) 32-bit signed last Tap-B integrated Q
      0x28 : LAST_STAT  (RO) [1:0]=state (0=|0>,1=|1>,2=|2>), [7:4]=soft_llr (signed 4b)
    """
    bindto = ['QICK2:QICK2:qick2_rx_pipeline:1.0']

    MODE_MAP = {'raw': 0, 'boxcar': 1, 'matched': 2, 'state': 3}

    def _init_config(self, description):
        self.REGISTERS = {
            'ctrl':      0x00,
            'win_cfg':   0x04,
            'rx_f0':     0x08,
            'rx_dfreq':  0x0C,
            'th_01':     0x10,
            'th_12':     0x14,
            'w_addr':    0x18,
            'w_data':    0x1C,
            'last_i':    0x20,
            'last_q':    0x24,
            'last_stat': 0x28,
        }
        self.cfg['win_depth'] = int(description.get('parameters', {}).get('WIN_DEPTH', 64))

    def _init_firmware(self):
        self.ctrl = 0
        self.win_cfg = (16 << 16) | 4
        self.th_01 = 100000
        self.th_12 = 280000

    def set_mode(self, mode='boxcar', delay=4, length=16, ddc_bypass=False, fb_en=False):
        """Switch readout mode without re-flashing the bitstream."""
        if mode not in self.MODE_MAP:
            raise ValueError(f"Unknown mode '{mode}', expected one of {list(self.MODE_MAP)}")
        m = self.MODE_MAP[mode]
        self.win_cfg = ((int(length) & 0x3F) << 16) | (int(delay) & 0xFFFF)
        self.ctrl = (m << 4) | (int(bool(fb_en)) << 1) | int(bool(ddc_bypass))
        if mode == 'boxcar':
            # Boxcar integration = constant weight 1 + 0j across window
            self.load_matched_weights(np.ones(int(length), dtype=np.complex64))

    def load_matched_weights(self, weights_iq):
        """Load complex Matched Filter weights (normalized to |w| <= 1.0) into BRAM."""
        w = np.asarray(weights_iq, dtype=np.complex64)
        for idx, val in enumerate(w):
            wi = int(np.clip(np.round(val.real * 16383), -32768, 32767)) & 0xFFFF
            wq = int(np.clip(np.round(val.imag * 16383), -32768, 32767)) & 0xFFFF
            self.w_addr = idx
            self.w_data = (wi << 16) | wq

    def set_3state_thresholds(self, th_01, th_12):
        """Set |0>/|1> and |1>/|2> (leakage) decision thresholds."""
        self.th_01 = int(th_01) & 0xFFFFFFFF
        self.th_12 = int(th_12) & 0xFFFFFFFF

    def config_hw_sweep(self, f0_word, dfreq_word):
        """Configure lockstep hardware frequency sweep NCO (rising-edge reset)."""
        self.rx_f0 = int(f0_word) & 0xFFFFFFFF
        self.rx_dfreq = int(dfreq_word) & 0xFFFFFFFF
        cur = self.ctrl & ~((1 << 2) | (1 << 3))
        self.ctrl = cur | (1 << 2)   # rising edge triggers 1-cycle sweep_reset pulse
        self.ctrl = cur

    def step_sweep(self):
        """Trigger EXACTLY ONE hardware frequency step (edge-detected in RTL)."""
        cur = self.ctrl & ~(1 << 3)
        self.ctrl = cur | (1 << 3)   # rising edge triggers 1-cycle step_sweep pulse
        self.ctrl = cur

    def read_last_result(self):
        """
        Read atomic CDC-synchronized snapshot from the last readout shot.
        Returns (i_val, q_val, state, soft_llr) with proper signed conversion.
        """
        def _s32(v):
            v &= 0xFFFFFFFF
            return v - 0x100000000 if (v & 0x80000000) else v

        raw_i = _s32(self.last_i)
        raw_q = _s32(self.last_q)
        raw_st = int(self.last_stat) & 0xFF
        state = raw_st & 0x03
        llr_u = (raw_st >> 4) & 0x0F
        soft_llr = llr_u - 16 if (llr_u & 0x8) else llr_u
        return raw_i, raw_q, state, soft_llr


class QtxFluxDrive(SocIP):
    """Driver for QICK 2.0 Fast Flux Pre-distortion IP (qtx_flux_predistort)."""
    bindto = ['QICK2:QICK2:qick2_flux_drive:1.0']

    def _init_config(self, description):
        self.REGISTERS = {
            'ctrl':            0x00,  # [0]=iir_en
            'one_minus_alpha': 0x04,  # signed 16b Q0.15
            'amp':             0x08,  # signed 16b Q2.13
            'dc_offset':       0x0C,  # signed 16b DAC LSB
        }

    def _init_firmware(self):
        self.ctrl = 0
        self.dc_offset = 0

    def set_iir(self, tau_cycles, amp, dc_offset=0, enable=True):
        """Configure real-time hardware exponential IIR pre-distortion + dynamic DC bias."""
        one_minus_alpha = 1.0 - np.exp(-1.0 / max(1e-6, float(tau_cycles)))
        self.one_minus_alpha = int(np.clip(np.round(one_minus_alpha * 32768), 0, 32767))
        self.amp = int(np.clip(np.round(float(amp) * 8192), -32768, 32767)) & 0xFFFF
        self.dc_offset = int(np.clip(int(dc_offset), -32768, 32767)) & 0xFFFF
        self.ctrl = 1 if enable else 0


class QtxXyDrive(SocIP):
    """Driver for QICK 2.0 0-Cycle Gapless XY + DRAG + Virtual-Z IP (qtx_gapless_xy)."""
    bindto = ['QICK2:QICK2:qick2_xy_drive:1.0']

    def _init_config(self, description):
        self.REGISTERS = {
            'env_addr':  0x00,
            'env_wdata': 0x04,
            'drag_beta': 0x08,
            'status':    0x0C,
        }

    def _init_firmware(self):
        self.drag_beta = 0

    def load_envelope(self, samples, start_addr=0):
        """Load 16-bit signed baseband envelope into XY BRAM."""
        arr = np.asarray(samples, dtype=np.int16)
        for i, val in enumerate(arr):
            self.env_addr = int(start_addr + i)
            self.env_wdata = int(val) & 0xFFFF


class QtxRoMuxSweep(SocIP):
    """Driver for QICK 2.0 Multi-Tone Readout Mux TX with Lockstep Hardware Sweep."""
    bindto = ['QICK2:QICK2:qick2_ro_mux:1.0']

    def _init_config(self, description):
        self.N_TONES = int(description.get('parameters', {}).get('N_TONES', 8))
        self.REGISTERS = {
            'ctrl':      0x00,  # [0]=tx_en, [1]=sweep_reset, [2]=step_sweep
            'tone_mask': 0x04,
            'tone_sel':  0x08,
            'tone_f0':   0x0C,
            'tone_df':   0x10,
            'tone_gain': 0x14,
        }

    def _init_firmware(self):
        self.ctrl = 0
        self.tone_mask = 0

    def config_tones(self, f0_words, dfreq_words, gains, mask=None, auto_scale=False):
        """
        Program per-tone f0, hardware sweep dfreq, and gain.
        Dynamically supports 1, 2, or up to 8 simultaneous tones via `mask` (bitmask)
        without re-flashing `.bit`. If `auto_scale=True`, scales gains by 1/N_active
        to prevent DAC clipping while maximizing 1-tone/2-tone dynamic range.
        """
        n = len(f0_words)
        if n > self.N_TONES:
            raise ValueError(f"Requested {n} tones, but hardware supports up to {self.N_TONES}")
        active_mask = ((1 << n) - 1) if mask is None else int(mask)
        n_active = max(1, bin(active_mask).count("1"))
        scale = (1.0 / n_active) if auto_scale else 1.0
        for k in range(n):
            self.tone_sel = k
            self.tone_f0 = int(f0_words[k]) & 0xFFFFFFFF
            self.tone_df = int(dfreq_words[k]) & 0xFFFFFFFF
            g = int(np.clip(np.round(gains[k] * scale), -32768, 32767))
            self.tone_gain = g & 0xFFFF
        self.tone_mask = active_mask
