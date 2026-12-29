# qick2_216_1b：主線韌體（Phase 1b，計畫 v3.4）

以 [`qick2_216_1a`](../qick2_216_1a/README.md) 為底，規格見 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md)。和 1a 的差別：

| 項目 | 1a | 1b（v3.4） |
| :--- | :--- | :--- |
| readout mux（`DAC10`） | `axis_sg_mux8_v1` | [`axis_sg_mux8_v3`](../../ip/axis_sg_mux8_v3/README.md)，1–8 tone、每 tone gain、邊緣窗 |
| XY 0–3（`DAC00..03`） | `7.86432 GSPS`，`1.04 µs` | **`9.58464 GSPS`，`3.42 µs`** |
| XY 5–7（`DAC11..13`） | `7.86432 GSPS`，`1.04 µs` | `7.86432 GSPS`，**`2.08 µs`** |
| flux 8–15 的邊緣／任意波形 | `2.08 µs` | **`8.33 µs`** |
| readout 1–8（PFB，`vin22`）的波形與權重 | 256 點，`6.7 µs` | **1,024 點，`26.7 µs`** |
| `dyn_readout` 的波形與權重 | readout 0（`vin20`），2,048 點 | **readout 0（`vin20`）與 9（`vin21`），各 4,096 點，`13.3 µs`** |

## 建置

在這個資料夾執行。`bd_v24_base.tcl`、`bd_1a.tcl`、`timing.xdc`、`ios.xdc`、`check_hwh.py` 直接使用 1a 資料夾裡的檔案；1a 建過的話，沒改到的 IP 會沿用它的快取。`top/`、`reports/`、`release/` 都不進 repo。

```bash
vivado -mode batch -source proj.tcl                    # 加 -tclargs 7.86432 會讓 Tile 0 維持 7.86432 GSPS
vivado -mode batch -source synth.tcl -tclargs 2
vivado -mode batch -source report.tcl                  # 要看到 @@SYNTH_GATE PASS
python ../qick2_216_1a/check_hwh.py <d_1.hwh>
vivado -mode batch -source impl.tcl                    # 約 10 小時、25.3 GB；時序或繞線沒過就不輸出 .bit
```

不需要板子的檢查（`<d_1.hwh>` 可省略，會自動找這個專案的檔案）：

```bash
python python/tests/test_channels_1b.py                # 每個通道的時脈、記憶體、觸發與埠；兩路 dyn_readout
python python/tests/test_mux_1b.py                     # mux 1-8 tone，和 RTL 模型比對
python python/tests/test_flux_1a.py <d_1.hwh>          # flux 與預失真，和 RTL 模型比對
python python/tests/test_experiment.py <d_1.hwh>       # 所有功能放進同一個程式，含 active reset
python python/tests/test_resonator_sweep.py <d_1.hwh>  # 軟體掃頻找 resonator
sim_pfb/run.sh <d_1.hwh>                               # 跨 zone 的 8 tone 送進 PFB RTL，約 5 分鐘
```

波形截圖與全部 RTL 模擬結果在 [Vivado 模擬紀錄](../../vivado_sim/README.md)。

## IP 改名（2026-12-28）

mux 與 flux 改成 QICK 官方的命名方式，內容沒有改：`qick2_sg_mux8` → `axis_sg_mux8_v3`，`qick2_flux_predist` → `axis_flux_predist_v1`。

- 用新名稱重新合成，關卡通過；DSP、BRAM、LUT、FF 與各時脈的時序估計和改名前逐項相同。
- 新舊 `.hwh` 的 118 個模組，參數、連線、位址全部相同，只差名稱。
- 已用新名稱重新繞線並通過（2026-12-29），`release/` 是新的 `.bit` 與 `.hwh`。改名前的整套檔案留在 `release/before_rename/`。
- `qickv2` 新舊名稱都認得。改名後的 `.hwh` 要用這一版以後的 `qickv2`。

