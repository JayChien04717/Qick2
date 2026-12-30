"""How to use the firmware qick2_216_1b with qickv2. No `import qick` is needed.

Without a board, on any PC: compiles all programs for the real design and loads them into a stand-in for the board
    python demo_qickv2_usage.py

On the ZCU216: runs one step, or several. The first time, use them in this order
    python demo_qickv2_usage.py --bit qick2_216_1b.bit info
    python demo_qickv2_usage.py --bit qick2_216_1b.bit loopback       cable from DAC port 4 through an attenuator to ADC port 6
    python demo_qickv2_usage.py --bit qick2_216_1b.bit dynamic        cable from DAC port 0 through an attenuator to ADC port 4
    python demo_qickv2_usage.py --bit qick2_216_1b.bit resonators
    python demo_qickv2_usage.py --bit qick2_216_1b.bit rabi flux --qubits 0,1,2 --save result.npz

The notebook qick2_216_1b_demo.ipynb runs the same steps one by one and plots the results.

Every --bit run downloads the bitstream, which sets all flux outputs to zero.
All numbers in QUBITS and CONFIG are placeholders: replace them with those of your chip.
"""
import argparse
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))

MUX = 4                         # generator of the readout tones. XY: generators 0-3 and 5-7, flux: 8-15
DYN = 0                         # dynamic readout on ADC port 4 (the second one is readout 9, ADC port 5)
STEPS = ["info", "loopback", "dynamic", "resonators", "rabi", "flux"]

# One line for each qubit, up to 7: there are 7 XY generators. Readout 8 is free. Frequencies in MHz, gains from 0 to 1.
# ro: readout channel (1-8). threshold: for active reset, in the units of prog.get_raw(); None switches the reset off.
# line: measured step response of the flux line, [(A, tau in us), ...] from flux_predist.fit_step_response(); [] is no correction.
QUBITS = [
    dict(ro=1, f_ro=6290.0, xy=0, f_xy=3600.0, pi_gain=0.5, flux=8, line=[], bias=0.0, threshold=None),
    dict(ro=2, f_ro=6420.0, xy=1, f_xy=3700.0, pi_gain=0.5, flux=9, line=[], bias=0.0, threshold=None),
    dict(ro=3, f_ro=6550.0, xy=2, f_xy=3800.0, pi_gain=0.5, flux=10, line=[], bias=0.0, threshold=None),
    dict(ro=4, f_ro=6680.0, xy=3, f_xy=3900.0, pi_gain=0.5, flux=11, line=[], bias=0.0, threshold=None),
    dict(ro=5, f_ro=6810.0, xy=5, f_xy=4700.0, pi_gain=0.5, flux=12, line=[], bias=0.0, threshold=None),
    dict(ro=6, f_ro=6940.0, xy=6, f_xy=4800.0, pi_gain=0.5, flux=13, line=[], bias=0.0, threshold=None),
    dict(ro=7, f_ro=7070.0, xy=7, f_xy=4900.0, pi_gain=0.5, flux=14, line=[], bias=0.0, threshold=None),
]

CONFIG = dict(
    ro_level=0.5,               # gains of all readout tones together. The mux does not scale: more than 1 is refused
    ro_edge=0.0325,             # rising and falling edge of the readout pulses, us
    ro_length=1.0,              # integration time, us
    adc_delay=0.5,              # from the readout pulse to the start of the integration, us: measure it with `loopback`
    sweep=(6280.0, 7240.0, 0.5),        # resonator search: from, to, step in MHz
    relax=200.0,                # time between shots, us
    reps=1000,
    points=51,                  # points of the rabi and flux sweeps
    flux_range=0.2,             # the flux sweep goes from minus this gain to plus this gain
    dyn_freq=900.0,             # tone for the test of the dynamic readout, MHz
)


class SettingsError(ValueError):
    """The settings do not fit the firmware."""


def import_qickv2(offline):
    """The stand-in for the board has to be in place before the drivers are imported."""
    global AveragerProgramV2, QickSweep1D, QickSoc, SweepStep, sweep_resonators
    if offline:
        sys.path.insert(0, os.path.join(HERE, "..", "tests"))
        import fake_pynq
        fake_pynq.install()
    from qickv2.asm_v2 import AveragerProgramV2, QickSweep1D
    from qickv2.qick import QickSoc
    from qickv2.resonator_sweep import SweepStep, sweep_resonators


def nyquist_zone(soc, ch, f):
    """Nyquist zone of a DAC for this frequency, and the frequency of the image that also leaves the DAC."""
    fs = soc["gens"][ch]["fs"]
    return (1 if f < fs / 2 else 2), fs - f


