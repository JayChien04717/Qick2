# 單元十二：QICK 為什麼不用 UltraRAM（URAM）？以及 `FPGA_tutorial/` 新增設計文件總審查（v2.1 封存）

> [!NOTE]
> 這是 v2.1 的審查紀錄，只供查閱，內容已被 [`DESIGN_PLAN.md`](../DESIGN_PLAN.md) v3.0 取代。URAM 分析的現行版本在 [`12`](../12_uram_analysis_and_md_review.md)。

> **審查日期**：2026-12-26  
> **目前狀態**：✅ **本文件列出的所有衝突、數學/物理錯誤、資源基準與架構修正已全數同步至 `DESIGN_PLAN.md`、`05`–`11`、`m1m2_zcu216_core/README.md` 與 `README.md`（v2.1）。**  
> **v3.0 更新**：以下是 v2.1 的審查紀錄，保留原文；時脈、Tile 分配與 URAM 政策已由 [`DESIGN_PLAN.md`](../DESIGN_PLAN.md) v3.0 取代。另更正一處：`WNS = +0.004 ns` 是 `mux8_7864_n9` 的結果，`mux8_7864_n9_pfb226` 實際為 `-0.316 ns`（未收斂）。  
> **審查依據**：官方 QICK 原始碼與 `.hwh`、實際 Vivado 2023.1 合成/繞線報告（`v24/mux8_7864_n9_pfb226_release/`、`FPGA_tutorial/m1m2_zcu216_core/`）、AMD/Xilinx 官方手冊（**DS889**、**PG269**、**UG1390**），以及 `FPGA_tutorial/` 內新增的設計文件。

| 已解決審查項目 | 修正結果（已寫入 v2.1 全部計畫檔） |
| :--- | :--- |
| `Mix-Mode` 誤覆蓋 Zone 1+2 | 明確拆開：Zone 1 `Normal Mode`、Zone 2 `Mix-Mode`（`4.5–5.2 GHz` 動態切 `7.86432 GSPS`） |
| `2.4576 GSPS (x10) @ 307.20 MHz` | 修正為 `x8`（主方案改統一 `307.20 MHz` 4:2:1 零 TX↔RX CDC；`245.76 MHz` 退為備案） |
| 三份文件時脈規格衝突 | `DESIGN_PLAN`、`05`–`11` 全數統一鎖定 `307.20 MHz` (`9.8304 / 4.9152 / 2.4576 GSPS`) |
| Balun / DC-coupled 規範 | 已標註將**自製新版轉接板**，補上 PG269 `DC` 共模/VOP 與 ADC 陡峭 BPF 提醒 |
| 缺少 URAM / `mr_buf` / `ddr4` 政策 | 全數納入三層記憶體政策、`qrx_capture_hub` raw pre-mixer Tap A 與選配單一 `ddr4_0` 引擎 |
| 5 核 Ping-Pong DMA `4,000 MB/s` 爆表 | 改用 **32-bit 壓縮 `Gate-ID + VZ`**（5 核總計 `1,000 MB/s`）+ URAM + 硬體 `underrun_cnt` |
| `v24` 基準、`m1m2` `1,490` LUT 漂移 | 全數同步真實數據與「1-sample/clk 原型 vs SSR 正式版」標註 |
| 延遲 / SFDR 口徑與 `XCOM` / 雙 `.bit` | 明確區分 `< 20 ns` 數位決策 vs `~200–400 ns` 實體 round-trip；Tier 1 復用官方 `XCOM`；`emission_1dac.bit` 獨立拆分 |
| 命名漂移 (`qick2/` vs `python/qickv2/`) | 全文件統一為 `python/qickv2/` |

---

## 第一部分：為什麼官方 QICK 幾乎不用 UltraRAM（URAM）？

先確認硬體事實：依據 AMD/Xilinx **DS889**，QICK 支援的三張主流板卡晶片**全部都有 80 顆 UltraRAM（總計 22.5 Mb）**：

