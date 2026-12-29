# qick2_216_1a：v24 換上 8 路 DC flux（Phase 1a）

> 和官方 `rfbv2_standard` 的完整對照見 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md) 1.1 節。這版沿用 v24 縮小過的參數（PFB 256 點、`dyn_readout` 1 路、flux `2.08 µs`、XY `1.04 µs`、舊 mux），只作為里程碑；全部 v3.4 升級項目（**維持單一 ADC**，`N_BUF/N_WGT=10/12`、`2× dyn_readout`、flux `N=11` `8.33 µs`、XY `≥ 2 µs`、Tile 0 `9.58464 GSPS`）統一在主線 **`1b`** 做（計畫 6.3 節）。

以 `v24/mux8_7864_n9_pfb226_weight` 的 Block Design 為底，把 8 顆 `axis_sg_int4_v2` 換成 [`axis_flux_predist_v1`](../../ip/axis_flux_predist_v1/README.md)。規格見 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md) 第 2、5、7 節，改動清單見[文件 10](../../../docs/10_zcu216_16dac_qick2_floorplan.md)。

## 時脈

| 時脈 | 頻率 | 用途 |
| :--- | :--- | :--- |
| `clk_dac0` | 491.52 MHz | XY ×4（Tile 0） |
| `clk_dac1` | 491.52 MHz | mux ×1、XY ×3（Tile 1，1a 起獨立） |
| `clk_dac2` | 245.76 MHz | flux ×8（Tiles 2–3）與 tProc `t_clk`，並驅動 `clk_core` |
| `clk_core/clk_out1` | 215.04 MHz | tProc `c_clk` |
| `clk_adc2` | 307.20 MHz | readout |

tProc 與 flux 在同一條時脈上，中間沒有 CDC；到 XY、mux、readout 都有。`t_clk` 選 `245.76 MHz` 的理由見 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md) 2.2 節。使用時要注意：

- `flat_top` 的上升緣至少 `12.21 ns`，同一通道的命令間隔也是。
- 不可使用 `TIME updt` 指令與 `time_update()`。

## 建置

需要 Vivado 2023.1。本 repo 要放在 `qick` 原始碼的下一層，因為官方 IP 取自外層的 `firmware/ip`。

```bash
vivado -mode batch -source proj.tcl                    # 建立 ./top，並驗證 Block Design
vivado -mode batch -source synth.tcl -tclargs 3        # 只跑合成，參數是同時執行的工作數
vivado -mode batch -source report.tcl                  # 資源、時脈、CDC、DSP 檢查，輸出到 ./reports；要看到 @@SYNTH_GATE PASS
python check_hwh.py <d_1.hwh>                          # RFDC 時脈、tProc 到每個通道的路徑、QICK 讀到的 f_time
vivado -mode batch -source impl.tcl                    # 布局繞線；時序或繞線沒過就不輸出 .bit，通過則放到 ./release
```

| 檔案 | 內容 |
| :--- | :--- |
| `bd_v24_base.tcl` | 從 v24 專案匯出的 Block Design，不要修改 |
| `bd_1a.tcl` | Phase 1a 的全部改動；結尾會檢查有沒有電路留在改過的時脈上 |
| `timing.xdc`、`ios.xdc` | 跨時脈約束與腳位 |
| `hook_threads.tcl`、`hook_signoff.tcl` | 由 `impl.tcl` 掛上：限制執行緒數；繞線後輸出全部報告並檢查時序 |

布局繞線用 2 個執行緒約 7 小時，Vivado 最高用到 24.5 GB 記憶體。開始前要有至少這麼多可用的虛擬記憶體，並關掉其他大型程式。`top/`、`reports/`、`release/` 都不進 repo。

## 繞線結果（`t_clk = 245.76 MHz`，2026-12-27，Vivado 2023.1）

**時序與繞線都通過，已產生 `.bit`，但還沒上板。**