## 繞線結果（2026-12-29，Vivado 2023.1，改名後）

**時序與繞線都通過，已產生 `.bit`，但還沒上板。**

| 時脈 | 用在 | setup 最差 | hold 最差 |
| :--- | :--- | :---: | :---: |
| **`RFDAC0_CLK`（`599.04 MHz`）** | XY 0–3 | **`+0.001 ns`** | `+0.010 ns` |
| `RFDAC1_CLK`（`491.52 MHz`） | mux、XY 5–7 | `+0.007 ns` | `+0.007 ns` |
| `RFDAC2_CLK`（`245.76 MHz`） | tProc、flux | `+0.069 ns` | `+0.010 ns` |
| `RFADC2_CLK`（`307.2 MHz`） | readout | `+0.038 ns` | `+0.010 ns` |
| `c_clk`（`215.04 MHz`） | tProc 核心 | `+0.052 ns` | `+0.018 ns` |
| DDR4（`mmcm_clkout0`） | DDR4 | `+0.130 ns` | `+0.011 ns` |
| `clk_pl_0` | AXI | `+0.613 ns` | `+0.010 ns` |

| 用量 | DSP | BRAM | LUT | FF |
| :--- | :---: | :---: | :---: | :---: |
| 繞線後 | 1,925（45.1%） | 842（78.0%） | 170,053（40.0%） | 291,071（34.2%） |

- **XY 0–3 與 mux／XY 5–7 都沒有時序餘裕。** 數字已包含 Vivado 的最差製程、溫度、電壓與時脈不確定度，所以符合規格；但任何改動都可能讓它變負。這次第一次繞完是 `−0.057 ns`（13 個端點），自動重試後才通過；改名前那次是 `−0.002 ns`，重繞後 `+0.002 ns`。兩次都沒有放寬任何條件。
- **`hook_close_timing.tcl`**：時序沒過時自動重試，順序是只重繞沒過的線、最佳化、整體重繞。兩次都是整體重繞才有效；這次重繞後還差 `−0.028 ns`，再做一次最佳化才通過。整個流程共 13.6 小時。`vivado -mode batch -source impl.tcl -tclargs resume` 可以從繞線後接著試，不用重做布局。
- **critical CDC** 沒有出現 1a 以外的種類。DRC 沒有錯誤。mux 有 6 個 DSP pipeline 警告（改名前沒有）；合成網表用量相同，推測是時序最佳化把 DSP 內的暫存器移到外面，屬效能提醒，時序仍通過。
- **`PDRC-153`（gated clock）2 個警告（改名前 7 個）**：布局器把 reset（這次是 `rst_dac1`） 放到全域緩衝器造成的，1a 沒有。`check_timing` 的 `no_clock` 是 0，表示沒有暫存器拿 reset 當時脈。

## 合成結果

| 合成後 | 1b 初版 | Step 1：記憶體與第 2 路 `dyn` | **Step 2：Tile 0 `9.58464 GSPS`** |
| :--- | :---: | :---: | :---: |
| DSP | 1,772（41.5%） | 1,933（45.2%） | **1,933（45.2%）** |
| BRAM | 683.5（63.3%） | 783（72.5%） | **847（78.4%）** |
| LUT | 186,292（43.8%） | 197,561（46.5%） | **197,594（46.5%）** |
| FF | 290,354（34.1%） | 306,218（36.0%） | **306,254（36.0%）** |
| `RFDAC0_CLK` setup 估計（XY 0–3） | `+0.615 ns` | `+0.615 ns` | **`+0.249 ns`** |
| `RFDAC1_CLK` setup 估計（mux、XY 5–7） | `+0.492 ns` | `+0.492 ns` | **`+0.492 ns`** |
| `RFDAC2_CLK`（tProc、flux）／`RFADC2_CLK` | `+1.905`／`+1.490 ns` | `+1.905`／`+1.490 ns` | **`+1.905`／`+1.490 ns`** |