| 板卡 | FPGA 晶片 | UltraRAM 顆數 | 總容量 |
| :--- | :--- | :---: | :---: |
| ZCU111 | `XCZU28DR` | 80 | 22.5 Mb |
| RFSoC4x2 | `XCZU48DR` | 80 | 22.5 Mb |
| ZCU216 | `XCZU49DR` | 80 | 22.5 Mb |

然而實測專案裡確實是 **0% 使用率**：
- 掃描官方 `firmware/ip/`：零個 IP 真正啟用 URAM（關鍵字只出現在 `_qproc_ips.sv` 的 Xilinx XPM 註解中）。
- 實查 `v24/mux8_7864_n9_pfb226_release/utilization_summary.rpt`：**BRAM 用到 `1,041 / 1,080`（96.39%）**，**URAM 卻是 `0 / 80`（0.00%）**。

**這不是單純「忘了用」，而是 URAM 硬體限制剛好踩到 QICK 的幾個設計痛點。**

### 1. 最大硬傷：URAM 只能「單一時脈（Single-Clock）」
- **BRAM** 支援真正的獨立雙時脈（Port A 接 `100 MHz` PS/DMA、Port B 接 `384–614 MHz` RFDC DAC），官方 QICK 的 `axis_signal_gen_v6` 等 IP 直接把雙時脈 BRAM 當作免費的 CDC（跨時脈橋接）。
- **URAM** 的 Port A 與 Port B **強制共用同一個時脈**。如果想把現有雙時脈 BRAM 改成 URAM，每顆 IP 都必須額外補上非同步 FIFO 或 `axis_clock_converter` 做 CDC，架構與驗證複雜度都會上升。

### 2. 固定粒度太大（`4K × 72-bit` = 288 Kb）且不支援非對稱位寬
- **BRAM** 可拆成 `18 Kb` 半塊，也支援 `16-bit`、`32-bit`、`36-bit` 及非對稱讀寫寬度（如 `32-bit ↔ 256-bit`），適合大量零碎的小 buffer（如 `decimated buffer` `N_BUF=10` 僅佔 1 tile BRAM）。
- **URAM** 每顆綁死 `4K × 72-bit`（是 BRAM36 的 8 倍大），沒有非對稱埠寬。放進小表或窄資料會浪費大量位元或需要額外的 byte-enable / mux 包裝邏輯。

### 3. 非「真同時雙埠」、無內建 FIFO 控制器
- URAM 實體上是單埠陣列，靠同一個 clock 內「先執行 Port A、再執行 Port B」的時分多工模擬雙埠；同址同時讀寫的衝突規則與 BRAM 不同，需特別小心。
- URAM **沒有** BRAM 內建的硬體 FIFO 邏輯（`FIFO36E2` / `FIFO18E2`），做 FIFO 必須用額外 LUT/FF 自己刻控制電路。

### 4. 不支援 Bitstream 預先初始化（`INIT`）
- URAM 上電後內容為零／未定義，不能拿來放寫死的唯讀查表（例如 DDS 正弦表、固定 FIR 係數 ROM）。（若是像 `WMEM`/`DMEM`/waveform envelope 這種原本就靠 DMA 載入的 RAM，則不受此限。）

### 5. 高頻時序與實體位置限制（Fixed Columns + Pipeline Latency）
- URAM 分布在晶片內**固定的垂直欄位（columns）**，不像 BRAM 分散均勻。在多通道高使用率的設計中（例如 16 個產生器分散貼近 4 個 RFDC Tile），拉線往返固定 URAM 欄位可能產生繞線擁塞。
- 在 `-2` 速度等級的 RFSoC 上，URAM 要穩跑 `500–600 MHz` 必須開啟內部輸出暫存器（`OREG`）等管線級數，會讓讀取延遲從 1 cycle 變成 2–3+ cycles；而官方 QICK IP（如 `signal_gen.v`、`ddsprod.sv`、`sg_mux8.v`）充斥寫死的 `latency_reg` 對齊延遲，改起來牽一髮動全身。

