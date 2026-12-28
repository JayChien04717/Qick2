# 單元一：拆解 ZCU216 官方 Block Design

對應官方藍圖：`firmware/projects/qick_tprocv2_216_standard/bd_2023-1.tcl`

> **和升級計畫的關係**：本單元用標準版教學。QICK 2.0 的比較基準是 RF 板 v2 用的 `qick_tprocv2_216_rfbv2_standard`，16 個產生器與 PFB 的組成相同，另外多了第 3 路 `dyn_readout`（接 ADC Tile 1）、time tagger，以及控制 RF 板衰減器、濾波器、偏壓的 SPI／GPIO。對照表見 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md) 1.1 節。

整張 ZCU216 官方 Block Design 可以拆成 **四大區域**，抓住 **AXI-Lite（控制線）** 與 **AXI-Stream（高速資料流）** 兩條主軸即可看懂全局。

---

## 1. 系統架構圖

> 提示：VS Code（搭配 Markdown Mermaid 套件）、GitHub、Notion、Obsidian 或 [mermaid.live](https://mermaid.live) 皆可直接渲染下方圖表。

```mermaid
flowchart TB
    subgraph PS["① 控制與搬運區 (ARM PS)"]
        CPU["zynq_ultra_ps_e_0<br/>ARM CPU (Linux / Python)"]
        AXIL["ps8_0_axi_periph<br/>AXI-Lite 控制總線"]
        DMA["axi_dma_tproc / gen / avg / buf<br/>高速資料搬運"]
        CPU --> AXIL
        CPU <--> DMA
    end

    subgraph TPROC["② 指揮官 (tProc v2)"]
        PROC["qick_processor_0<br/>精準時序控制 & 即時回饋"]
        TRANS["sg_translator_0..17<br/>脈衝指令格式翻譯"]
        PROC -->|脈衝指令| TRANS
    end

    subgraph TX["③ 發射鏈 (TX)"]
        SG1["axis_signal_gen_v6 (x4)<br/>全速任意波形"]
        SG2["axis_sg_int4_v2 (x11)<br/>4x 內插波形"]
        SG3["axis_sg_mixmux8_v1 (x1)<br/>8 音多工讀取"]
    end

    subgraph RX["④ 接收鏈 (RX)"]
        RO1["axis_dyn_readout_v1 (x2)<br/>動態解調"]
        RO2["axis_pfb_readout_v4 (1 拆 8)<br/>PFB 多工解調"]
        BUF["axis_avg_buffer_0..9<br/>累加平均 / 緩衝區"]
        RO1 --> BUF
        RO2 --> BUF
    end

    RFDC["RFDC (usp_rf_data_converter_0)<br/>高速 DAC / ADC"]

    DMA -->|灌入程式 / 波形表| PROC
    TRANS --> SG1 & SG2 & SG3
    SG1 & SG2 & SG3 -->|AXIS 波形串流| RFDC
    RFDC -->|AXIS ADC 串流| RO1 & RO2
    PROC -.->|Trigger 觸發| BUF
    BUF -->|即時回饋| PROC
    BUF -->|DMA 讀回 IQ| DMA
```

---

## 2. 四大區域重點拆解

### ① 控制與搬運區（PS）
- **`zynq_ultra_ps_e_0`**：ARM CPU 本體，跑 Linux 與你的 Python 實驗腳本。
- **`ps8_0_axi_periph`（AXI Interconnect）**：像總機一樣把 CPU 的讀寫請求分發到各 IP 的暫存器位址（Python 中 `soccfg` 的位址表即對應此處）。
- **四組 DMA（`axi_dma_tproc`、`axi_dma_gen`、`axi_dma_avg`、`axi_dma_buf`）**：負責大量資料的高速搬運（載入 tProc 程式、寫入波形表、讀回 IQ / Raw 資料），避免 AXI-Lite 逐筆讀寫太慢。

### ② 大腦與指揮官（tProc v2）
- **`qick_processor_0`**：跑在 FPGA 內的客製化時序處理器，負責 ns 等級精準控制與即時回饋判斷。
- **`sg_translator_0..17`**：tProc v2 輸出統一格式的脈衝指令封包，由 `sg_translator` 翻譯成各種不同 Generator 或 Dynamic Readout 聽得懂的欄位格式。

### ③ 發射鏈（TX）
官方 ZCU216 整合了 3 種波形產生器，全部匯流至 `usp_rf_data_converter_0`（DAC）：
1. **`axis_signal_gen_v6_0..3`（4 路）**：全速標準波形產生器，支援任意波形包絡（由 DMA 經 `axis_switch_gen` 灌入）+ DDS 混頻。
2. **`axis_sg_int4_v2_0..10`（11 路）**：4 倍內插波形產生器，省資源，適合多條 qubit 控制線。
3. **`axis_sg_mixmux8_v1_0`（1 路）**：8 音多工產生器，單一 DAC 可同時輸出最多 8 個頻率。

**路徑上的重要輔助積木**：
- **`axis_cdcsync_v1`**：跨時脈同步器，處理 tProc 與不同 DAC tile 之間的跨時脈資料傳輸。
- **`axis_register_slice_0..7`**：在高速資料線上插入管線暫存器（Pipeline），把晶片上過長的走線切成兩段，協助繞線時通過時序檢查（Timing Closure）。

### ④ 接收鏈（RX）
訊號從 `usp_rf_data_converter_0`（ADC）進來後，分兩類解調器：
1. **`axis_dyn_readout_v1_0..1`（2 路）**：動態解調器，可於實驗途中由 tProc 動態切換解調頻率。
2. **`axis_pfb_readout_v4_0`（1 路拆成 8 條）**：Polyphase Filter Bank，將單一 ADC 同時拆成 8 個頻率通道解調，與 `mixmux8` 搭配做多工讀取。

解調後的 I/Q 進到 **`axis_avg_buffer_0..9`**（共 10 個）：
- **往上傳回 Python**：透過 `axis_switch_avg` / `axis_switch_buf` → DMA → 變成 Python 裡的 `iq_list`。
- **往左回傳給 `qick_processor_0`**：經過 `axis_clk_cnvrt_avg_0..9` 直接送回 tProc，實現不經 CPU 的高速即時回饋（Active Reset / Feedback）。
- **大容量錄製模組**：另有 `ddr4` 子區塊（`axis_buffer_ddr_0` + `ddr4_0`）與 `mr_buffer_et_0` 用於錄製大量原始波形。

---

## 3. 一次 Python 實驗對應的硬體動作

1. **設定階段（AXI-Lite + DMA）**：Python 寫入各 IP 暫存器，並透過 `axi_dma_gen` → `axis_switch_gen` 把波形表灌入 Generator 記憶體。
2. **載入程式（DMA → AXIS）**：`axi_dma_tproc` 將編譯好的 tProc 程式載入 `qick_processor_0`。
3. **執行實驗（全走 AXIS，CPU 退場）**：
   - `qick_processor_0` 發出脈衝指令 → `sg_translator` → `Signal Gen` → `RFDC (DAC)`。
   - 同時拉高 trigger → 啟動 `axis_avg_buffer`。
   - `RFDC (ADC)` → `dyn_readout` / `pfb_readout` → `axis_avg_buffer`（並視需要即時回饋給 `qick_processor_0`）。
4. **取回資料（DMA → PS DDR）**：實驗結束後，Python 透過 `axi_dma_avg` / `axi_dma_buf` 將結果搬回主記憶體。

---

## 4. 三個核心機制深入解析

### A. 為什麼載入實驗程式要走 DMA（`axi_dma_tproc`）？
- **DMA（Direct Memory Access，直接記憶體存取）** 可以想像成「專職貨運司機」。
- 當你在 Python 寫完一個 QICK 實驗，它會被編譯成一整串 tProc 機器碼（幾百到幾千行指令），先存在 PS 的 DDR 記憶體裡。
- 如果用 **AXI-Lite** 搬：CPU 必須像手提一樣，一筆一筆把指令塞進 `qick_processor_0` 的程式記憶體，效率差又佔 CPU。
- 改用 **`axi_dma_tproc`**：Python 只要告訴 DMA「記憶體起點在哪、總共幾個 byte、開始搬」，DMA 就會直接從 DDR 讀資料，轉成 **AXI-Stream（`M_AXIS_MM2S`）** 一口氣灌進 `qick_processor_0/s_dma_axis_i`。
- 同理，實驗跑完後，`qick_processor_0` 也能透過 `S_AXIS_S2MM` 把大量記憶體資料反向寫回 DDR，讓 Python 直接讀成陣列。

### B. 什麼是跨時脈同步器（`axis_cdcsync_v1`）？
- **為什麼不能直接接線？**
  - FPGA 裡的電路是靠「時脈（Clock）」打拍子運作的，每個正緣（Rising Edge）取樣一次資料。
  - 在 ZCU216 裡，`qick_processor_0` 跑在 `clk_dac2`（tProc timing clock），但另一組 DAC（例如 `axis_signal_gen_v6_0..3`）可能跑在 `clk_dac0`。這兩個時脈的頻率或相位不同（**非同步，Asynchronous**）。
  - 如果直接把線接過去，接收端取樣的那一瞬間，發送端的訊號可能剛好正在從 0 變 1，電路會讀到半生不熟的錯誤狀態（稱為 **Metastability，亞穩態**），導致脈衝指令錯亂或掉資料。
- **`axis_cdcsync_v1` 裡面怎麼解決？**（原始碼見 `firmware/ip/axis_cdcsync_v1/src/cdcsync.sv`）
  - 它裡面放了一顆 **雙時脈 FIFO（Dual-Clock FIFO）**：左邊用「發送端時脈」把資料推進佇列，右邊用「接收端時脈」安全地把資料拿出來，就像兩條不同速度的輸送帶中間放一個緩衝箱。
  - **QICK 特別設計的巧思（為什麼叫 `cdcsync` 而不只用普通 clock converter？）**：它把多條通道（例如 `s0..s3` 四路脈衝指令）打包進**同一個寬的雙時脈 FIFO**，確保這四路訊號跨完時脈後，依然會在**同一個 clock 週期同時出來**，不會發生某一路隨機慢一拍、破壞多通道量子脈衝同步的問題。

### C. 為什麼要多插一排暫存器（`axis_register_slice_0..7`）？
- **看起來好像什麼事都沒做？**
  - 看它的原始碼（`firmware/ip/axis_register_slice_nb/src/axis_register_slice_nb.vhd`）只有 60 行：裡面就只是一串 Shift Register，每過一個 clock 把資料往後傳一格，總共延遲固定 `N` 個 clock，資料內容完全沒改。
- **為什麼在 ZCU216 上非插不可？**
  - ZCU216 晶片物理面積非常大，RFDC（DAC/ADC）固定長在晶片邊緣，而 Signal Generator 可能被擺在離它比較遠的地方。
  - 高速時脈（例如 400–600 MHz）一個週期只有約 **1.6 ~ 2.5 ns**。訊號在晶片金屬線上跑是有實體延遲的，如果一條線太長、訊號在 1 個 clock 內跑不到終點，就會發生 **Timing Violation（時序違規）**，跑出來的波形會出錯。
  - 插一顆 `axis_register_slice` 就像在台北到高雄的高速公路中間設幾個休息站（Pipeline）：把一條跑不完的長路徑，切成 `N` 段短短的路徑，每一段都能輕鬆在 1 個 clock 內跑完。
  - **代價**：只增加固定幾個 clock（幾 ns）的固定延遲，對 QICK 實驗完全沒影響（或只需固定校正），卻能換來極佳的繞線成功率和高速穩定度。

---

## 5. 實戰追蹤：你寫的 TOF 實驗是怎麼編譯並跑進 `qick_processor_0` 的？

### 完整流程圖

```mermaid
flowchart TB
    A["1. 你寫的 Python TOF 程式<br/>(add_pulse / pulse / trigger / delay)"]
    B["2. 高階展開為組合語言 (ASM)<br/>qick_lib/qick/asm_v2.py → _make_asm()"]
    C["3. 組譯為二進位機器碼 (0/1 陣列)<br/>qick_lib/qick/tprocv2_assembler.py → _make_binprog()<br/>產出 binprog: pmem / wmem / dmem"]
    D["4. AXI-Lite 先通知 tProc 開門<br/>tproc.py → 設 mem_addr / mem_len / tproc_cfg"]
    E["5. axi_dma_tproc 把資料從 DDR 灌進 FPGA<br/>dma.sendchannel.transfer() → s_dma_axis_i"]
    F["6. AXI-Lite 按下啟動鍵<br/>tproc.start() 寫入控制暫存器"]
    G["7. qick_processor_0 開始執行<br/>PC 從 pmem[0] 逐行解碼 → 送脈衝 & Trigger"]

    A --> B --> C --> D --> E --> F --> G
```

### 關鍵問題一次釐清

1. **是誰在 Compile？需要開 Vivado 嗎？**
   - **完全不需要 Vivado！** 編譯是在 ARM CPU（或你跑 Python 的電腦）上，由 QICK 的純 Python 程式完成的。
   - `.bit` 檔做的是「造出一顆叫 tProc 的小 CPU」；你寫的 TOF 則是「要給這顆小 CPU 執行的軟體」。
   - 兩段式編譯：
     - `qick_lib/qick/asm_v2.py`（`_make_asm()`）：把你的 `pulse()`、`trigger()`、`delay()` 展開成 tProc 組合語言（ASM）與波形參數清單。
     - `qick_lib/qick/tprocv2_assembler.py`（`_make_binprog()`）：把 ASM 翻譯成純二進位數字陣列 `binprog`。

2. **Compile 出來的東西塞去哪裡？（tProc 內部的三塊記憶體）**
   - **`pmem`（Program Memory）**：TOF 的每一步指令（等時間、發脈衝、拉 Trigger、迴圈跳轉）。
   - **`wmem`（Wave Memory）**：脈衝參數表（頻率、相位、振幅、長度、envelope 位址）。
   - **`dmem`（Data Memory）**：資料記憶體（存變數、掃描參數或回饋結果）。

3. **DMA 搬進去時，`qick_processor_0` 怎麼知道這批資料是 `pmem` 還是 `wmem`？**
   - 靠 **AXI-Lite 先敲門，DMA 再搬貨**（見 `qick_lib/qick/drivers/tproc.py` 的 `load_mem()`）：
     1. Python 先把二進位資料複製到 PS DDR 的連續緩衝區 `self.buff_wr`。
     2. 透過 **AXI-Lite** 寫入 `mem_addr`（起始位址）、`mem_len`（長度）、`tproc_cfg`（指定目標為 `pmem` / `wmem` / `dmem` 並開啟寫入模式）。
     3. 啟動 **`axi_dma_tproc`**（`dma.sendchannel.transfer()`），DMA 直接從 DDR 抽資料經 `M_AXIS_MM2S` 灌進 `qick_processor_0/s_dma_axis_i`，硬體依剛剛的開關設定自動寫進對應記憶體。
     4. 搬完後再透過 AXI-Lite 把寫入模式關掉。

4. **`qick_processor_0` 怎麼知道現在要開始跑？**
   - 全部搬完後，Python 呼叫 `tproc.start()`（走 AXI-Lite 拉高控制暫存器的啟動位元）。
   - `qick_processor_0` 看到啟動訊號後，內部的 **Program Counter（PC）歸零**，從 `pmem[0]` 開始逐行抓取指令解碼執行：
     - 看到發脈衝指令 → 查 `wmem` → 丟封包給 `sg_translator` → `Signal Gen` → `DAC`。
     - 看到 Trigger 指令 → 拉高 trigger 接腳叫 `axis_avg_buffer` 開始錄 ADC。
     - 看到結束指令 → 停機並回報 `C_STOP`，Python 收到後就啟動 RX 端的 DMA 把 TOF 波形讀回來。

---

## 6. 延伸比較：跨時脈與長走線還有哪些替代解法？

### A. 跨時脈（CDC）除了 `axis_cdcsync_v1` 還有哪些方法？
| 解法 | 做法概念 | 適用情境 |
|---|---|---|
| **共用同源時脈** | 讓兩邊吃同一個 PLL / Tile 時脈，直接消除非同步 | 最理想、零額外延遲；但 ZCU216 多個 RFDC Tile 若採樣率不同就無法共用 |
| **Xilinx 官方 `axis_clock_converter`** | 單通道標準雙時脈 FIFO（官方版裡 `axis_clk_cnvrt_avg_0..9` 就是用它） | **單一條資料流**，不需多通道嚴格同拍對齊時最省事 |
| **QICK `axis_cdcsync_v1`** | 把多條通道打包進同一個寬雙時脈 FIFO | **多通道必須同步跨時脈**（例如 4 路 DAC 脈衝不能互相差一拍） |
| **2-FF 同步器（`xpm_cdc_single` / `pulse`）** | 在接收端串兩顆正反器濾掉亞穩態 | 只傳 **1-bit 控制訊號 / Flag / Trigger**，省下整個 FIFO 資源 |

### B. 長路徑 / Timing Violation 除了 `axis_register_slice` 還有哪些方法？
| 解法 | 做法概念 | 適用情境與取捨 |
|---|---|---|
| **Xilinx 官方 `axis_register_slice`** | 支援完整 `tvalid`/`tready` 背壓交握的管線（官方版 `4..7` 用它，`0..3` 用 QICK 自製 `_nb` 無背壓版） | 適合可能塞車的指令流；連續不斷的 DAC 波形流則用輕量的 `_nb` 版即可 |
| **Floorplanning（Pblock）** | 用 `.xdc` 強迫 Vivado 把相連的 IP 擺在物理上相近的位置 | 縮短實體距離、不增加 clock 延遲；但容易造成局部塞車，維護成本高 |
| **IP 內部加 Pipeline** | 把複雜運算拆成多個 clock 分段算 | 瓶頸在「IP 內部邏輯太深」而非「IP 之間線太長」時必用 |
| **換 Vivado 繞線策略** | 如 `proj.tcl` 的 `Performance_NetDelay_high`、`PhysOpt` | 差一點點（例如 WNS = -0.1 ns）時最快的免改電路解法 |
| **降頻（降低時脈）** | 拉長每個 clock 的可用時間（例如 500 MHz → 400 MHz） | 最直接有效，但會犧牲頻寬或取樣率 |



