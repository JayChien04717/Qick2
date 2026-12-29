# qick2_216_1c：第二顆 ADC（Phase 1c，已封存）

> [!NOTE]
> **已封存／不列入主線（v3.4，2026-12-27）**：已決定維持**單一 ADC（`Tile 2 blk 2`）**，不啟用第二顆 ADC `Tile 1`、第二組 PFB 與 `qick2_ro_select`。主線請看 [`qick2_216_1b`](../qick2_216_1b/README.md) 與 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md)。本文件僅保留先前的合成與離線模擬紀錄。

以 [`qick2_216_1b`](../qick2_216_1b/README.md) 為底，加入第二個 ADC tile 和第二組 8 通道 PFB，讓 8 組 readout buffer 各自選擇用哪一顆 ADC。

**第二顆 ADC 是選用的。** 開機預設全部用 ADC B，行為和 1b、官方一樣。只有 resonator 落在單顆 ADC 收不到的空隙，或需要更好的 SNR 時，才接第二顆：

| 設定 | ADC A／B 取樣率 | 同時涵蓋 | 狀態 |
| :--- | :--- | :--- | :--- |
| 一顆 | 不用／`2.4576 GSPS` | `5.5–7.5 GHz`，扣掉 `6.02–6.27`、`7.25–7.50` | 開機預設 |
| **W（建議預設）** | `2.33472`／`2.4576` | **`5.5–7.5 GHz` 全部**（可容納 `1.3 GHz` 跨距漂移；共同格點約 `174.0 Hz`） | 計算完成，未測試 |
| L（選用） | `2.1504`／`2.4576` | `5.48–7.25 GHz`（Zone 6） | 離線測試通過 |
| H（選用） | `2.33472`／`2.21184` | `5.95–7.63 GHz`（Zone 6／7） | 離線測試通過 |

L、H 都是 ADC A 收低頻段、ADC B 收高頻段，類比接線不用對調。規格見 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md) 第 3.2 節。

| | ADC B（原有） | ADC A（新增） |
| :--- | :--- | :--- |
| RFDC 輸入 | Tile 2，block 2（`vin22`） | Tile 1，block 2（`vin12`） |
| QICK 裡的名稱 | `"22"` | `"12"` |
| 參考時脈 | CLK104 直接供應 `245.76 MHz` | 由 Tile 2 轉送，再用自己的 PLL 倍頻 |
| 建置時的取樣率（可用軟體調低） | `2.4576 GSPS` | `2.33472 GSPS` |
| PFB | `axis_pfb_readout_v4_0` | `axis_pfb_readout_v4_1` |

[`qick2_ro_select`](../../ip/qick2_ro_select/README.md) 在兩組 PFB 與 8 組 buffer 之間。參考時脈的轉送方式和官方 `rfbv2_standard` 相同。

## 建置

在這個資料夾執行。1a、1b 的腳本與約束檔直接沿用，本階段新增的約束在 `timing_1c.xdc`。

```bash
vivado -mode batch -source proj.tcl
vivado -mode batch -source synth.tcl -tclargs 2
vivado -mode batch -source report.tcl                  # 要看到 @@SYNTH_GATE PASS
python ../qick2_216_1a/check_hwh.py <d_1.hwh>
vivado -mode batch -source impl.tcl                    # 時序或繞線沒過就不輸出 .bit
```

## 結果（2026-12-27，Vivado 2023.1）

**合成關卡通過，還沒有繞線，也沒有 `.bit`。** 布局前的時序只是估計，不代表繞線會過。

| | 1c（合成後） | 1b（合成後） |
| :--- | :---: | :---: |
| DSP | 2,001（46.8%） | 1,772（41.5%） |
| BRAM | 699.5（64.8%） | 683.5（63.3%） |
| LUT／FF | 202,451（47.6%）／316,686（37.2%） | 186,292（43.8%）／290,354（34.1%） |
| `RFADC1_CLK`（ADC A）setup 估計 | `+2.018 ns` | — |
| `RFADC2_CLK`（ADC B）setup 估計 | `+1.490 ns` | `+1.490 ns` |
| `RFDAC1_CLK` setup 估計（mux 所在的 tile，最緊） | `+0.492 ns` | `+0.492 ns` |