### 6. 歷史演進與開源可維護性
- QICK 許多 IP 來自 2019–2020 年代的混寫 VHDL/Verilog，多數直接 infer 陣列或用 Block Memory Generator，方便物理實驗室的研究生自行修改。導入 `XPM_MEMORY_SDPRAM` + `MEMORY_PRIMITIVE("ultra")` + 多拍延遲對齊 + 獨立 CDC，對開源社群來說維護門檻較高。

### 結論：URAM **不該亂用**，但「這三個地方」非常適合用！

| 模組 | 適不適合放 URAM | 原因 |
| :--- | :---: | :--- |
| DDS ROM / 小型 LUT / 固定 FIR 係數 | **不適合** | 需要預先 `INIT`、容量小、分散擺放 |
| 高速 `430–614 MHz` 小型雙時脈 envelope | **不適合** | 單一時脈限制 + 延遲與跨欄繞線風險 |
| **`qick_processor` 的 `PMEM` / `DMEM` / `WMEM`** | **非常適合** | 跑在較慢的 `c_clk`（`~215 MHz`）且單一時脈；`WMEM` 寬達 `168-bit`（3 顆 72-bit URAM 剛剛好），可輕鬆擴充到數萬～數十萬筆解決長 RB 爆記憶體！ |
| **`avg_buffer` 的大累積表 / Ping-Pong RB Sequence Buffer** | **適合** | 深而連續的單一時脈緩衝區（僅需在慢速 DMA 讀取邊界做一次 CDC），可瞬間替 ZCU216 省下上百顆 BRAM！ |
| **長時間 Raw/Decimated Capture Ring Buffer** | **適合** | 利用 URAM 垂直 zero-penalty cascade 串接成 MB 級深緩衝 |

> **實務小建議**：若之後要幫 QICK/QICK 2.0 加 URAM，建議做成參數化 `MEM_PRIM = "block" | "ultra"`（搭配 XPM 巨集），並清楚訂出 **BRAM / URAM / DDR4 三層記憶體配置規範**——目前所有新增的 `.md` 文件裡都漏掉了這一塊。

---

## 第二部分：全面審視 `FPGA_tutorial/` 新增的優化文件

審查範圍：`DESIGN_PLAN.md`、`05`、`06`、`07`、`08`、`09`、`10`、`11`、`m1m2_zcu216_core/README.md`、`firmware/ip/qick2_rx_pipeline/README.md`（並交叉核對實際 RTL 與 Vivado 報告）。

### 一、總體評價：方向對嗎？

**大方向非常正確，甚至抓準了真實量產/前瞻系統的關鍵痛點**：
1. **消除 `sg_translator`**：以統一 128-bit 指令封包取代官方 ZCU216 上的 18 顆翻譯器，完全正確。
2. **「借殼上市」分階段演進（`09`）**：Phase 1 先沿用官方驗證過的 PS + CLK104 + RFDC + DMA + `tProc v2` 外殼替換資料面 IP，Phase 2 再演進到分散式 Tile-Local Sequencer（與 LBNL QubiC 2.0 趨勢一致），這是風險最低、最快上板驗證的做法。
3. **4-Tap 一體化 Readout Pipeline**：`Raw TOF → Boxcar/Matched Filter → |0⟩/|1⟩/|2⟩ + Soft LLR → QEC Syndrome` 免重燒 `.bit` 動態切換，完全切中自動化校正與 QEC 需求。
4. **必須 SSR 向量化 + Look-Ahead Parallel IIR**：`09` 正確指出真實 RFDC 要每拍處理 8/16 samples，不能停留在 1-sample/clk。
5. **CDC 工程紀律佳**：`qick2_rx_pipeline` 已針對跨時脈做了 rising-edge 單拍觸發與 toggle-handshake atomic snapshot，觀念非常正確。

---

### 二、必須修正的硬傷、數學錯誤與文件矛盾（依嚴重度排序）

#### 🔴 高嚴重度（會直接導致硬體不能用或規格失真）