def check_readout(soc, qubits):
    """The ADC folds the readout band. Tones must keep away from the zone edges and from each other after folding."""
    ro = soc["readouts"][qubits[0]["ro"]]
    half = ro["fs"] / 2
    for q in qubits:
        if not 0.095 < q["f_ro"] / half % 1 < 0.905:
            raise SettingsError("readout tone %.1f MHz is too close to a multiple of %.2f MHz. Try another ADC rate: "
                                "2457.6, 2396.16, 2334.72, 2211.84 or 2150.4" % (q["f_ro"], half))
    seen = sorted((abs((q["f_ro"] + half) % (2 * half) - half), q["f_ro"]) for q in qubits)
    for (a, fa), (b, fb) in zip(seen, seen[1:]):
        if b - a < 40:
            raise SettingsError("readout tones %.1f and %.1f MHz are only %.1f MHz apart after sampling, 40 MHz are needed" % (fa, fb, b - a))


def connect(bit=None, hwh=None, adc_rate=None):
    """Start the board, or without `bit` the stand-in for it. This downloads the bitstream and sets all flux outputs to zero."""
    design = bit or hwh or os.path.join(HERE, "..", "..", "firmware", "projects", "qick2_216_1b", "release", "qick2_216_1b.hwh")
    if not os.path.exists(design):
        raise SettingsError("%s not found" % os.path.normpath(design))
    import_qickv2(bit is None)
    soc = QickSoc(design, adc_sample_rates={2: adc_rate} if adc_rate else None)
    if soc["gens"][MUX]["type"] != "axis_sg_mux8_v3" or soc["gens"][8]["type"] != "axis_flux_predist_v1":
        raise SettingsError("this example is for qick2_216_1b, but %s is another firmware" % design)
    return soc


# ---------------------------------------------------------------- programs

def make_programs():
    """The programs are written like any AveragerProgramV2 of QICK."""

    class Base(AveragerProgramV2):
        def declare_measurement(self, cfg):
            """1 to 8 readout tones, one readout channel for each of them."""
            qs = cfg["qubits"]
            self.declare_gen(ch=MUX, nqz=2, mux_freqs=[q["f_ro"] for q in qs], mux_gains=[cfg["ro_level"] / len(qs)] * len(qs), ro_ch=qs[0]["ro"])
            for q in qs:
                self.declare_readout(ch=q["ro"], length=cfg["ro_length"], freq=q["f_ro"], phase=0, gen_ch=MUX)
            # mask: which of the declared tones this pulse plays. Several pulses with different masks are allowed.
            self.add_pulse(ch=MUX, name="readout", style="const", length=cfg["adc_delay"] + cfg["ro_length"], mask=list(range(len(qs))))

        def declare_drive(self, cfg):
            for q in cfg["qubits"]:
                self.declare_gen(ch=q["xy"], nqz=nyquist_zone(self.soccfg, q["xy"], q["f_xy"])[0])
                self.add_gauss(ch=q["xy"], name="gauss", sigma=0.01, length=0.04, even_length=True)
                self.add_pulse(ch=q["xy"], name="pi%d" % q["xy"], style="arb", envelope="gauss", freq=q["f_xy"], phase=0, gain=q["pi_gain"])

        def measure(self, cfg):
            self.pulse(ch=MUX, name="readout", t=0)
            self.trigger(ros=[q["ro"] for q in cfg["qubits"]], t=cfg["adc_delay"])

        def active_reset(self, cfg):
            """Measure, then play a pi pulse only on the qubits found above their threshold."""
            qs = [q for q in cfg["qubits"] if q["threshold"] is not None]
            if not qs:
                return
            self.measure(cfg)
            self.wait_auto(0.2)                 # the result must have arrived before it is read
            self.delay_auto(0.4 + 0.1 * len(qs))        # the tProc decides one qubit after the other: about 0.1 us for each
            for q in qs:
                self.read_and_jump(ro_ch=q["ro"], component="I", threshold=int(round(q["threshold"])), test="<", label="ground%d" % q["ro"])
                self.pulse(ch=q["xy"], name="pi%d" % q["xy"], t=0)
                self.label("ground%d" % q["ro"])
            self.delay_auto(0.1)

    class Loopback(Base):
        """Readout pulse, recorded from the moment it is sent: shows when it arrives."""
        def _initialize(self, cfg):
            self.declare_measurement(dict(cfg, ro_length=cfg["ro_length"] + 2 * cfg["adc_delay"]))
            self.add_pulse(ch=MUX, name="short", style="const", length=cfg["ro_length"], mask=list(range(len(cfg["qubits"]))))

        def _body(self, cfg):
            self.pulse(ch=MUX, name="short", t=0)
            self.trigger(ros=[q["ro"] for q in cfg["qubits"]], t=0)

    class Dynamic(Base):
        """A dynamic readout gets its frequency from the tProc, in a configuration that is sent like a pulse."""
        def _initialize(self, cfg):
            xy, f = cfg["qubits"][0]["xy"], cfg["dyn_freq"]
            self.declare_gen(ch=xy, nqz=1)
            self.declare_readout(ch=DYN, length=2.0)
            self.add_readoutconfig(ch=DYN, name="tune", freq=f, phase=0, gen_ch=xy)
            self.add_pulse(ch=xy, name="tone", style="const", length=1.0, freq=f, phase=0, gain=0.5, ro_ch=DYN)
            self.send_readoutconfig(ch=DYN, name="tune", t=0)

        def _body(self, cfg):
            self.pulse(ch=cfg["qubits"][0]["xy"], name="tone", t=0)
            self.trigger(ros=[DYN], t=0)

    class Rabi(Base):
        """All selected qubits at once: XY pulse with swept gain, then the readout."""
        def _initialize(self, cfg):
            self.declare_measurement(cfg)
            self.add_loop("amp", cfg["points"])         # swept by the tProc, not by Python
            self.declare_drive(cfg)
            for q in cfg["qubits"]:
                self.add_pulse(ch=q["xy"], name="drive%d" % q["xy"], style="arb", envelope="gauss", freq=q["f_xy"], phase=0, gain=QickSweep1D("amp", 0, 1))

        def _body(self, cfg):
            self.active_reset(cfg)
            for q in cfg["qubits"]:
                self.pulse(ch=q["xy"], name="drive%d" % q["xy"], t=0)
            self.delay_auto(0.02)
            self.measure(cfg)

    class Flux(Base):
        """A pi pulse during a flux pulse with swept height: it stops working when the flux moves the qubit away."""
        def _initialize(self, cfg):
            self.declare_measurement(cfg)
            self.add_loop("amp", cfg["points"])
            self.declare_drive(cfg)
            for q in cfg["qubits"]:
                self.declare_gen(ch=q["flux"], nqz=1)   # the only zone with a DC output. Flux pulses have no freq and no phase
                self.add_cosine(ch=q["flux"], name="ramp", length=0.0325521, even_length=True)
                self.add_pulse(ch=q["flux"], name="flux%d" % q["flux"], style="flat_top", envelope="ramp", length=0.3,
                               gain=QickSweep1D("amp", -cfg["flux_range"], cfg["flux_range"]))

        def _body(self, cfg):
            for q in cfg["qubits"]:
                self.pulse(ch=q["flux"], name="flux%d" % q["flux"], t=0)
                self.pulse(ch=q["xy"], name="pi%d" % q["xy"], t=0.15)
            self.delay_auto(0.1)
            self.measure(cfg)

    return dict(loopback=Loopback, dynamic=Dynamic, rabi=Rabi, flux=Flux)


