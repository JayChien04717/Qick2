# axis_flux_predist_v1：DC flux 產生器＋高解析預失真

一顆 IP 對應一路 flux 輸出，每 clk 輸出 8 個 16-bit real 取樣（`245.76 MHz`，`1.96608 GSPS`，之後由 RFDC 2× 內插到 `3.93216 GSPS`）。規格來源是 [`DESIGN_PLAN.md`](../../../docs/DESIGN_PLAN.md) 第 5 節。

2026-12-28 前的名稱是 `qick2_flux_predist`，只改名，內容不變。它不是官方發布的 IP，vendor 仍是 `QICK2`。`qickv2` 也認得舊名稱的 `.bit`。

```
tProc 命令 → pulse player（包絡記憶體、gain） → 預失真 → DC bias → 飽和 → RFDC
```

## 預失真

```
y[n] = x[n] + Σ Bᵢ·(x[n] − sᵢ[n]) + dc
```

`sᵢ` 是時間常數 `τᵢ` 的一階低通。`N_FAST` 個快極點在 8 個 lane 上逐點精確計算；`N_SLOW` 個慢極點每 clk 更新一次，再對 8 個 lane 線性內插。所有回授迴路都是 4-clk look-ahead。`τ` 小於約 20 ns 的極點應放在快極點。

由線路步階響應（`1 + Σ A·e^(−t/τ)`）換算係數：

```python
import flux_predist_model as M
inv  = M.inverse_poles([(-0.05, 8e-9), (0.03, 60e-9), (-0.02, 1e-6), (0.015, 30e-6)])
fast = [M.fast_coefs(*v) for v in inv[:1]]
slow = [M.slow_coefs(*v) for v in inv[1:]]
for addr, value in M.register_writes(fast, slow, dc=0):   # 位址是 word address
    ip.write(4 * addr, value)
```

## 命令格式

與 `axis_signal_gen_v6` 相同的 160-bit 格式（`sg_translator` 的 `OUT_TYPE = 0`），`freq`、`phase`、`phrst` 忽略。

| 欄位 | 說明 |
| :--- | :--- |
| `outsel` | 0：包絡 × gain ÷ 2；1：常數 × gain；2：包絡 × gain；3：零。0 與 1 的 2:1 比例配合 QICK `flat_top` 的算法，讓上升緣與平台值無縫接上 |
| `mode` | 0：播一次；1：重複播放，直到下一個命令 |
| `stdysel` | 0：播完保持最後值；1：播完回到 0 |
| `nsamp`、`addr` | 單位都是 fabric clk（8 個取樣） |

用官方 `qick` 的 `flat_top` 時最大輸出是滿刻度的一半。`qickv2` 改用 `outsel` 2 的邊緣搭配 `outsel` 1 的平台，可到滿刻度。

## 暫存器

位址表在 [`src/axis_flux_predist_v1.v`](./src/axis_flux_predist_v1.v) 開頭。係數寫入後，要等寫 `CTRL` 才會一次全部生效。`CTRL[1]` 清除極點狀態，只能在輸出閒置時使用：清除需要約 130 clk。

## 驗證

```bash
PYTHON=<有 numpy 的 python> tb/run_sim.sh 1 3      # RTL 與 Python 模型逐位元比對
PYTHON=<有 numpy 的 python> tb/run_sim.sh 2 2
vivado -mode batch -source ooc/ooc_route.tcl -tclargs 1 3    # 單獨繞線，WNS < +0.2 ns 會回傳錯誤
vivado -mode batch -source package_ip.tcl                    # 重新產生 component.xml
```

2026-12-26 的結果（Vivado 2023.1，`xczu49dr-ffvf1760-2-e`，單獨繞線，不含 I/O 路徑）：

| | 1 快＋3 慢（預設） | 2 快＋2 慢 |
| :--- | :---: | :---: |
| 逐位元比對 | 148,616 個樣本，0 個不同 | 148,528 個樣本，0 個不同 |
| 更新保護：寫完 `CTRL` 立刻改寫全部係數、連續兩次更新、`aclk` 停止時更新 | 通過 | 通過 |
| 計畫 5.3 節測例，平台／尾巴誤差（16-bit 輸出） | 0.0048%／0.0041% | 0.0034%／0.0034% |
| `245.76 MHz` WNS／WHS | `+1.417`／`+0.010 ns` | `+1.378`／`+0.028 ns` |
| DSP／BRAM／LUT | 59／2／3,438 | 86／2／3,566 |
| `DPIP-2`、`DPOP-3`、`DPOP-4` | 0 | 0 |
| 命令到輸出的固定延遲 | 45 clk（183 ns） | 46 clk（187 ns） |

- `report_cdc` 有 2 個 `CDC-1`（`CTRL[1]`、`CTRL[2]`）。它們由同步後的更新觸發訊號保護，且比觸發訊號早一個 AXI clock 穩定，屬於設計內的行為。
- [擬合與校正前後的比較圖](./fig/fig1_fit_correction.png)：模擬線路加上每點 0.1% 雜訊，誤差從 1.31% 降到 0.06%。這張是 Python 畫的數值計算，不是 RTL 模擬，也不是實測；RTL 的 Vivado 截圖見[校正關與開](../../vivado_sim/fig/flux_1_off_and_on.png)。
- 放進 Block Design 時，`timing.xdc` 必須把 `aclk` 與 AXI／DMA 時脈設成非同步群組。

## 更新暫存器與邊緣長度

- **忙線保護**：寫 `CTRL` 後，下一次 AXI 寫入會等到這次更新被 `aclk` 接收才完成（模擬為 3–4 個 AXI clock），所以可以緊接著寫下一組 `DC` 或係數。`aclk` 停止時最多等 64 個 AXI clock 就放行，匯流排不會卡住；此時更新會保留，時脈恢復後才生效。
- **邊緣記憶體**：1b（v3.4）用 **`N = 11`（`2,048 clk = 8.33 µs`、`8 BRAM/路`）**，由 Block Design 設定；1a 是 `N = 9`（`2.08 µs`、`2 BRAM/路`），也是 IP 的預設值。`N = 11` 的單獨驗證（2026-12-27）：RTL 與模型 182,968 個樣本逐位元一致，包含把整個記憶體播完；單獨繞線 `WNS = +1.432 ns`、`WHS = +0.039 ns`，59 DSP、4,342 LUT。

Python 驅動在 [`qickv2/drivers/flux.py`](../../../python/qickv2/drivers/flux.py)，全晶片整合見 [`qick2_216_1a`](../../projects/qick2_216_1a/README.md)。步階響應的擬合在 [`qickv2/flux_predist.py`](../../../python/qickv2/flux_predist.py) 的 `fit_step_response()`。尚未完成：上板驗證。