1. **`DESIGN_PLAN.md` §2.1 RF 物理錯誤：`Mix-Mode` 不能同時涵蓋 Zone 1 與 Zone 2**
   - 原文宣稱：`T_XY` 設 `fs = 7.86432 GSPS`、`8x Hard DUC` 可涵蓋 `0.10–3.55 GHz (Zone 1) & 4.30–6.00 GHz (Zone 2)`，且同圖標註 `Mix-Mode`。
   - **問題（依據 AMD PG269）**：RF-DAC 的 **`Mix-Mode` 會在第 1 奈奎斯特區（Zone 1）造成嚴重衰減甚至零點（null）**，它是用來加強 Zone 2 的，不可能同時在 Zone 1 與 Zone 2 維持平坦輸出。
   - **修正**：明確寫出需隨目標頻段動態切換 `Normal Mode`（Zone 1）↔ `Mix-Mode`（Zone 2）；且 `8x DUC` @ `7.86432 GSPS` 的瞬時複數頻寬約 `±393–490 MHz`，單音 XY 沒問題但換頻段必須改 NCO。

2. **時脈數學錯誤：`2.4576 GSPS (x10) @ 307.20 MHz`**
   - 出現在 `DESIGN_PLAN.md` §1 與 §2.1。
   - **問題**：`2457.6 ÷ 307.2 = 8`，是 **`x8`** 不是 `x10`（`x10` 會得到 `245.76 MHz`）。
   - **連帶提醒**：`307.20 MHz`（`245.76 × 5/4`）與 TX 的 `245.76 MHz` 是**不同時脈域**，RX→TX 之間確定存在 CDC，必須做嚴格約束與同步驗證。

3. **三份文件各自鎖定不同的「全晶片時脈樹」，彼此矛盾**
   - `DESIGN_PLAN.md`：DAC 全鎖 `245.76 MHz`（`7.86432 / 3.93216 GSPS`）+ ADC `307.20 MHz`。
   - `10_zcu216_16dac_qick2_floorplan.md`：§1 主張 **`430.08 MHz`（`6.88128 GSPS`）**，但 §4.2 又改成 **`307.20 MHz`（`9.8304 / 4.9152 / 2.4576 GSPS`）**。
   - `11_phase2_distributed_sequencer_and_compiler.md`：全篇以 **`307.20 MHz`（`3.255 ns`）** 計算。
   - **修正**：選定單一 Single Source of Truth 時脈規格並同步更新所有文件（否則 `t_global` 解析度、IIR 展開倍數、XDC 約束全會對不上）。

4. **XM655 子卡 Balun 限制（更新：使用者將自行重做轉接板）**
   - 原文件矛盾（`DESIGN_PLAN.md` 寫 `0.1–8 GHz`、`10` 寫 `XM655 大多到 8 GHz`）僅適用原廠 XM655（板載多為 sub-6 GHz）。**既然會自製新版轉接板，XM655 原廠 Balun 的頻寬瓶頸即可解除**，只需在重畫 PCB 時把關以下三個 RFSoC 晶片端硬性要求（避免洗板重來）：
     - **RF / Readout 通道（Tiles 2–3、ADC2）**：選用相位/振幅平衡度佳的寬頻 Balun（涵蓋目標 6–7.5 GHz 或至 10 GHz，平衡度直接影響偶次諧波 HD2 與 SFDR），差動走線嚴格等長控阻抗。
     - **DC-Coupled Fast Flux 通道（Tiles 0–1）**：不可經過磁性 Balun（會隔直）；依 AMD **PG269**，RF-DAC 實體輸出為差動電流源，具嚴格的**共模電壓與終端匹配需求**，需搭配主動差動轉單端 DC 放大電路／電阻網路，並對齊 `DAC_Link_Coupling = DC` 的 VOP 上限規格。
     - **ADC 高階奈奎斯特區（Zone 6）**：寬頻 Balun 不會擋掉帶外雜訊，ADC 前端仍須預留**陡峭的外部類比帶通濾波器（>40–60 dB 阻帶）**位置，避免 Zones 1–5 寬頻放大器雜訊摺疊。