| 項目 | 1a | v24（施工起點） |
| :--- | :--- | :--- |
| Setup `WNS` | **`0.000 ns`**，0 個失敗 | `+0.021 ns` |
| Hold `WHS` | `+0.010 ns`，0 個失敗 | `+0.009 ns` |
| 繞線錯誤 | 0 | 0 |
| LUT／FF | 173,314（40.8%）／309,632（36.4%） | 159,660（37.5%）／— |
| DSP／BRAM | 1,904（44.6%）／930（86.1%） | 2,160（50.6%）／1,042（96.5%） |
| 功耗估計（Vivado，未量測） | 30.6 W | 33.3 W |

各時脈的 setup 餘裕：

| 時脈 | 餘裕 | 內容 |
| :--- | :--- | :--- |
| `clk_dac1` | `0.000 ns` | mux、XY ×3 |
| `clk_dac0` | `+0.009 ns` | XY ×4 |
| `clk_dac2` | `+0.027 ns` | flux ×8、tProc `t_clk` |
| `clk_core` | `+0.042 ns` | tProc `c_clk` |
| `clk_adc2` | `+0.080 ns` | readout |
| DDR4 | `+0.093 ns` | PL DDR4 控制器 |

- **沒有時序餘裕。** `0.000 ns` 已包含 Vivado 的最差製程、溫度、電壓與時脈不確定度，所以符合規格，但任何改動都可能讓它變負。繞線剛結束時還有 1 條路徑是 `−0.028 ns`，由繞線後的最佳化修正。
- **最緊的路徑在官方 XY IP 內**（`signal_gen_v6` 的相位計算，Tile 1 的 `axis_signal_gen_v6_5`，Tile 0 的 `axis_signal_gen_v6_3`），不在 flux 或 tProc 裡。要拿回餘裕，得替這段加 pipeline。
- **脈寬檢查的 `0.000 ns`** 是 PS 的 `MAXIGP1ACLK` 固定規格，v24 也一樣。
- **CDC**：critical 項目與合成時相同，沒有新增；非同步 FIFO 的 bus skew 最小餘裕 `+0.997 ns`。
- **DRC**：0 個 error、0 個 critical warning；flux 的 DSP pipeline 警告是 0。

## 用 Python 控制

使用本 repo 的 [`python/qickv2`](../../../python/qickv2/)，不需要也不會 `import qick`。把 `python/`、`release/qick2_216_1a.bit` 與 `.hwh` 複製到板子上（後兩者要放在同一個資料夾；PYNQ 版本要低於 3.1，和官方 `qick` 相同）：

```python
import sys; sys.path.insert(0, "<repo>/python")
from qickv2 import QickSoc, QickV2Program

soc = QickSoc("release/qick2_216_1a.bit")
print(soc)                                      # 產生器 0–3、5–7：XY；4：mux；8–15：flux

# 線路步階響應 1 + ΣA·exp(−t/τ) 的 (A, τ[us])，最多 4 組；設定會一直保留，None 是關閉
info = soc.set_flux_predistortion(8, [(-0.05, 0.008), (0.03, 0.06), (-0.02, 1.0), (0.015, 30.0)])
print(info["max_gain"])                         # 沒有 DC 偏壓時，不會飽和的最大 gain
soc.set_flux_dc(8, 0.05)                        # DC 偏壓，單位和 gain 相同

class FluxPulse(QickV2Program):
    def _initialize(self, cfg):
        self.declare_gen(ch=8, nqz=1)           # flux 只能用 nqz=1
        self.add_cosine(ch=8, name="ramp", length=0.0325521, even_length=True)      # 8 個 fabric clk
        self.add_pulse(ch=8, name="z", style="flat_top", envelope="ramp", gain=0.3, length=1.0)

    def _body(self, cfg):
        self.pulse(ch=8, name="z", t=0)

FluxPulse(soc, reps=100, final_delay=10.0).run_rounds(soc)
print(soc.get_flux_status(8))                   # 含「輸出是否曾經飽和」
```

