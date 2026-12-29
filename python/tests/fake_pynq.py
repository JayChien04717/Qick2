"""Stand-in for PYNQ, xrfdc and the board, so that QickSoc can be started on any PC from a .hwh file.

install() must run before qickv2.qick is imported. Every register of every IP block is a plain array;
soc.<block>.mmio.log lists the writes, and dma.sent the data sent by a DMA. Nothing here simulates the hardware itself.
"""
import os
import sys
import types
import xml.etree.ElementTree as ET
import numpy as np

DRIVERS = {}


class Regs(np.ndarray):
    """Register array that remembers the writes to it."""
    def __setitem__(self, k, v):
        super().__setitem__(k, v)
        if isinstance(k, (int, np.integer)):
            self.log.append((int(k), int(v)))


class MMIO:
    def __init__(self, size):
        self.length = size
        self.array = np.zeros(size // 4, np.uint32).view(Regs)
        self.array.log = self.log = []

    def read(self, offset=0):
        return int(self.array[offset // 4])

    def write(self, offset, value):
        self.array[offset // 4] = np.uint32(value)


class Bound(type):
    def __init__(cls, name, bases, d):
        super().__init__(name, bases, d)
        for vlnv in d.get("bindto", []):
            DRIVERS[vlnv] = cls


class DefaultIP(metaclass=Bound):
    def __init__(self, description):
        self.description = description
        self.mmio = MMIO(description["addr_range"])
        PRESET.get(description["type"], lambda ip: None)(self)

    def read(self, offset=0):
        return self.mmio.read(offset)

    def write(self, offset, value):
        self.mmio.write(offset, value)


def _flux(ip):
    par = ip.description["parameters"]
    ip.mmio.array[5] = 0x46580100 | int(par["N_FAST"]) << 4 | int(par["N_SLOW"])
    ip.mmio.array[4] = 2            # updates are taken at once
    ip.mmio.log.clear()


def _mux(ip):
    ip.mmio.array[29] = 0x4D583810
    ip.mmio.array[28] = 2


def _ro_select(ip):
    ip.mmio.array[2] = 0x524F5301


PRESET = {"QICK2:QICK2:axis_flux_predist_v1:1.0": _flux, "QICK2:QICK2:axis_sg_mux8_v3:1.0": _mux,
          "QICK2:QICK2:qick2_flux_predist:1.0": _flux, "QICK2:QICK2:qick2_sg_mux8:1.0": _mux,      # older bitstreams
          "QICK2:QICK2:qick2_ro_select:1.0": _ro_select}


class Channel:
    def __init__(self, sent):
        self.sent = sent
        self.transferred = 0

    def transfer(self, buf, start=0, nbytes=0):
        self.sent.append(np.array(buf).tobytes()[:nbytes or None])
        self.transferred = nbytes

    def wait(self):
        pass


class DMA(DefaultIP):
    bindto = ["xilinx.com:ip:axi_dma:7.1"]

    def __init__(self, description):
        super().__init__(description)
        self.sent = []
        self.sendchannel, self.recvchannel = Channel(self.sent), Channel([])


class Obj:
    def __init__(self, **kw):
        self.__dict__.update(kw)


def pll_settings(kind, ref, fs):
    """Reference and dividers for this sampling rate. VCO ranges are those of a Gen 3 device in XRFdc_SetPLLConf()."""
    lo, hi, first = (7800, 13800, [1, 2, 3]) if kind == "DAC" else (8500, 13200, [2, 3])
    for m in first + list(range(4, 66, 2)):
        n = int(round(fs * m / ref))
        if lo <= n * ref <= hi and abs(n * ref / m - fs) < 1e-3:
            return {"RefClkFreq": ref, "RefClkDivider": 1, "FeedbackDivider": n, "OutputDivider": m}
    raise RuntimeError("the PLL cannot make %f MHz from %f MHz" % (fs, ref))


class Tile(Obj):
    def DynamicPLLConfig(self, source, ref_clk_freq, samp_rate):
        assert source == 1
        self.PLLConfig = pll_settings(self.kind, ref_clk_freq, samp_rate)


class RFdc(DefaultIP):
    """Tiles and blocks with the settings that are in the .hwh file."""
    def __init__(self, description):
        super().__init__(description)
        par = description["parameters"]

        def tiles(kind):
            out = []
            for t in range(4):
                key = "C_%s%d_" % (kind, t)
                fs, ref = float(par[key + "Sampling_Rate"]) * 1000, float(par["C_DAC%d_Refclk_Freq" % t])
                rate = "Interpolation" if kind == "DAC" else "Decimation"
                blocks = [Obj(NyquistZone=1, InterpolationFactor=int(par["C_%s_%s_Mode%d%d" % (kind, rate, t, b)]),
                              DecimationFactor=int(par["C_%s_%s_Mode%d%d" % (kind, rate, t, b)]), DataPathMode=1,
                              MixerSettings={"MixerType": 1, "Freq": 0, "FineMixerScale": 0}) for b in range(4)]
                pll = pll_settings(kind, ref, fs) if par[key + "Enable"] == "1" else None
                out.append(Tile(kind=kind, PLLConfig=pll, blocks=blocks, PLLLockStatus=2))
            return out
        self.dac_tiles, self.adc_tiles = tiles("DAC"), tiles("ADC")


class Overlay:
    def __init__(self, bitfile, download=False, ignore_version=False):
        root = ET.parse(os.path.splitext(bitfile)[0] + ".hwh").getroot()
        self.parser = Obj(root=root)
        ranges = {}
        for m in root.iter("MEMRANGE"):
            ranges[m.get("INSTANCE")] = int(m.get("HIGHVALUE"), 16) - int(m.get("BASEVALUE"), 16) + 1
        self.ip_dict, self._ip = {}, {}
        for m in root.findall("./MODULES/MODULE"):
            path = m.get("FULLNAME").lstrip("/")
            size = ranges.get(path) or ranges.get(m.get("INSTANCE"))
            if size is None or m.get("MODTYPE") in ("zynq_ultra_ps_e", "ddr4"):
                continue
            self.ip_dict[path] = {"fullpath": path, "type": m.get("VLNV"), "addr_range": size, "phys_addr": 0,
                                  "parameters": {p.get("NAME"): p.get("VALUE") for p in m.findall("./PARAMETERS/PARAMETER")},
                                  "driver": DRIVERS.get(m.get("VLNV"), DefaultIP)}

    def download(self):
        pass

    def __getattr__(self, name):
        if name.startswith("_") or name == "ip_dict":
            raise AttributeError(name)
        return self._find(name)

    def _find(self, path):
        if path in self._ip:
            return self._ip[path]
        if path in self.ip_dict:
            self._ip[path] = self.ip_dict[path]["driver"](self.ip_dict[path])
            return self._ip[path]
        if any(k.startswith(path + "/") for k in self.ip_dict):
            return Hierarchy(self, path)
        raise AttributeError(path)


class Hierarchy:
    def __init__(self, soc, path):
        self._soc, self._path = soc, path

    def __getattr__(self, name):
        if name == "ddr4_0":        # the DDR4 memory itself
            return Obj(mmio=Obj(array=np.zeros(1024, np.uint32), length=2**32))
        return self._soc._find(self._path + "/" + name)


def install():
    def module(name, **kw):
        m = sys.modules[name] = types.ModuleType(name)
        m.__dict__.update(kw)
        return m
    module("pynq", DefaultIP=DefaultIP)
    module("pynq.overlay", DefaultIP=DefaultIP, Overlay=Overlay)
    module("pynq.buffer", allocate=lambda shape, dtype: np.zeros(shape, dtype))
    module("xrfdc", RFdc=RFdc, MIXER_TYPE_FINE=2, MIXER_SCALE_AUTO=0, MIXER_SCALE_1P0=1, MIXER_SCALE_0P7=2, CLK_SRC_PLL=1)
    module("xrfclk")
    module("qickv2.board_utils", read_dac_avtt=lambda: 2.5, set_dac_avtt=lambda v: None)
    try:
        import tqdm.auto            # noqa: F401
    except ModuleNotFoundError:
        module("tqdm.auto", tqdm=lambda x, *a, **kw: x)
        module("tqdm", auto=sys.modules["tqdm.auto"])
    os.environ.setdefault("BOARD", "ZCU216")