5. **ADC Zone 6（`6.144–7.373 GHz`）免 Mixer 直收的風險被過度樂觀簡化**
   - `10` 只提到滾降 6–10 dB 可靠 TWPA/HEMT 補回，但漏掉了三個會直接決定 readout fidelity 的硬體問題：
     1. **Aperture Jitter（孔徑抖動）SNR 天花板**：在 $f_{\text{in}} = 7\text{ GHz}$ 時，即使時脈抖動僅 $\sigma_t = 100\text{ fs}$ RMS，SNR 上限也只剩 $20\log_{10}\!\big(\frac{1}{2\pi \cdot 7\times10^9 \cdot 10^{-13}}\big) \approx \mathbf{47.1\text{ dB}}$（雖可靠後續積分降取樣換回處理增益，但仍大幅依賴 CLK104/LMX 實際相位雜訊）。
     2. **全頻帶雜訊摺疊（Aliasing）**：Zones 1–5 的寬頻放大器熱雜訊會全部摺疊進 Zone 6，必須在 ADC 前端放置**高阻帶抑制（>40–60 dB）的陡峭帶通濾波器**。
     3. **超規格區間矽晶片一致性**：Xilinx 官方對 RFSoC Gen3 RF-ADC 完整規格保證到 6.0 GHz，6–7.5 GHz 的 SFDR/回波損耗與通道差異必須**實機上板量測**後才能當作唯一 readout 方案。

---

#### 🟡 中嚴重度（工程可行性、資源估算與原型落差）

6. **原型現況與「全晶片 16-DAC 實戰」有巨大落差，時序與資源估計過於樂觀**
   - 實際檢查 `FPGA_tutorial/m1m2_zcu216_core/` 程式碼與報告：
     - `routed_timing_307m.rpt` 在 **`307.20 MHz`** 下其實是 **`WNS = -0.300 ns`（未收斂，16 個 failing endpoints，估計 Fmax = `281.3 MHz`）**，瓶頸就在 `qtx_flux_predistort.sv`。
     - `routed_utilization_307m.rpt` 顯示 **`1,490 LUTs`（0.35%）**（`README.md` 誤寫 `1,512`），而且 `qtx_gapless_xy.sv`、`qtx_flux_predistort.sv`、`qtx_ro_mux_sweep.sv` **目前全部還是 `1 sample/clk` 原型**，其中 `qtx_ro_mux_sweep.sv` 甚至還是舊的 **`256-entry` ROM（~48 dBc）**，尚未換成 `qrx_dyn_ddc` 的 `1024-pt` 插值 ROM（`90.49 dBc`）。
     - 在 0.35% LUT 規模下線性外推 `245.76 MHz` 會有 `+0.514 ns` 餘裕非常危險——真實 ZCU216 完整專案 `v24/mux8_7864_n9_release` 在 `WNS = +0.004 ns` 才勉強過關；更何況把 `qtx_flux_predistort` 從 1-sample/clk 1-pole 改成 **8-lane Look-Ahead Parallel IIR + 多極點 + FIR** 後，回饋關鍵路徑與 DSP 用量會暴增。
   - **資源估算偏低**：`DESIGN_PLAN.md` 估計全晶片 `~860 DSP / ~116 BRAM / ~95k LUT`（`10` 估 `~904–1,032 DSP / ~136 BRAM / ~110k LUT`），對照真實 `v24` 繞線報告（**`2,124 DSP / 1,041 BRAM / 156,662 LUT`**），這個估算很可能**少算了 PS/DDR4 MIG/AXI SmartConnect、2× Oversampled PFB FIR+FFT、8-lane × 多極點 IIR、DMA 以及未來 GTY/CMAC 的實際開銷（建議預留 2×–3× 緩衝並做早期 OOC 合成）**。

