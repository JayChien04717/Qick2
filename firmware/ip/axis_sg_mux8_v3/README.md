# axis_sg_mux8_v3：8-tone readout 產生器

`axis_sg_mux8_v1` 的精簡版，用於 5.5–7.5 GHz 的 resonator readout（免外部 mixer）。每個 clock 輸出 16 個實數樣本，`491.52 MHz` 時為 `7.86432 GSPS`。

2026-12-28 前的名稱是 `qick2_sg_mux8`，只改名，內容不變。官方驅動已經佔用 `axis_sg_mux8_v1`、`v2`，所以接著用 `v3`；它不是官方發布的 IP，vendor 仍是 `QICK2`。`qickv2` 也認得舊名稱的 `.bit`。

```
y[n] = window[n] × Σ（已開啟的 tone） gain_t · cos(2π (pinc_t · n + poff_t) / 2^32)
```

- **1–8 tone 任選**：每個命令的 8-bit mask 決定開哪幾個 tone，不影響其他 tone 的振幅。
- **每 tone 各自的 gain、頻率、相位**：全精度相加後飽和。gain 總和不超過 1 就不會飽和。
- **共用邊緣窗**：上升、下降各 0–64 clock（最長 130 ns），波形由軟體寫入。預設 0，等於矩形脈衝。
- **相位連續**：`n` 從 FPGA 設定完成後一直往上數，tone 的相位只由頻率與相位暫存器決定，和何時更新、何時播放無關。

## 與 axis_sg_mux8_v1 的差異

*(註：官方 `v1` 之所以佔用 `256 BRAM / 432 DSP` 並用 `qsel` 粗略右移，是因為它直接沿用 `N_DDS = 16` 平行模板硬例化 `8 × 16 = 128` 顆 Xilinx `dds_compiler_0` IP 以換取最快的跨板移植與時序收斂，並以 `÷1/2/4/8` 避開溢位比較；同時假設 `GAIN_REG` 為靜態設定故未與 `WE_REG` 同步。)*

| | v1 | 本 IP |
| :--- | :--- | :--- |
| 埠、命令格式、暫存器 0–24 | — | 相同 |
| 多 tone 縮放 | 依 tone 數右移 0–3 bit | 不縮放，由 gain 決定 |
| 更新 | gain 未和 `WE_REG` 同步 | 頻率、相位、gain、窗長在同一個樣本切換，寫 `WE` 後約 0.55 µs 生效 |
| 脈衝長度 | `nsamp + 2` clock（模擬量得） | `nsamp` clock |
| 命令到輸出 | 不同，換 IP 後要重新校正 | 32 clock（65 ns） |

**換用時要調整 gain**：v1 會自動右移，例如 8 tone 時每 tone 的滿刻度只有 1/8。本 IP 的 gain 直接對應輸出振幅，8 tone 等振幅時每個 tone 最多設 1/8。

## 使用

暫存器表在 [`src/axis_sg_mux8_v3.v`](./src/axis_sg_mux8_v3.v) 開頭。Python 端的換算在 [`model/mux8_model.py`](./model/mux8_model.py)：`register_writes(tones, table)` 產生暫存器寫入序列，`raised_cosine(clocks)` 產生餘弦邊緣。

- 窗的內容只能在輸出閒置時改寫；頻率、相位、gain 隨時可改。
- 脈衝短於兩個邊緣相加時，上升邊會直接接到下降邊，不會到達滿振幅。
- `STATUS[0]` 為 1 表示上次更新後輸出曾經飽和，`STATUS[1]` 為 1 表示最後一次更新已生效。
- 專案的 `timing.xdc` 必須把 `aclk` 與 `s_axi_aclk` 設為非同步時脈。

## 驗證

```bash
PYTHON=<有 numpy 的 python> tb/run_sim.sh          # RTL 與 Python 模型逐位元比對
PYTHON=<有 numpy 的 python> ../../vivado_sim/run.sh mux spec     # 下方圖片的模擬
vivado -mode batch -source ooc/ooc_route.tcl       # 單獨繞線，WNS < +0.2 ns 會回傳錯誤
vivado -mode batch -source package_ip.tcl          # 重新產生 component.xml
```

2026-12-26 的結果（Vivado 2023.1，`xczu49dr-ffvf1760-2-e`，單獨繞線，不含 I/O 路徑。布局繞線時多要求 0.25 ns 餘裕，量測用真實週期；不加這項要求時 WNS 為 `+0.101 ns`）：

| 項目 | 結果 |
| :--- | :--- |
| RTL 與模型 | 295,152 個樣本，0 個不同；含 255 種 tone 組合、脈衝中更新、飽和、邊緣窗 |
| 錯誤注入 | 4 個小錯全部被抓到 |
| 數位 SFDR | 最差 97.3 dBc（模型，隨機頻率 1–8 tone）；RTL 輸出 131,072 個樣本、8 tone 為 98.2 dBc |
| `491.52 MHz` 時序 | WNS `+0.351 ns`，WHS `+0.026 ns` |
| 用量 | 292 DSP、4.5 BRAM、3,281 LUT、15,892 FF（v1：432 DSP、256 BRAM） |
| DSP pipeline 警告 | DPIP-2、DPOP-4 為 0；DPOP-3 有 2 條，是布局後優化把 DSP 輸出暫存器移到外部，時序已計入 |

`report_cdc` 會列出 CDC-15（設定暫存器）與 CDC-26（窗記憶體）警告。前者由同步後的更新請求保護，更新完成前不會送出下一個請求；後者靠「只在閒置時改寫窗」避免。

以下都是 Vivado 波形視窗的截圖，說明與其他圖在 [Vivado 模擬紀錄](../../vivado_sim/README.md)第 1、4 節。

![1 到 8 個 tone](../../vivado_sim/fig/mux_1_tone_count.png)
![餘弦邊緣](../../vivado_sim/fig/mux_2_cosine_edges.png)
![新舊 mux 的 8-tone 頻譜](../../vivado_sim/fig/spec_1_new_and_stock_mux.png)

## 還沒做

- 上板量測。全晶片布局繞線的結果見 [`qick2_216_1b`](../../projects/qick2_216_1b/README.md)。

Python 驅動在 [`qickv2/drivers/mux.py`](../../../python/qickv2/drivers/mux.py)。