- `.hwh` 的時脈檢查 25 項全部通過，`f_time` 是 `245.76 MHz`。
- **離線測試全部通過**，Step 1、Step 2 與發布的 `.hwh` 各跑一次。`test_channels_1b.py` 也抓到 5 個故意放入的錯誤（記憶體長度、權重長度、`dyn_readout` 的 multiplexer 接反）。
- **Tile 0 又有拍差**：`599.04 / 245.76` 不是整數，XY 0–3 的起始時間相對 flux 與 XY 5–7 最多變動 `1.565 ns`（計算值），每 `65.1 ns` 重複。需要精準對齊時，把起始時間排在 `65.1 ns` 的整數倍，或改用 XY 5–7。
- **mux 驅動**：`test_mux_1b.py` 用真正的 `.hwh` 測 1–8 tone，輸出和理想值最多差 1.5 LSB（滿刻度 32,767）。驅動產生的暫存器寫入與命令，重播到 `sg_translator`＋mux RTL，42,480 個輸出樣本和模型逐位元一致（[腳本](../../vivado_sim/run.sh)）。

## 和官方韌體比較

基準是官方 `rfbv2_standard`，完整對照見 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md) 1.1 節。

- **mux 輸出端每一項都不低於官方**，ADC 取樣率、降取樣與 PFB 設定和官方相同。
- **readout 波形記憶體、`dyn_readout` 長度、Tile 0 取樣率都已和官方相同**；`dyn_readout` 依需求是 2 路（官方 3 路）。
- **還沒決定的差別**：積分權重電路（多一個功能，估計 SNR 少約 `0.1 dB`）、RF 板 v2 控制（計畫第 11 節）。
- **維持單一 ADC（`Tile 2 blk 2`，與官方相同）**：遇到 zone 邊界滾降帶（`2.4576 GSPS` 時是 `6.02–6.27` 與 `7.25–7.50 GHz`），可在 `QickSoc` 初始化時換取樣率，把空隙移到沒有 tone 的地方（頻率怎麼選見下一節）。*(原雙 ADC 方案 `1c` 已封存不採用。)*

## 一顆 ADC 跨 zone 收 8 個 tone

[`sim_pfb/run.sh`](./sim_pfb/run.sh) 用這個專案的 `.hwh` 讓 `qickv2` 設定 8 個 readout，再把 8 個 tone 取樣後送進官方 `axis_pfb_readout_v4` 的 RTL。FIR、DDS 的模型設定和係數，與 Vivado 在本專案產生的檔案逐字相同。

| ADC 取樣率 | tone 範圍（跨 2 個 zone） | 殘餘漣波（最差） | 輸出／輸入振幅 |
| :---: | :---: | :---: | :---: |
| `2457.60 MSPS` | `5571–6787 MHz` | `−54.9 dB` | `0.993–1.009` |
| `2396.16 MSPS` | `5535–6847 MHz` | `−55.8 dB` | `0.992–1.007` |
| `2334.72 MSPS` | `5544–6825 MHz` | `−54.1 dB` | `0.992–1.009` |
| `2211.84 MSPS` | `6040–7285 MHz` | `−56.0 dB` | `0.992–1.009` |
| `2150.40 MSPS` | `5856–7100 MHz` | `−54.3 dB` | `0.995–1.010` |

**沒有模擬的部分**：ADC 的類比頻寬與雜訊，以及真實降取樣濾波器在 zone 邊界的滾降。這些只能上板量。

**選 readout 頻率的規則**（計算，邊界兩側各保留 10%，折疊後至少相隔 40 MHz）：

- 8 個 tone 全放在同一個 zone：`2.4576 GSPS` 時可用 `6.267–7.250 GHz`，平均間距要 ≤ `140 MHz`，實務上抓 `130 MHz`。
- 要跨 zone：邊界上要留 `215–246 MHz` 的空隙，兩側折疊後的頻率要錯開。
- **等間隔 `150 MHz` 的 8 個 tone，5 組取樣率都放不進去。** 切換取樣率只能移動空隙，不能消除空隙。

