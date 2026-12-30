"""
Driver for the readout selector (firmware/ip/qick2_ro_select).
"""
from qickv2.ip import SocIP


class Qick2RoSelect(SocIP):
    """
    Connects each of 8 readout buffers to one of two filter banks, which can run at different ADC sampling rates.
    The register map is at the top of qick2_ro_select.v. Use QickSoc.set_readout_adc(), which also updates the configuration.
    """
    bindto = ['QICK2:QICK2:qick2_ro_select:1.0']

    def _init_config(self, description):
        self.REGISTERS = {'sel_reg': 0, 'status_reg': 1, 'id_reg': 2}
        super()._init_config(description)

    def _init_firmware(self):
        if int(self.id_reg) != 0x524F5301:
            raise RuntimeError("%s: ID register is 0x%08x, expected 0x524f5301. The .bit and .hwh files do not belong together."
                               % (self['fullpath'], int(self.id_reg)))
        self.sel_reg = 0
        self.status_reg = 0

    def select(self, port, a):
        """Connect output port to input 'sa' (a=True) or 'sb'. Clears the status."""
        self.sel_reg = int(self.sel_reg) & ~(1 << port) | int(bool(a)) << port
        self.status_reg = 0

    def get_status(self):
        s = int(self.status_reg)
        return {'lost': bool(s & 1), 'receiving': bool(s & 2)}