# ---------------------------------------------------------------- steps

class Demo:
    """All steps, for one set of settings. Make a new one after changing them; connect() is not needed again."""
    def __init__(self, soc, qubits, config, offline):
        check_readout(soc, qubits)
        self.soc, self.offline, self.cfg = soc, offline, dict(config, qubits=qubits)
        self.programs = make_programs()
        soc.set_mux_edges(MUX, config["ro_edge"])
        for q in qubits:                                # these settings stay until they are changed
            limit = soc.set_flux_predistortion(q["flux"], q["line"])["max_gain"]
            if config["flux_range"] + abs(q["bias"]) > limit:
                raise SettingsError("flux generator %d would saturate: at most %.3f with this correction" % (q["flux"], limit))
            soc.set_flux_dc(q["flux"], q["bias"])

    def compile(self, name, reps, relax):
        prog = self.programs[name](self.soc, reps=reps, final_delay=relax, cfg=self.cfg)
        t = self.soc["tprocs"][0]
        print("%-10s compiled: program %d of %d words, waveforms %d of %d" % (
            name, len(prog.binprog["pmem"]), t["pmem_size"], len(prog.binprog["wmem"]), t["wmem_size"]))
        if self.offline:
            prog.load_envelopes(self.soc)
            prog.config_gens(self.soc)
            prog.config_readouts(self.soc)
        return prog

    def info(self):
        print(self.soc)
        self.settings()

    def settings(self):
        for q in self.cfg["qubits"]:
            zone, image = nyquist_zone(self.soc, q["xy"], q["f_xy"])
            print("XY generator %d: %.1f MHz in Nyquist zone %d, image at %.1f MHz | flux generator %d: %s" % (
                q["xy"], q["f_xy"], zone, image, q["flux"], self.soc.get_flux_status(q["flux"])))
        print("readout mux: %s" % self.soc.get_mux_status(MUX))

    def trace(self, name, channels):
        prog = self.compile(name, reps=1, relax=10.0)
        if self.offline:
            return None
        iq = prog.acquire_decimated(self.soc, rounds=100)
        out = {}
        for i, ch in enumerate(channels):
            t, size = prog.get_time_axis(i), np.hypot(*np.asarray(iq[i]).T)
            print("readout %d: %.1f at most, arrives after %.3f us" % (ch, size.max(), t[np.argmax(size > size.max() / 2)]))
            out["time%d" % ch], out["iq%d" % ch] = t, iq[i]
        return out

    def loopback(self):
        return self.trace("loopback", [q["ro"] for q in self.cfg["qubits"]])

    def dynamic(self):
        return self.trace("dynamic", [DYN])

    def resonators(self):
        lo, hi, step = self.cfg["sweep"]
        kw, count = {}, []
        if self.offline:
            class NoData(SweepStep):
                def acquire(self, soc, progress=False):
                    self.config_gens(soc)
                    self.config_readouts(soc)
                    count.append(len(self.cfg["freqs"]))
                    return np.zeros((len(self.cfg["freqs"]), 1, 2))
            kw["program"] = NoData
        r = sweep_resonators(self.soc, np.arange(lo, hi, step), gain=self.cfg["ro_level"] / 8, delay=self.cfg["adc_delay"], **kw)
        if self.offline:
            print("%-10s compiled: %d frequencies in %d programs, up to %d tones at once" % ("resonators", len(r["freq"]), len(count), max(count)))
            return None
        size = np.abs(r["iq"])
        print("weakest signal at %.2f MHz. Plot abs(iq) against freq to find all resonators" % r["freq"][size.argmin()])
        return dict(freq=r["freq"], iq=r["iq"])

    def sweep(self, name, pulse):
        prog = self.compile(name, reps=self.cfg["reps"], relax=self.cfg["relax"])
        x = prog.get_pulse_param(pulse, "gain", as_array=True)
        if self.offline:
            return None
        iq = prog.acquire(self.soc)
        out = {"gain": x}
        for i, q in enumerate(self.cfg["qubits"]):
            out["iq%d" % q["ro"]] = iq[i][-1]           # the last readout of a shot; active reset adds one before it
            print("readout %d: I from %.2f to %.2f, Q from %.2f to %.2f" % ((q["ro"],) + tuple(f(v) for v in iq[i][-1].T for f in (np.min, np.max))))
        return out

    def rabi(self):
        return self.sweep("rabi", "drive%d" % self.cfg["qubits"][0]["xy"])

    def flux(self):
        out = self.sweep("flux", "flux%d" % self.cfg["qubits"][0]["flux"])
        for q in self.cfg["qubits"]:
            if self.soc.get_flux_status(q["flux"])["saturated"]:
                print("WARNING: flux generator %d was saturated" % q["flux"])
        return out