## 用 Python 控制

flux 與 XY 的用法和 1a 相同。mux 的宣告、脈衝、readout 寫法和官方 QICK 相同，多了邊緣設定：

```python
soc = QickSoc("release/qick2_216_1b.bit")
soc.set_mux_edges(4, 0.0325)                    # 所有 readout 脈衝的上升、下降緣（us），最長 0.13；0 是矩形

class Readout(QickV2Program):
    def _initialize(self, cfg):
        freqs, gains = [6103.7, 6250.0, 6444.4], [0.3, 0.3, 0.4]
        self.declare_gen(ch=4, nqz=2, mux_freqs=freqs, mux_gains=gains, ro_ch=1)
        for ch, f in zip([1, 2, 3], freqs):
            self.declare_readout(ch=ch, length=1.0, freq=f, phase=0, gen_ch=4)
        self.add_pulse(ch=4, name="ro", style="const", length=1.0, mask=[0, 1, 2])

    def _body(self, cfg):
        self.pulse(ch=4, name="ro", t=0)
        self.trigger(ros=[1, 2, 3], t=0.2)
```

**完整範例：** 兩個檔案內容相同、各自獨立，都只需要 `python/qickv2/`。裡面的 qubit 頻率與 gain 都是佔位數字，要換成自己晶片的值。

- **Jupyter：** [`qick2_216_1b_demo.ipynb`](../../../python/examples/qick2_216_1b_demo.ipynb)，所有程式碼都在裡面，每個實驗一格，可以直接修改和畫圖。把第一格的 `BIT` 改成 `.bit` 的路徑就會量測；`BIT = None` 只編譯。從 `None` 換成真的 `.bit` 時要先重開 kernel。
- **命令列：** [`demo_qickv2_usage.py`](../../../python/examples/demo_qickv2_usage.py)，設定在檔案開頭的 `QUBITS` 與 `CONFIG`。

```bash
python python/examples/demo_qickv2_usage.py                                     # 電腦上：編譯全部程式，不需要板子
python python/examples/demo_qickv2_usage.py --bit qick2_216_1b.bit loopback     # 板子上：執行指定的步驟
```

| 步驟 | 內容 |
| :--- | :--- |
| `info` | 列出通道、XY 的 Nyquist zone 與鏡像位置、flux 與 mux 狀態 |
| `loopback` | mux 接回 ADC，量出訊號到達時間，用來設定 `adc_delay` |
| `dynamic` | 用 `dyn_readout` 量 XY 輸出 |
| `resonators` | 軟體掃頻找 resonator |
| `rabi` | 選定的 qubit 同時掃 XY gain，再一起讀出；設定 `threshold` 後會先做 active reset |
| `flux` | 掃 flux pulse 高度，含預失真與 DC 偏壓 |

離線編譯與內容（頻率、時間、active reset 的通道）已核對；上板的流程（notebook 與 `--bit`）用假的量測資料走過，**還沒有在板子上執行過**。離線測試在 Python 3.8–3.12、numpy 1.18–2.4 的五種環境都通過。

**從舊 mux 換過來要改的地方：**

- **gain**：新 mux 不會自動縮小。一起播放的 tone，gain 絕對值相加不能超過 1，超過時 `add_pulse()` 會報錯，不會默默削波。沒寫 `mux_gains` 時每個 tone 都是 1，所以多 tone 一定要自己設。
- **readout 觸發時間**：命令到輸出固定 32 clock（65 ns），和舊 mux 不同，要重新校正。
- **邊緣**：`set_mux_edges()` 只能在沒有輸出時呼叫。邊緣包含在脈衝長度內。
- 連線或重新啟動 `QickSoc` 後，所有 tone 都是關的，邊緣回到矩形。
