"""Compiles one experiment that uses every function of the firmware, without a board.   usage: python tests/test_experiment.py [design.hwh ...]

7 XY channels, 8 flux channels with pre-distortion, the 8-tone readout on both ADCs (1c), active reset on each of the 8 readout
channels, and a hardware sweep. The program has to compile, fit into the tProc memories and load into the stand-in for the board.
"""
import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
sys.path[:0] = [os.path.join(HERE, ".."), HERE]
import fake_pynq

fake_pynq.install()
from qickv2.asm_v2 import AveragerProgramV2, QickSweep1D
from qickv2.qick import QickSoc

HWH = sys.argv[1:]
for n in ("1b", "1c"):
    built = [p for g in ("release/*.hwh", "top/top.gen/sources_1/bd/d_1/hw_handoff/d_1.hwh")
             for p in glob.glob(os.path.join(ROOT, "firmware", "projects", "qick2_216_" + n, *g.split("/")))]
    if not sys.argv[1:]:
        HWH += built[:1]
XY, MUX, FLUX = [0, 1, 2, 3, 5, 6, 7], 4, list(range(8, 16))


class Everything(AveragerProgramV2):
    def _initialize(self, cfg):
        self.declare_gen(ch=MUX, nqz=2, mux_freqs=cfg["freqs"], mux_gains=[1 / 8] * 8, ro_ch=cfg["match"])
        for ch, f in zip(cfg["ros"], cfg["freqs"]):
            self.declare_readout(ch=ch, length=0.5, freq=f, phase=0, gen_ch=MUX)
        self.add_pulse(ch=MUX, name="ro", style="const", length=1.0, mask=range(8))
        self.add_loop("amp", 11)
        for i, ch in enumerate(XY):
            self.declare_gen(ch=ch, nqz=2)
            self.add_gauss(ch=ch, name="g", sigma=0.01, length=0.04)
            self.add_pulse(ch=ch, name="pi%d" % ch, style="arb", envelope="g", freq=4800 + 50 * i, phase=0, gain=0.5)
            self.add_pulse(ch=ch, name="rabi%d" % ch, style="arb", envelope="g", freq=4800 + 50 * i, phase=0, gain=QickSweep1D("amp", 0, 1))
        for ch in FLUX:
            self.declare_gen(ch=ch, nqz=1)
            self.add_gauss(ch=ch, name="edge", sigma=0.01, length=0.04)
            self.add_pulse(ch=ch, name="z%d" % ch, style="flat_top", envelope="edge", gain=0.8, length=0.2)

    def readout(self, cfg):
        self.pulse(ch=MUX, name="ro", t=0)
        self.trigger(ros=cfg["ros"], pins=[0], t=0.3)

    def _body(self, cfg):
        self.readout(cfg)
        self.wait_auto(0.2)
        self.delay_auto(0.5)
        for i, ch in enumerate(cfg["ros"]):             # active reset: a pi pulse only for qubits that were found in |1>
            self.read_and_jump(ro_ch=ch, component="I", threshold=1000 + i, test="<", label="ground%d" % i)
            self.pulse(ch=XY[i % 7], name="pi%d" % XY[i % 7], t=0.05 * (i // 7))
            self.label("ground%d" % i)
        self.delay_auto(0.1)
        for ch in XY:
            self.pulse(ch=ch, name="rabi%d" % ch, t=0)
        for ch in FLUX:
            self.pulse(ch=ch, name="z%d" % ch, t=0.05)
        self.delay_auto(0.05)
        self.readout(cfg)


def main():
    for hwh in HWH:
        dual = "qick2_ro_select" in open(hwh, encoding="utf-8").read()
        soc = QickSoc(hwh, adc_sample_rates={1: 2150.4} if dual else None)
        ros = [i for i, r in enumerate(soc["readouts"]) if "pfb_port" in r]
        freqs = [5512.3, 5790.1, 6103.7, 6250.0, 6444.4, 6710.9, 7003.3, 7200.5] if dual else [6290.0 + 130 * i for i in range(8)]
        ports = [soc["readouts"][ch]["tproc_ch"] for ch in ros]
        if dual:
            for ch in ros[:4]:
                soc.set_readout_adc(ch, "12")
        assert [soc["readouts"][ch]["tproc_ch"] for ch in ros] == ports and len(set(ports)) == 8 and min(ports) >= 0
        for ch in FLUX:
            soc.set_flux_predistortion(ch, [(-0.02, 0.05), (-0.01, 1.0), (-0.005, 10.0)])
        soc.set_mux_edges(MUX, 0.0325)
        prog = Everything(soc, reps=100, final_delay=1.0, cfg=dict(ros=ros, freqs=freqs, match=[ros[0], ros[-1]] if dual else ros[0]))
        reads = [int(i["DST"]) for i in prog.prog_list if i.get("CMD") == "DPORT_RD"]
        assert reads == ports, "active reset reads the wrong channels: %s" % reads
        jumps = [i for i in prog.prog_list if i.get("CMD") == "JUMP" and i.get("IF") == "S"]
        assert len(jumps) == 8, jumps
        prog.load_envelopes(soc)
        prog.config_gens(soc)
        prog.config_readouts(soc)
        t = soc["tprocs"][0]
        used = {"pmem": len(prog.binprog["pmem"]), "wmem": len(prog.binprog["wmem"])}
        assert used["pmem"] <= t["pmem_size"] and used["wmem"] <= t["wmem_size"]
        print("ok  %s: 7 XY + 8 flux + 8-tone readout + 8x active reset + sweep; program %d of %d, waveforms %d of %d" % (
            "two ADCs" if dual else "one ADC", used["pmem"], t["pmem_size"], used["wmem"], t["wmem_size"]))
    assert "qick" not in sys.modules
    print("ALL PASSED")


if __name__ == "__main__":
    if not HWH:
        sys.exit("SKIPPED: no .hwh of qick2_216_1b or 1c found (proj.tcl and synth.tcl create it)")
    main()