def main(argv=None):
    p = argparse.ArgumentParser(description="Example for the firmware qick2_216_1b", epilog="See the text at the top of this file.")
    p.add_argument("steps", nargs="*", metavar="step", help="%s (without --bit: all)" % ", ".join(STEPS))
    p.add_argument("--bit", help="bitstream on the ZCU216, with the .hwh file next to it. Without it nothing is measured")
    p.add_argument("--hwh", help="design to compile for when there is no board (default: the released qick2_216_1b)")
    p.add_argument("--qubits", default="0,1,2,3,4,5,6", help="lines of QUBITS to use, for example 0,2")
    p.add_argument("--adc-rate", type=float, help="ADC sampling rate in MSPS (default 2457.6)")
    p.add_argument("--save", help="write the data to this .npz file")
    a = p.parse_args(argv)
    if set(a.steps) - set(STEPS):
        p.error("unknown step %s, choose from %s" % (", ".join(sorted(set(a.steps) - set(STEPS))), ", ".join(STEPS)))
    if a.bit and not a.steps:
        p.error("choose what to run on the board: %s" % ", ".join(STEPS))
    try:
        soc = connect(a.bit, a.hwh, a.adc_rate)
        demo, data = Demo(soc, [QUBITS[int(i)] for i in a.qubits.split(",")], CONFIG, offline=a.bit is None), {}
    except SettingsError as e:
        p.error(str(e))
    for step in a.steps or STEPS:
        for k, v in (getattr(demo, step)() or {}).items():
            data["%s_%s" % (step, k)] = v
    if a.save and data:
        np.savez(a.save, **data)
        print("saved %s" % a.save)
    if a.bit is None:
        print("Nothing was measured: use --bit on the ZCU216.")


if __name__ == "__main__":
    main()
