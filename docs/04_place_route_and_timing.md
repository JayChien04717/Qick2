# 單元四：佈局、繞線（Place & Route）實務與報告判讀

畫好 Block Design、打包好 IP、寫好 `.xdc` 後，按下 **Generate Bitstream**，Vivado 就會啟動編譯與繞線流程。本單元帶你看懂 Vivado 背後做的 5 個步驟，以及如何像資深工程師一樣判讀 Timing 與 Utilization 報告。

---

## 1. 按下 Generate Bitstream 後的 5 個階段

```mermaid
flowchart LR
    S1["1. Synthesis<br/>(合成)<br/>轉成 LUT/FF/DSP/BRAM"]
    S2["2. Opt Design<br/>(邏輯優化)<br/>刪除冗餘電路"]
    S3["3. Place Design<br/>(佈局)<br/>擺進晶片 2D 實體座標"]
    S4["4. PhysOpt<br/>(物理優化)<br/>複製暫存器/微調位置"]
    S5["5. Route Design<br/>(繞線)<br/>連上金屬線＋算精確延遲"]
    S6["Write Bitstream<br/>輸出 .bit / .hwh"]

    S1 --> S2 --> S3 --> S4 --> S5 --> S6
```

1. **Synthesis（合成）**：把所有 IP 程式碼翻譯成 FPGA 基本元件（LUT、FF、DSP、BRAM）的邏輯連線表（Netlist），此時還沒有實體座標。
2. **Opt Design（邏輯優化）**：把沒用到的訊號、固定常數簡化刪掉。
3. **Place Design（佈局）**：把幾十萬顆元件真正擺進 ZCU216（`xczu49dr`）晶片的實體座標格子裡。
4. **PhysOpt Design（物理優化）**：擺完後若發現某些路徑太長或高扇出（一對多拉太遠），自動複製暫存器或微調元件位置。
5. **Route Design（繞線）**：利用晶片內多層金屬走線網格，把所有元件接腳實際連起來，並計算出最真實的物理延遲（Logic Delay + Net Delay），做最終時序驗收。

---

## 2. 看懂最關鍵的兩份報告

### A. Timing Summary（時序報告）
打開 Vivado 跑完後的 `timing.rpt`，最上面的 `Design Timing Summary` 只要盯緊三個指標，**目標全部 $\ge 0$**：

| 指標 | 全名與白話意義 | 怎麼看？ |
|---|---|---|
| **WNS** | Worst Negative Slack（最差建立時間餘裕） | 全晶片最慢的那條路徑距離下一個 clock 還差多少 ns。<br>**正數 = 提早到達（過關）**；**負數 = 遲到（Setup Violation）**。 |
| **TNS** | Total Negative Slack（總負餘裕）與 Failing Endpoints | 所有遲到路徑的總和與數量。<br>若只有幾條且 WNS ≈ -0.05 ns → 換策略常能救；若上萬條爆掉 → 通常是整個時脈域跑太快或少約束/少管線。 |
| **WHS** | Worst Hold Slack（最差保持時間餘裕） | 訊號**跑太快**衝過頭撞到前一筆資料（Hold Violation）。<br>**必須 $\ge 0$**，一旦負數代表降頻也救不了，絕對不能忽略！ |

### B. Utilization Summary（資源使用率報告）
看四大核心資源的 `Util%`：
- **CLB LUTs**（組合邏輯）
- **CLB Registers / FF**（暫存器）
- **BLOCKRAM / URAM**（內部記憶體）
- **DSPs**（高速乘法累加器）

> **健康指標**：
> - LUT / FF 建議控制在 **70% 以下**（例如 35–60% 非常健康）；一旦超過 80%，繞線會嚴重塞車、Timing 極難收斂。
> - 順手檢查 `Register as Latch` 應為 **`0`**（避免不小心寫出會破壞時序分析的鎖存器）。

---

## 3. 看懂 `proj.tcl` 裡的合成與繞線策略

在官方 ZCU216 的 `firmware/projects/qick_tprocv2_216_standard/proj.tcl` 最底下可以看到：

```tcl
set_property strategy "Flow_PerfOptimized_high" [get_runs synth_1]
set_property strategy "Performance_NetDelay_high" [get_runs impl_1]
```

- 為什麼不用預設策略（Vivado Default）？
- 因為在 ZCU216 這種大晶片＋高頻（400–600 MHz）設計裡，訊號跑不完通常不是「邏輯算太慢（Logic Delay）」，而是「晶片太大、走線太長（**Net Delay**）」。
- **`Performance_NetDelay_high`** 就是告訴 Vivado：佈局與繞線時把「壓低走線延遲」排在第一優先，並開啟更積極的物理優化（`PhysOpt`）。

---

## 4. 遇到紅字（Timing Violation，WNS < 0）的 4 步排查 SOP

當你修改 ZCU216 設計後發現 `WNS < 0`，別慌，照這 4 步查：

1. **先看爆掉的是「跨時脈」還是「同時脈」？**
   - 看 `timing.rpt` 最慘路徑的 `Source Clock` 與 `Destination Clock`。
   - 若兩者不同 → 檢查是不是忘了在 `timing.xdc` 宣告 `set_clock_group -asynchronous`（前提是電路中已確實放好 CDC 同步器！）。
2. **看延遲死在「Logic（邏輯太深）」還是「Route（走線太長）」？**
   - 報告會顯示 `logic XX%, route YY%`：
   - **Route > 65%（走線太長）** → 在 Block Design 長線上插 `axis_register_slice`、換 `Performance_NetDelay_high` / `Performance_Explore` 策略，或用 Pblock 把相連 IP 擺近一點。
   - **Logic 佔比高（Logic Levels 太深）** → 進該 IP 的 Verilog/VHDL 裡加 Pipeline，把複雜運算拆成多拍算。
3. **檢查是不是「高扇出（High Fanout）」**
   - 單一訊號同時驅動上千顆暫存器會造成嚴重走線延遲，可開啟 `PhysOpt` 讓 Vivado 自動複製暫存器分擔負載。
4. **最後手段：微調時脈頻率**
   - 若所有優化都做滿仍差一點點，稍微降低該區域時脈（或提高並行度）往往是投資報酬率最高的解法。
