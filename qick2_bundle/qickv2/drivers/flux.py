"""
Driver for the DC flux generator with pre-distortion (firmware/ip/axis_flux_predist_v1).
"""
import time
import numpy as np
from .generator import AbsArbSignalGen, AbsPulsedSignalGen
from .. import flux_predist


class AxisFluxPredistV1(AbsArbSignalGen, AbsPulsedSignalGen):
    """
    Flux generator: real envelope, gain, pre-distortion of up to N_FAST + N_SLOW exponentials, DC bias.
    There is no DDS and no mixer. The register map is at the top of axis_flux_predist_v1.v.

    CTRL_REG
    * bit 0 : enable the pre-distortion
    * bit 1 : clear the pole states (only while the output is idle)
    * bit 2 : clear the saturation flag
    Every write to CTRL_REG makes the coefficients and the DC bias written before it take effect together.
    """
    bindto = ['QICK2:QICK2:axis_flux_predist_v1:1.0',
              'QICK2:QICK2:qick2_flux_predist:1.0']      # name in bitstreams built before 2026-12-28
    HAS_MIXER = False
    HAS_DDS = False
    HAS_GAIN = True
    COMPLEX_ENVELOPE = False
    SAMPS_PER_CLK = 8

    def _init_config(self, description):
        par = description['parameters']
        self.cfg['maxlen'] = 2**int(par['N']) * self.SAMPS_PER_CLK
        self.cfg['n_fast'] = int(par['N_FAST'])
        self.cfg['n_slow'] = int(par['N_SLOW'])
        self.REGISTERS = {'ctrl_reg': 0, 'start_addr_reg': 1, 'we_reg': 2, 'dc_reg': 3, 'status_reg': 4, 'id_reg': 5}
        super()._init_config(description)

    def _init_firmware(self):
        want = 0x46580100 | self['n_fast'] << 4 | self['n_slow']
        if int(self.id_reg) != want:
            raise RuntimeError("%s: ID register is 0x%08x, expected 0x%08x. The .bit and .hwh files do not belong together."
                               % (self['fullpath'], int(self.id_reg), want))
        # The bias and the pre-distortion are left alone: downloading the bitstream clears them,
        # and connecting to a running system must not move the qubits.
        self.we_reg = 0
        self.start_addr_reg = 0

    def _update(self, ctrl):
        """Make the values written so far take effect, and check that the DAC clock domain took them."""
        self.ctrl_reg = ctrl
        for _ in range(100):
            if int(self.status_reg) & 2:
                return
            time.sleep(1e-4)
        raise RuntimeError("%s did not take the new settings. Is the DAC clock running?" % (self['fullpath']))

    def set_nyquist(self, nqz):
        if nqz != 1:
            raise RuntimeError("flux generator %d must use nqz=1: the mix mode of nqz=2 has no DC output" % (self.ch))
        super().set_nyquist(nqz)

    def set_predistortion(self, line, clear=False):
        """See QickSoc.set_flux_predistortion()."""
        fs = self['f_fabric'] * self.SAMPS_PER_CLK
        poles = flux_predist.inverse_poles(line or [])
        fast, slow = flux_predist.split_poles(poles, self['n_fast'], self['n_slow'])
        writes = flux_predist.register_writes([flux_predist.fast_coefs(fs, *p) for p in fast],
                                              [flux_predist.slow_coefs(fs, *p) for p in slow], self['n_fast'], self['n_slow'])
        for addr, value in writes:
            self.mmio.array[addr] = np.uint32(value)
        self._update(int(bool(poles)) | (2 if clear else 0) | 4)
        return {'fast': fast, 'slow': slow, 'max_gain': flux_predist.max_gain(poles)}

    def set_dc(self, dc):
        """See QickSoc.set_flux_dc()."""
        if abs(dc) > 1:
            raise ValueError("the flux bias must be between -1 and 1, got %g" % (dc))
        self.dc_reg = int(round(dc * self.MAXV)) & 0xFFFF
        self._update(int(self.ctrl_reg) & 1 | 4)

    def get_status(self):
        """See QickSoc.get_flux_status()."""
        dc = int(self.dc_reg) & 0xFFFF
        return {'predistortion': bool(int(self.ctrl_reg) & 1),
                'dc': (dc - (1 << 16) if dc >> 15 else dc) / self.MAXV,
                'saturated': bool(int(self.status_reg) & 1)}
