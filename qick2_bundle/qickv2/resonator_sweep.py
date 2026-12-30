"""Finds readout resonators: steps the readout tones over a frequency range from software (docs/DESIGN_PLAN.md, section 3.3)."""
import numpy as np

from .asm_v2 import AveragerProgramV2
from .qick_asm import QickConfig

MARGIN = 0.095           # part of a Nyquist zone, at each end, where the filter in front of the ADC cannot separate the image (10%, rounded)


class SweepStep(AveragerProgramV2):
    """All tones of one step: one readout channel for each tone."""
    def _initialize(self, cfg):
        self.declare_gen(ch=cfg['gen_ch'], nqz=2, mux_freqs=cfg['freqs'], mux_gains=[cfg['gain']] * len(cfg['freqs']), ro_ch=cfg['ro_chs'][0])
        for ch, f in zip(cfg['ro_chs'], cfg['freqs']):
            self.declare_readout(ch=ch, length=cfg['length'], freq=f, phase=0, gen_ch=cfg['gen_ch'])
        self.add_pulse(ch=cfg['gen_ch'], name="tones", style="const", length=cfg['settle'] + cfg['length'], mask=list(range(len(cfg['freqs']))))

    def _body(self, cfg):
        self.pulse(ch=cfg['gen_ch'], name="tones", t=0)
        self.trigger(ros=cfg['ro_chs'][:len(cfg['freqs'])], t=cfg['delay'] + cfg['settle'])


def split(freqs, n_max, separation):
    """Divide sorted frequencies into steps with as many tones as possible, all at least `separation` apart."""
    for n in range(min(n_max, len(freqs)), 0, -1):
        parts = np.array_split(freqs, n)
        steps = [np.array([p[i] for p in parts if i < len(p)]) for i in range(len(parts[0]))]
        if all(np.diff(s).min(initial=np.inf) >= separation for s in steps):
            return steps


def sweep_resonators(soc, freqs, bands=None, gain=1 / 8, length=5.0, settle=1.0, delay=0.3, reps=100, relax=1.0, progress=False,
                     program=SweepStep):
    """Measure the readout line at these frequencies, up to 8 at a time.

    Use the magnitude to find resonators. The phase is not continuous from one frequency to the next.
    Do not run this while another program is running: it selects the ADC of the readout channels, and puts it back at the end.

    Parameters
    ----------
    soc : QickSoc
    freqs : list of float
        frequencies in MHz
    bands : dict or None
        For firmware with two ADCs: the range in MHz that the band-pass filter in front of each ADC lets through,
        for example {"12": (5480, 6340), "22": (6270, 7250)}. Not needed for a single ADC.
    gain : float
        gain of each tone. It is the same in all steps, so that all points can be compared; at most 1/8 with 8 tones
    length, settle, delay : float
        readout length, time for the resonator to respond, and delay of the readout line, in us
    reps : int
        averages at each frequency
    relax : float
        time between shots in us

    Returns
    -------
    dict
        freq: exact frequencies in MHz, sorted. iq: complex amplitude at each of them. adc: the ADC that measured it.
    """
    freqs = np.unique(np.asarray(freqs, float))
    cfg = QickConfig(soc.get_cfg())
    gen_ch = [i for i, g in enumerate(cfg['gens']) if 'n_tones' in g][0]
    ro_chs = [i for i, r in enumerate(cfg['readouts']) if 'pfb_port' in r]
    before = [cfg['readouts'][ch]['adc'] for ch in ro_chs]
    adcs = cfg['readouts'][ro_chs[0]].get('adc_choices', [before[0]])
    if bands is None:
        if len(adcs) > 1:
            raise RuntimeError("this firmware has ADCs %s: give the band of the filter in front of each of them" % " and ".join(adcs))
        bands = {adcs[0]: (freqs[0], freqs[-1])}
    if set(bands) - set(adcs):
        raise RuntimeError("bands are given for ADC %s, but this firmware has %s" % (", ".join(sorted(set(bands) - set(adcs))), ", ".join(adcs)))
    todo = np.ones(len(freqs), bool)
    plan = []
    for adc, (lo, hi) in sorted(bands.items(), key=lambda b: b[1]):
        mine = todo & (freqs >= lo) & (freqs <= hi)
        todo &= ~mine
        plan.append((adc, freqs[mine]))
    if todo.any():
        raise RuntimeError("%d frequencies from %.1f to %.1f MHz are outside the bands of all ADCs" % (todo.sum(), freqs[todo][0], freqs[todo][-1]))

    found = []
    try:
        for adc, points in plan:
            if not len(points):
                continue
            if len(adcs) > 1:
                for ch in ro_chs:
                    soc.set_readout_adc(ch, adc)
                cfg = QickConfig(soc.get_cfg())
            ro = cfg['readouts'][ro_chs[0]]
            place = points / (ro['fs'] / 2) % 1
            bad = points[(place < MARGIN) | (place > 1 - MARGIN)]
            if len(bad):
                raise RuntimeError("%.1f MHz is too close to a multiple of half the sampling rate of ADC %s (%.2f MHz): choose another rate"
                                   % (bad[0], adc, ro['fs']))
            for tones in split(points, len(ro_chs), 2 * ro['f_dds']):
                if gain * len(tones) > 1:
                    raise RuntimeError("gain %.3f is too high for %d tones, use at most %.3f" % (gain, len(tones), 1 / len(tones)))
                prog = program(cfg, reps=reps, final_delay=relax, cfg=dict(
                    gen_ch=gen_ch, ro_chs=ro_chs, freqs=[float(f) for f in tones], gain=gain, length=length, settle=settle, delay=delay))
                data = prog.acquire(soc, progress=progress)
                exact = [t['freq_rounded'] for t in prog.gen_chs[gen_ch]['mux_tones']]
                found += [(f, complex(*data[i][0]), adc) for i, f in enumerate(exact)]
    finally:
        if len(adcs) > 1:
            for ch, adc in zip(ro_chs, before):
                soc.set_readout_adc(ch, adc)
    found.sort(key=lambda p: p[0])
    return {'freq': np.array([p[0] for p in found]), 'iq': np.array([p[1] for p in found]), 'adc': [p[2] for p in found]}