7. **Ping-Pong PMEM 的頻寬預算在多核同時運作時會爆掉（`11` §3）**
   - `11` 計算單核每 20 ns 吃 1 個 128-bit 指令 = `800 MB/s`，對比 `DMA > 3,000 MB/s` 說有 4 倍餘裕。
   - **盲點**：當 **5 顆 `qctrl_local_seq` 同時跑長 RB** 時，總峰值頻寬高達 `5 × 800 = 4,000 MB/s` **已超過 3 GB/s**！加上 ARM Linux + DDR4 總線搶佔與 DMA 中斷抖動，極易發生 **underrun（靜默斷裂 gapless）**。
   - **修正**：① RB 不要直接串流肥大的 128-bit 原始指令，改為**壓縮後的 gate-ID + phase 表**（頻寬立降 4–8 倍）；② 使用硬體 Scatter-Gather DMA 或深層 **URAM** 緩衝區；③ 加裝 **硬體 underrun 錯誤計數暫存器**（寧可報錯也不要靜默失真）。

8. **延遲與 SFDR 的口徑需要誠實區分**
   - **`< 20 ns` 回饋**：`m1m2` 測到的是 **FPGA 內部「積分結束 → 判斷 → 觸發」的純數位延遲**；真正物理上的 Active Reset round-trip 還包含 RF 纜線、諧振腔 ringdown、RFDC 管線、PFB 群延遲與 CDC，實際仍是 **~200–400 ns 等級**。建議 `DESIGN_PLAN.md` 表格不要混用 `< 20 ns` 讓人誤解。
   - **`90.49 dBc` SFDR**：`qick2_rx_pipeline` 量到的是 **Vivado `xsim` 裡的純數位 NCO/DDC 頻譜**，不是接上 ZCU216 14-bit DAC/ADC 之後的類比迴路 SFDR。

9. **Phase 4 時程與 ZCU216 硬體介面落差（`05`/`06`/`DESIGN_PLAN`）**
   - 依 **UG1390**，ZCU216 板載的是 **4 個 zSFP+/SFP28（最高 25G/28G GTY）**，**沒有原生 100G QSFP28**；`DESIGN_PLAN.md` 把 100G 放到獨立的 Hub FPGA 是正確的，但 `05`/`06` 偶有混淆。
   - 另外 `100G RoCEv2 + GPUDirect RDMA + Persistent CUDA Kernel` 在 `DESIGN_PLAN.md` §4 只排了 **4 週（Weeks 12–16）**，在真實工程中這是數個月～一年的獨立子專案，建議標示為遠期獨立里程碑。

---

#### 🟢 低嚴重度（文件一致性與小細節）

10. **命名與數據小漂移**：
    - `DESIGN_PLAN.md` 混用 `qick2/` 與實際資料夾 `python/qickv2/`。
    - `m1m2_zcu216_core/README.md` 寫 `1,512 LUTs`，但 `routed_utilization_307m.rpt` 實為 `1,490 LUTs`（應為改版後未重同步報告文字）。
11. **缺少「記憶體分層政策（BRAM / URAM / DDR4）」**：建議在 `DESIGN_PLAN.md` 新增一節，把單/雙時脈條件與記憶體選擇規則定清楚。

---

## 第三部分：修正後的務實檢查清單（在寫下一步 RTL 前）

1. **先統一一份時脈與類比規格**（修正 `x10 → x8`、移除 `Mix-Mode` 通吃 Zone 1+2 的說法、確認外接 Balun 與 DC-coupled Z-gate 硬體子卡）。
2. **補上 SSR 版本的獨立 OOC 合成驗證**（優先驗證 `8-lane Look-Ahead Parallel IIR` 在目標時脈能否收斂 `WNS >= 0`，以及升級 `qtx_ro_mux_sweep` 到 `1024-pt` 插值 ROM）。
3. **加入 URAM / BRAM / DDR4 分層預算表**（將單時脈大緩衝、長 RB 壓縮表優先指向 URAM，釋放 BRAM 給 PFB FIR 與高階濾波器）。
4. **重寫 RB 串流估算**：改用壓縮 gate-ID 序列並加入硬體 underrun 偵測，不要讓 5 核直接灌 128-bit 原始指令。
5. **以 `v24/mux8_7864_n9_pfb226_release` 當真實基準線**：新架構每加一顆 IP，都對比 `v24` 的 `1,041 BRAM / 2,124 DSP / 156k LUT / WNS +0.004 ns`，用實測數據取代紙上推估。
