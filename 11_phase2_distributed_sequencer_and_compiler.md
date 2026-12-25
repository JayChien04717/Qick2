# 單元十一（Phase 2 詳細設計）：分散式區域時序核（`qctrl_local_seq`）、Ping-Pong 無限長 RB 與多核 Timeline IR 編譯器

Phase 1 借殼 `tProc v2` 驗證完所有新世代 TX/RX 物理資料面後，**Phase 2** 的目標是把「單一中央處理器」升級為 **分散式 Tile-Local 多核架構 + 自動切核編譯器**，徹底解決 16 路全開時的跨晶片繞線瓶頸、無限長 Gapless RB、以及 `< 200 ns` 多態條件回饋。

---

## 一、Phase 2 硬體拓撲：`1 Sync Hub + 5 Local Sequencers + 1 Feedback Router`

```mermaid
flowchart TB
    HUB["qctrl_sync_hub<br/>• 48-bit 全域 t_global<br/>• RFDC MTS SYSREF 對齊<br/>• SYNC_BARRIER 全員同步放行"]
    FBR["qctrl_feedback_router<br/>• 廣播 32-bit 狀態匯流排<br/>  (16 qubits × 2-bit |0>/|1>/|2>)<br/>• 延遲僅 2 clocks (~6.5 ns)"]

    S0["Seq_Tile0<br/>(貼近 DAC0: 4× Flux)"]
    S1["Seq_Tile1<br/>(貼近 DAC1: 3× Flux + 1× RO Mux)"]
    S2["Seq_Tile2<br/>(貼近 DAC2: 4× XY RF)"]
    S3["Seq_Tile3<br/>(貼近 DAC3: 4× XY RF)"]
    SRX["Seq_RX<br/>(貼近 ADC2: RX Trig + 掃頻步進)"]

    HUB -->|"t_global / barrier_go"| S0 & S1 & S2 & S3 & SRX
    SRX -->|"RX 狀態"| FBR
    FBR -->|"state_bus[31:0]"| S0 & S1 & S2 & S3 & SRX
```

- **為什麼這樣擺？** 每顆 `qctrl_local_seq` 物理位置緊貼自己負責的 RFDC Tile，**128-bit 寬指令線只走幾毫米（局部繞線）**，在 `307.20 MHz` 下完全不會像單核 tProc 那樣跨晶片拉爆 Timing！

---

## 二、`qctrl_local_seq` 精簡指令集（8 條定長 128-bit 指令）

不做成肥大的通用 CPU，而是精簡成 **1 clock/指令** 的事件引擎：

| 指令 | 功能說明 |
|---|---|
| `PLAY_PULSE` | 直接將 128-bit 指令推進對應 TX 的 FWFT Command FIFO（達成 **0-cycle Gapless**） |
| `WAIT_ABS(t)` / `WAIT_REL(dt)` | 精準等待至 `t_global >= t`（解析度 `3.255 ns` @ `307.20 MHz`） |
| `SYNC_BARRIER(mask)` | 向 `qctrl_sync_hub` 舉手等待；全員到齊後在**同一個 clock 同時放行**（用於雙量子位元閘 / 測量同步） |
| `LOOP_START / LOOP_END` | 4 層零開銷硬體迴圈 |
| `SWEEP_STEP(ch_mask, df/dg/dt)` | 1 個 clock 同步步進 TX/RX 頻率、增益或延遲（零 CPU 參與） |
| `BRANCH_ON_STATE(q_id, st, pc)` | 讀取 `qctrl_feedback_router` 的 `state_bus`，例如 `if state[q0] == |2⟩ goto LRU`（`< 20 ns` 數位決策） |
| `VZ_UPDATE / PAULI_XOR` | 0-cycle Virtual-Z 相位旋轉與 QEC Pauli Frame 更新 |
| `BANK_SWAP / END` | 觸發 Ping-Pong PMEM 銀行切換或結束實驗 |

---

## 三、無限長 Gapless RB 核心機關：Ping-Pong PMEM（雙緩衝串流）

```mermaid
flowchart LR
    DMA["PS DDR4 → AXI-DMA<br/>(> 3,000 MB/s 背景補貨)"]
    BA["PMEM Bank A<br/>(4,096 條指令)"]
    BB["PMEM Bank B<br/>(4,096 條指令)"]
    EXEC["qctrl_local_seq 執行引擎<br/>(每 20 ns 1 閘 ≈ 800 MB/s)"]

    DMA -.->|"背景寫入空銀行"| BB
    BA -->|"正在執行 (0-cycle 切換)"| EXEC
    BB -.->|"Bank A 跑完無縫接軌"| EXEC
```

- 每顆 Sequencer 配兩塊各 4,096 條指令的 BRAM（Bank A / Bank B）。
- 跑 10,000+ 閘超長 RB 時：Sequencer 正在跑 Bank A，DMA 在背景悄悄把下一批 4,096 閘灌進 Bank B；Bank A 跑完最後一拍 **0-cycle 無縫跳進 Bank B** 並通知 DMA 補貨 Bank A。
- 頻寬餘裕高達 **4 倍**（DMA `> 3 GB/s` vs 消耗 `~0.8 GB/s`），徹底突破片上 BRAM 容量天花板！

---

## 四、Phase 2 的靈魂：Python Layer 2 Timeline IR 多核編譯器

使用者在 Python 端**完全不需要手動寫 5 支程式**，維持熟悉的 QICK 單一腳本寫法：

```python
with prog.loop("shots", 1000):
    prog.pulse("q0_xy", "pi_half", gapless=True)
    prog.virtual_z("q0_xy", 90)
    prog.cz_gate("q0_flux", "q1_flux", length_ns=40)   # 跨 Tile 雙量子位元閘
    st = prog.measure("ro_mux", qubits=[0, 1])
    with prog.if_state(st[0], 2):                      # 偵測 |2> Leakage!
        prog.pulse("q0_xy", "ef_pi")
```

**Layer 2 Compiler 在幾毫秒內自動執行 4 個 Pass：**
1. **Pass 1 — Virtual-Z Folding**：將連續 Virtual-Z 合併進下一個脈衝相位（零硬體時間）。
2. **Pass 2 — Timeline & Gapless Check**：檢查脈衝時間重疊、驗證 `gapless=True` 是否對齊 clock 邊界，有錯直接於編譯期報錯。
3. **Pass 3 — Auto-Partitioning（自動切核）**：依通道所屬 Tile 自動將單一時間軸拆成 **5 份獨立微程式**（`Seq_Tile0..3` + `Seq_RX`），並在跨核閘（如 `cz_gate`）與條件分支（`if_state`）自動安插 `SYNC_BARRIER`。
4. **Pass 4 — 128-bit Binary Packing & Ping-Pong Chunking**：輸出 128-bit 機器碼；若超過單 Bank 4,096 條指令，自動切分為 Ping-Pong DMA 串流區塊。
