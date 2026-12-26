# 單元十一（Phase 2 詳細設計）：分散式 `qctrl_local_seq`、壓縮版無限長 RB 與多核 Timeline IR 編譯器

> **版本狀態**：v3.1（2026-12-26，衝突處已對齊 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md)）。屬於 Phase 2b。**文中以 `307.20 MHz`／`3.255 ns` 計算的數字來自 v2.1，開工前要依 v3.1 時脈重算，並避免 `7:4`／`8:7` 等非整數比 CDC 拍差。**

Phase 1 借殼 `tProc v2` 驗證完所有新世代 TX/RX 物理資料面後，**Phase 2** 將控制核心演進為 **QubiC 2.0 啟發的分散式 Tile-Local 多核架構 + 自動切核 IR 編譯器**。

---

## 一、Phase 2 硬體拓撲：`1 Sync Hub + 5 Local Sequencers + 1 Feedback Router + XCOM`

v3.1 有三個時脈域（RF `491.52`、flux `245.76`、ADC `307.20 MHz`），`t_global` 建議優先選與 RF/flux 成整數倍的基準時脈（`245.76` 或 `491.52 MHz`）以消除拍差：

```mermaid
flowchart TB
    HUB["qctrl_sync_hub<br/>• 48-bit 全域 t_global<br/>• RFDC MTS SYSREF 對齊<br/>• SYNC_BARRIER / XCOM 介面"]
    FBR["qctrl_feedback_router (類 QubiC FPROC)<br/>• 廣播 32-bit state_bus (16 qubits × 2-bit |0>/|1>/|2>)<br/>• 純數位轉送延遲 ~2 clks (~6.5 ns)"]

    S0["Seq_Tile0<br/>(DAC0: 4× RF XY)"]
    S1["Seq_Tile1<br/>(DAC1: 1× RO Mux + 3× RF XY)"]
    S2["Seq_Tile2<br/>(DAC2: 4× DC Flux)"]
    S3["Seq_Tile3<br/>(DAC3: 4× DC Flux)"]
    SRX["Seq_RX<br/>(ADC2: RX Trig + 掃頻步進)"]

    HUB -->|"t_global / barrier_go"| S0 & S1 & S2 & S3 & SRX
    SRX -->|"RX 狀態"| FBR
    FBR -->|"state_bus[31:0]"| S0 & S1 & S2 & S3 & SRX
```

*(註：已對齊 v3.1 —— Tiles 0–1 為 7 路 RF XY + 1 路 RO Mux，Tiles 2–3 為 8 路 DC Flux。)*

---

## 二、`qctrl_local_seq` 精簡指令集（8 條定長 128-bit 指令，參考 QubiC 2.0）

| 指令 | 功能說明 |
| :--- | :--- |
| `PLAY_PULSE` | 將 128-bit 命令推進 TX FWFT Command FIFO（**0-cycle Gapless**） |
| `WAIT_ABS(t)` / `WAIT_REL(dt)` | 等候至 `t_global >= t`（解析度取決於 `t_global` 時脈） |
| `SYNC_BARRIER(mask)` | 向 `qctrl_sync_hub` 舉手，全員到齊同拍放行（跨 Tile 雙閘 / 測量 / `XCOM` 同步） |
| `LOOP_START / LOOP_END` | 4 層零開銷硬體迴圈 |
| `SWEEP_STEP(ch_mask, df/dg/dt)` | 1 clock 同步步進 TX/RX 頻率、增益或延遲 |
| `BRANCH_ON_STATE(q_id, st, pc)` | 讀 `state_bus` 決定分支（如 `\|2⟩` → LRU；**純數位決策 `< 20 ns`，實體 Active Reset round-trip 約 `~200–400 ns`**） |
| `VZ_UPDATE / PAULI_XOR` | 0-cycle Virtual-Z 相位旋轉與 QEC Pauli Frame 更新 |
| `RB_EXEC(ptr, len) / END` | **呼叫壓縮 RB 序列播放器**（讀取 32-bit `Gate-ID + VZ` 表）或結束 |

---

## 三、修正後的無限長 Gapless RB：壓縮串流 + URAM Ping-Pong + Underrun 偵測

> [!WARNING]
> **已修正舊版頻寬盲點**：若 5 顆 Sequencer 同時串流未壓縮 `128-bit` 指令（每 20 ns 1 閘），總頻寬高達 **`5 × 800 = 4,000 MB/s`**，超過典型 DDR4/DMA `> 3,000 MB/s` 預算！

```mermaid
flowchart LR
    DDR["PS/PL DDR4 → SG-DMA<br/>(> 3,000 MB/s 背景補貨)"]
    BA["URAM Bank A<br/>(32b 壓縮 Gate-ID+VZ)"]
    BB["URAM Bank B<br/>(32b 壓縮 Gate-ID+VZ)"]
    DEC["硬體查表展開器<br/>(Gate-ID → 128b cmd + VZ)<br/>＋ underrun_cnt 錯誤計數器"]
    EXEC["qctrl_local_seq<br/>(每 20 ns 1 閘 ≈ 200 MB/s/核<br/>5 核總計 1,000 MB/s!)"]

    DDR -.->|"背景補滿空銀行"| BB
    BA -->|"0-cycle 切換"| DEC --> EXEC
    BB -.-> DEC
```

1. **4× 頻寬壓縮**：每筆 RB gate 只存 **32-bit**（`Gate-ID 8b | VZ phase 16b | flags 8b`），由硬體查小型 native-gate LUT（搭配 QubiC 式單一 $\pi/2$ 基底波）即時展開。**5 核滿載僅 `1,000 MB/s`**，安全餘裕高達 **3 倍**！
2. **URAM 深緩衝**：單核用 URAM 即可放數萬～數十萬筆 32-bit gate，大多數實驗甚至**不需啟動背景 DMA**。
3. **絕不靜默斷裂**：必須實作 **硬體 `underrun_cnt` 暫存器**；若 Linux/DDR4 抖動導致 Bank 沒及時補滿，Python 讀回時立即報錯。

---

## 四、Python `Layer 2 Timeline IR` 多核編譯器（借鏡 `QubiC-IR`）

使用者維持熟悉的單一腳本寫法：

```python
with prog.loop("shots", 1000):
    prog.pulse("q0_xy", "pi_half", gapless=True)
    prog.virtual_z("q0_xy", 90)
    prog.cz_gate("q0_flux", "q1_flux", length_ns=40)
    st = prog.measure("ro_mux", qubits=[0, 1])
    with prog.if_state(st[0], 2):   # 偵測 |2⟩ Leakage!
        prog.pulse("q0_xy", "ef_pi")
```

**4 個編譯 Pass（先在 `qubic_emulator` 風格模擬器驗證過，再上板！）：**
1. **Virtual-Z Folding**：連續相位旋轉編譯期合併（零硬體週期）。
2. **Timeline & Gapless Check**：檢查脈衝重疊、clock 邊界對齊、FIFO 深度。
3. **Auto-Partitioning**：依 Tile 拆成 5 份微程式（`Seq_Tile0..3` + `Seq_RX`），在跨核閘／條件分支／`XCOM` 跨板事件自動插 `SYNC_BARRIER`。
4. **Binary Packing & Compressed RB Chunking**：一般控制流輸出 128-bit 指令；RB 區段自動輸出 **32-bit 壓縮 `Gate-ID + VZ` 陣列**並切分為 URAM/Ping-Pong 區塊。
