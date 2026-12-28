# 番外篇：專業系統工程師如何構思 DAC / ADC RFSoC 架構？

如果你想從零設計一套自己的高速 DAC / ADC 操作系統（例如量測儀器、雷達、或客製化量子控制器），專業的 FPGA 系統架構師在打開 Vivado、寫第一行程式碼之前，通常會依序完成這 **7 個步驟的架構設計思考**。

---

## Step 1：先切「軟硬體分工邊界（HW / SW Partitioning）」
永遠先問：**哪些事需要 ns ~ μs 等級的精準即時反應？哪些事可以容忍 ms ~ s？**

- **交給軟體（ARM CPU / Python）**：實驗排程、參數計算、編譯波形、非即時分析、畫圖、存檔。
- **交給硬體（FPGA PL）**：ns 級精準觸發與時序、連續不斷的 DAC 波形輸出、ADC 即時解調與累加、超低延遲即時回饋（< 1 μs）。

> **核心心法**：能放軟體的就放軟體（開發快 10 倍、好除錯）；**只有軟體速度或精度（Latency / Jitter）跟不上的部分，才放進 FPGA**。

---

## Step 2：算清楚「資料頻寬與時脈樹預算（Clock & Data Rate Budget）」
這是高速 RFSoC 設計的命脈，從類比需求倒推數位架構：
1. **決定採樣率 $f_s$**：依據目標 RF 頻率與頻寬決定 DAC / ADC 的取樣率（例如 6.4 GSPS）。
2. **用並行化換取合理的 FPGA 時脈**：FPGA 邏輯跑不到 6 GHz（通常抓 250–500 MHz），因此每個 clock 必須同時處理多個 sample（Samples per Clock）。
   - 例如：DAC = 6.4 GSPS，FPGA 時脈 = 400 MHz → 每個 clock 同時送 `16 samples × 16-bit = 256-bit` 寬的資料匯流排。
3. **盡量減少 Clock Domain 數量**：一開始就把全系統有幾個時脈、哪裡需要跨時脈（CDC）畫清楚，不要等電路寫完才補。

---

## Step 3：嚴格切分「控制面（Control Plane）」與「資料面（Data Plane）」
專業架構會把兩種流量徹底分開，並使用標準匯流排介面：
- **控制面（AXI-Lite）**：慢速、偶爾讀寫的設定（頻率、Gain、模式、Start/Stop、狀態旗標）。
- **資料面（AXI-Stream + DMA）**：高速、連續或大批量資料（DAC 波形、ADC 原始資料、IQ 結果、程式灌入）。

> **好處**：介面標準化後，每顆 IP 都能獨立抽換與複用（像 QICK 可以自由替換不同種 Signal Generator，而不影響上游或下游）。

---

## Step 4：決定「控制核心」要多有彈性（FSM vs 軟核處理器）
- **流程固定**（例如單一功能儀器、固定掃描模式）→ 用 **FSM（有限狀態機）+ 暫存器** 即可，最精簡省資源。
- **實驗流程天天變**（需要任意脈衝順序、迴圈、條件分支）→ 像 QICK 一樣在 FPGA 內設計一顆 **專用時序微處理器（tProc）**，把「改實驗」變成「改軟體指令」，避免每次改實驗都要重跑 2 小時 Vivado 編譯。

---

## Step 5：先做「資源與記憶體預算表（Resource Budget）」
動手前先粗估四種關鍵資源，避免做到一半晶片塞不下：
- **BRAM / URAM**：波形表與 ADC 緩衝區需要多大？超過晶片內建記憶體（通常幾十 MB）就必須規劃外部 **DDR4**。
- **DSP Slice**：混頻（DDS / 乘法器）、濾波器（FIR / PFB）各吃多少 DSP × 通道數。
- **LUT / FF 餘裕**：**目標使用率控制在 70% 以下**。一旦超過 80%，後續 Place & Route 會嚴重塞車、Timing 極難過關。

---

## Step 6：預留「可觀測性與除錯後門（Debuggability）」
硬體不像軟體可以隨手 `print()`，一開始就要把除錯機制設計進去：
- **數位/類比 Loopback 路徑**：先確認單純發射→接收沒問題。
- **健康狀態暫存器**：記錄封包計數器、FIFO overflow/underflow、目前狀態機位置。
- **Raw Data Capture 模式**：像 ZCU216 的 raw buffer，能把 ADC 原始波形抓回 Python 檢查。
- **ILA（Integrated Logic Analyzer）**：在關鍵匯流排預留 Vivado 內建邏輯分析儀探針。

---

## Step 7：用 MVP 分階段驗證（千萬不要一次畫完全部！）
沒有人第一天就畫出 16 DAC + 10 ADC 的完整系統，標準迭代節奏如下：
1. **Stage 1（點燈＋通訊）**：PS + 1 顆簡單 AXI-Lite 暫存器，確認 Python 能讀寫 FPGA。
2. **Stage 2（單通迴路）**：加上 RFDC，1 路固定頻率 DAC → 接線進 1 路 ADC → 透過 DMA 讀回 Python 畫出正弦波（確認時脈、RFDC、DMA 全通）。
3. **Stage 3（核心功能）**：加入自己的波形產生器、解調器與控制核心（FSM 或處理器）。
4. **Stage 4（多通道擴展與時序優化）**：複製到多通道，這時再處理跨時脈同步（`cdcsync`）、加管線（`register_slice`）與繞線策略。
