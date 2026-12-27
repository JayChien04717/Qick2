# 單元十二：QICK 為什麼不用 UltraRAM（URAM）？

> **版本狀態**：v3.3（2026-12-27）。這裡只保留 URAM 分析。原本的第二、三部分是 v2.1 的文件審查紀錄，其中的時脈、Tile 分配與資源數字已被 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md) 取代，全文移到 [archive](./archive/12_uram_analysis_and_md_review_v2.1.md)。  
> **與 v3.3 的關係**：Phase 1 不使用 URAM，readout 波形記憶體加大到官方大小也只需要約 12 顆 BRAM。之後要放長 RB 序列或加深擷取長度時，再依本文的原則選用。

---

## 為什麼官方 QICK 幾乎不用 UltraRAM（URAM）？

先確認硬體事實：依據 AMD/Xilinx **DS889**，QICK 支援的三張主流板卡晶片**全部都有 80 顆 UltraRAM（總計 22.5 Mb）**：

| 板卡 | FPGA 晶片 | UltraRAM 顆數 | 總容量 |
| :--- | :--- | :---: | :---: |
| ZCU111 | `XCZU28DR` | 80 | 22.5 Mb |
| RFSoC4x2 | `XCZU48DR` | 80 | 22.5 Mb |
| ZCU216 | `XCZU49DR` | 80 | 22.5 Mb |

然而實測專案裡確實是 **0% 使用率**：
- 掃描官方 `firmware/ip/`：零個 IP 真正啟用 URAM（關鍵字只出現在 `_qproc_ips.sv` 的 Xilinx XPM 註解中）。
- 實查 `v24/mux8_7864_n9_pfb226_release/utilization_summary.rpt`（v24 是自行修改的版本；官方 `rfbv2_standard` 沒有附用量報告）：**BRAM 用到 `1,041 / 1,080`（96.39%）**，**URAM 卻是 `0 / 80`（0.00%）**。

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

> **實務小建議**：若之後要幫 QICK/QICK 2.0 加 URAM，建議做成參數化 `MEM_PRIM = "block" | "ultra"`（搭配 XPM 巨集），並清楚訂出 **BRAM / URAM / DDR4 三層記憶體配置規範**。