- flux 脈衝沒有 `freq`、`phase`；`const`、`arb`、`flat_top` 都可以，同一個 gain 輸出相同，`gain=1` 是滿刻度。
- `(A, τ)` 由量到的步階響應擬合：在預失真關閉時量 `t`（us）與 `y`，再用下面的程式。指數個數會依資料自動決定，最多 4 個。

  ```python
  from qickv2.flux_predist import fit_step_response
  fit = fit_step_response(t, y)
  print(fit["line"], fit["sigma"], fit["rms"])      # 結果、標準誤差、殘差
  soc.set_flux_predistortion(8, fit["line"])
  ```

  取樣點最好在每個時間數量級內密度相近。模擬（計畫 5.3 節的線路、400 點）中，每點雜訊 `0.02%` 時校正後誤差中位數 `0.008%`、40 次中最差 `0.017%`；雜訊 `0.1%` 時中位數 `0.04%`、最差 `0.10%`。要達到 `0.02%` 的規格，量測雜訊得壓到約 `0.02%` 以下。
- 超過 `266 µs` 的 DC pulse 用 `stdysel="last"` 保持，之後再送一個 `gain=0` 的脈衝回到 0。
- `set_flux_dc()` 是直接跳到新值，這一步本身沒有預失真；改完要等線路穩定。
- 這版每路只有 1 個快極點。第二個短於 `20 ns` 的時間常數會改用慢極點並提出警告；模擬中 `8＋15 ns` 的誤差仍在 `0.008%` 內。
- 重新連線（`download=False`）不會動到目前的偏壓與預失真；重新下載 `.bit` 則全部歸零。

不需要板子的檢查：`python python/tests/test_flux_1a.py`（需要 numpy 與 `release/` 裡的 `.hwh`）。它用真正的 `.hwh` 啟動 `QickSoc`，再把驅動產生的暫存器值與命令送進和 RTL 逐位元一致的模型。**真正的 PYNQ、RFDC 與 DMA 還沒有測過。**

## 合成結果（`t_clk = 245.76 MHz`，2026-12-27，Vivado 2023.1）

合成通過，沒有錯誤，也沒有 critical warning。

| 項目 | 結果 |
| :--- | :--- |
| LUT／FF | 201,230（47.3%）／335,298（39.4%） |
| DSP | 1,920（44.9%），其中 flux 472 |
| BRAM | 935（86.6%） |
| RFDC 時脈 | 5 個啟用的 tile，需要的頻率與實際接上的都一致 |
| tProc 命令路徑 | 8 路 flux 與 tProc 在同一條時脈；XY、mux、readout 各經過一個 CDC；QICK 讀到 `f_time = 245.76 MHz` |
| 不同時脈之間 | 沒有意外的同步路徑 |
| Setup 估計（布局前） | 所有時脈都是正值；最小是 `clk_dac1` 的 `+0.304 ns`，`t_clk` 與 flux 共用的 `clk_dac2` 為 `+1.905 ns` |
| 脈寬檢查（布局前） | 只有 DDR4 官方 IP 內 8 項為 `−0.088 ns`（PHY 時脈偏移的估計）；v24 有同一顆 IP，繞線後為 `0` 違規 |
| flux 的 DSP pipeline 警告 | 0 |
| 沒有時脈的暫存器 | 沒有意外的項目：265 個在 DDR4 校正的除錯電路（`dbg_hub` 要到實作階段才展開），8 個是 PS 未使用的 EMIO 時脈輸出 |

Setup 數字是布局前的估計，實際值見上面的繞線結果。

`report_cdc` 的 critical 項目，除下列兩類外都在 v24 原有的 IP 內：

- flux 每路 2 個 `CDC-1`（`CTRL[1]`、`CTRL[2]`），屬於設計內的行為，見該 IP 的說明。
- `rst_dac2` 有 2 個 `CDC-11`：同一個 reset 分別進入 RFDC Tile 2 與 Tile 3 各自的同步器，彼此不需要對齊。
