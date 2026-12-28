# qick2_ro_select：讓兩顆 ADC 共用 8 組 readout buffer（已封存）

> [!NOTE]
> **已封存／不列入主線（v3.4，2026-12-27）**：已決定維持**單一 ADC（`Tile 2 blk 2`）**，主線 [`qick2_216_1b`](../../projects/qick2_216_1b/README.md) 不使用本 IP。本文件僅保留先前的驗證與模擬紀錄。

`qick_processor` 最多只能接 16 路 readout 結果。兩組 8 通道 PFB 加上原有的 1 路 `dyn_readout` 是 17 路，放不下，所以 Phase 1c 讓兩組 PFB 共用原有的 8 組 buffer，每一組各自選擇用哪一顆 ADC。第二顆 ADC 是選用的，不接也能正常使用。

```
ADC A -> PFB -> sa0..7 -> 非同步 FIFO -+
                                        +-> 每通道一個切換器 -> m0..7 -> readout buffer
ADC B -> PFB -> sb0..7 ----------------+
```

- **8 個通道各自選擇**，互不影響。開機預設全部用 ADC B，行為和只有一顆 ADC 時相同。
- **兩顆 ADC 的取樣率可以不同，誰快誰慢都可以。** `axis_pfb_readout_v4` 每 8 個 clock 才輸出一個樣本，FIFO 不會滿。只有換成每個 clock 都有樣本的來源時，A 才不能比 B 快；真的掉樣本會記在 `STATUS`。
- 輸出的樣本間隔由各自的 ADC 決定。後面的 `axis_weighted_buffer` 與 `mr_buffer_et` 只計算 `tvalid` 為 1 的樣本（已查原始碼），所以各通道的取樣率不同也沒有關係。
- **延遲**：ADC B 路徑多 2 clock（約 6.5 ns）；ADC A 路徑是 33–38 ns，比 B 多約 28–30 ns（模擬量得）。兩顆 ADC 的 trigger 時間要分開校正。
- 只在沒有量測時切換。

## 暫存器（AXI-Lite）

| 位址 | 名稱 | 說明 |
| :--- | :--- | :--- |
| `0x00` | SEL | bit k = 1：通道 k 用 ADC A；0：用 ADC B |
| `0x04` | STATUS | bit 0：A 有樣本遺失；bit 1：收到過 A 的樣本。寫入任何值清除 |
| `0x08` | ID | `0x524F5301` |

Python：`soc.set_readout_adc(ch, "12")`、`soc.get_readout_adc_status(ch)`，見 [`qick2_216_1c`](../../projects/qick2_216_1c/README.md)。

## 驗證（模擬與單獨繞線，不是上板量測）

| 檢查 | 結果 |
| :--- | :--- |
| 設定 L（268.8／307.2 MHz）、設定 H（291.84／276.48 MHz），每 8 clock 一個樣本，各 24 種切換 | 沒有遺失、重複、錯位或混到另一顆 ADC 的樣本 |
| 每個 clock 都有樣本，A 較慢或兩顆等速，各 24 種切換 | 沒有遺失、重複、錯位或混到另一顆 ADC 的樣本 |
| 每個 clock 都有樣本，且 A 故意比 B 快 | `STATUS` 回報遺失 |
| 故意放入 3 個 RTL 錯誤（通道對調、空拍當成有效、不回報遺失） | 都被測試抓到 |
| 單獨繞線，兩顆 ADC 都是 307.2 MHz | setup 最差 `+0.715 ns`、hold 最差 `+0.036 ns` |
| 資源 | 671 LUT、1,674 FF，不用 BRAM 與 DSP |

Vivado 波形視窗的截圖：[兩個通道各自切換](../../vivado_sim/fig/sel_1_two_switches.png)、[切換瞬間放大](../../vivado_sim/fig/sel_2_at_the_switch.png)。切換前後的流水號各自連續（說明在 [Vivado 模擬紀錄](../../vivado_sim/README.md)第 5 節）。

```bash
bash tb/run_sim.sh                                 # 五組同時跑，約 25 秒
vivado -mode batch -source ooc/ooc_route.tcl       # 單獨繞線
vivado -mode batch -source package_ip.tcl          # 改過 RTL 後重新打包
```