- 所有時脈的 setup 估計都是正值，critical CDC 沒有新的項目，沒有意外缺時脈的暫存器。
- `.hwh` 的時脈檢查 25 項全部通過；8 組離線測試全部通過（下方 fig3）。
- **繞線前要補齊的 v3.3 項目**（見 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md) 6.3 節）：(1) `N_BUF/N_WGT` 加大到 `10/12`（PFB `26.7 µs`、`dyn` `13.3 µs`）；(2) 補上第 2 路 `axis_dyn_readout_v1`；(3) 8 路 flux `N=9 → 11`（`8.33 µs`）；(4) XY `≥ 2 µs`（Tile 1 `N=10`、Tile 0 `N=10` 或 `11`）；(5) Tile 0 升級 `9.58464 GSPS`（確保 `2.5–4.31 GHz` 無鏡像落入 `2.5–5.0 GHz`）；(6) 完成模式 W 驅動與 RTL 測試。改完要重跑合成與離線測試。

## 模擬紀錄

下面兩張是 Python 畫的（離線計算與測試輸出），不是 Vivado 截圖，也不是上板量測。

| 圖 | 內容 | 資料來源 |
| :--- | :--- | :--- |
| [fig2](./fig/fig2_resonator_sweep.png) | 軟體掃頻找到 8 個 resonator，誤差不超過 0.25 MHz | 算出來的線路，頻率取自驅動寫入的暫存器 |
| [fig3](./fig/fig3_test_record.png) | 8 組離線測試的輸出文字 | 2026-12-27 在電腦上執行 |

- PFB 的 RTL 模擬（xsim）：兩種設定共 32 個 tone 都降到直流，殘留波動最高 `−52.9 dB`。1c 已封存，沒有另外截圖；同一顆 PFB 的 Vivado 波形見[主線 1b 的 8-tone readout](../../vivado_sim/fig/pfb_1_eight_tones.png)。
- Vivado 截圖：[ADC 切換](../../vivado_sim/fig/sel_2_at_the_switch.png)。Python 計算：[flux 擬合與校正前後](../../ip/axis_flux_predist_v1/fig/fig1_fit_correction.png)。

## 用 Python 控制

```python
# 設定 H（偏高頻）：A 看 5.95-6.89 GHz，B 看 6.75-7.63 GHz。設定 L 用 {1: 2150.4, 2: 2457.6}。
soc = QickSoc("release/qick2_216_1c.bit", adc_sample_rates={1: 2334.72, 2: 2211.84})
for ch in (1, 2):                               # 這兩個 readout 通道改用 ADC A
    soc.set_readout_adc(ch, "12")

class Readout(QickV2Program):
    def _initialize(self, cfg):
        freqs = [6103.7, 6450.0, 7203.3, 7588.8]
        # ro_ch 給一個清單，每顆 ADC 各列一個通道，tone 頻率才會同時對齊兩顆 ADC
        self.declare_gen(ch=4, nqz=2, mux_freqs=freqs, mux_gains=[0.25] * 4, ro_ch=[1, 3])
        for ch, f in zip([1, 2, 3, 4], freqs):
            self.declare_readout(ch=ch, length=1.0, freq=f, phase=0, gen_ch=4)
        self.add_pulse(ch=4, name="ro", style="const", length=1.0, mask=[0, 1, 2, 3])

    def _body(self, cfg):
        self.pulse(ch=4, name="ro", t=0)
        self.trigger(ros=[1, 2, 3, 4], t=0.3)
```

初期找 resonator 用軟體掃頻，會自動分配 tone 並切換 ADC：

```python
from qickv2.resonator_sweep import sweep_resonators
r = sweep_resonators(soc, np.arange(5960, 7620, 0.5), bands={"12": (5950, 6890), "22": (6750, 7630)})
plt.plot(r["freq"], abs(r["iq"]))               # 看振幅找 resonator；各點之間的相位不連續
```

**注意：**

- **先設定 ADC，再建立程式。** `set_readout_adc()` 會改變該通道的取樣率等設定；用 Pyro 遠端連線時要重新取得 `soccfg`。
- **`ro_ch` 要用清單。** 只寫一個通道時，另一顆 ADC 的頻率會差一點點，相位會隨時間漂移。
- `soc.get_readout_adc_status(ch)` 可以檢查 ADC A 的資料有沒有進來、有沒有掉樣本。
- **兩顆 ADC 的 trigger 時間要分開校正**，ADC A 的路徑比較長。
- 切換設定要重新初始化 `QickSoc`。

不需要板子的檢查：`python python/tests/test_adc_1c.py`。
