"""
Driver for the slim 8-tone readout generator (firmware/ip/axis_sg_mux8_v3).
"""
import time
import numpy as np
from .generator import AbsMuxSignalGen


class AxisSgMux8V3(AbsMuxSignalGen):
    """
    8 tones with their own frequency, phase and gain, full speed, no DAC mixer, and one edge window for all pulses.

    Tones are declared and pulsed like those of axis_sg_mux8_v1, with one difference: the tones are added without any
    scaling. The gains of the tones that play together must not add up to more than 1 (checked when a pulse is added).
    The register map is at the top of axis_sg_mux8_v3.v.
    """
    bindto = ['QICK2:QICK2:axis_sg_mux8_v3:1.0',
              'QICK2:QICK2:qick2_sg_mux8:1.0']      # name in bitstreams built before 2026-12-28
    HAS_MIXER = False
    HAS_GAIN = True
    HAS_PHASE = True
    B_DDS = 32
    B_PHASE = 32
    N_TONES = 8

    SAMPS_PER_CLK = 16
    MAX_EDGE = 64       # clocks

    def _init_config(self, description):
        super()._init_config(description)
        self.REGISTERS.update({'ramp_reg': 25, 'win_addr_reg': 26, 'win_data_reg': 27, 'status_reg': 28, 'id_reg': 29})

    def _init_firmware(self):
        if int(self.id_reg) != 0x4D583810:
            raise RuntimeError("%s: ID register is 0x%08x, expected 0x4d583810. The .bit and .hwh files do not belong together."
                               % (self['fullpath'], int(self.id_reg)))
        self.ramp_reg = 0
        self.set_tones_int([])

    def update(self):
        """Apply frequencies, phases, gains and edge length together, and wait until the DAC clock domain took them."""
        super().update()
        for _ in range(100):
            if int(self.status_reg) & 2:
                return
            time.sleep(1e-4)
        raise RuntimeError("%s did not take the new settings. Is the DAC clock running?" % (self['fullpath']))

    def set_edges(self, length, shape='cosine'):
        """See QickSoc.set_mux_edges()."""
        clocks = int(round(length * self['f_fabric']))
        if not 0 <= clocks <= self.MAX_EDGE:
            raise ValueError("the pulse edges can be 0 to %.4f us long, got %g us" % (self.MAX_EDGE / self['f_fabric'], length))
        n = clocks * self.SAMPS_PER_CLK
        if isinstance(shape, str):
            if shape != 'cosine':
                raise ValueError("edge shape must be 'cosine' or a list of values, got %r" % (shape))
            w = np.sin(np.pi / 2 * (np.arange(n) + 0.5) / max(n, 1)) ** 2
        else:
            w = np.asarray(shape, float)
            if w.shape != (n,) or (n and (w.min() < 0 or w.max() > 1)):
                raise ValueError("the edge shape needs %d values between 0 and 1 for %d clocks" % (n, clocks))
        w = np.minimum(np.round(65536 * w), 65535).astype(np.int64)
        self.win_addr_reg = 0
        for v in w[0::2] | w[1::2] << 16:
            self.win_data_reg = v
        self.ramp_reg = clocks
        self.update()
        return clocks / self['f_fabric']

    def get_status(self):
        """See QickSoc.get_mux_status()."""
        return {'edge': int(self.ramp_reg) / self['f_fabric'], 'saturated': bool(int(self.status_reg) & 1)}
