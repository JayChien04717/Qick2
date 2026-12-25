# 單元八（軟體與編譯器架構）：保留 QICK 風格的後端設計、多核編譯與 Gapless 長 RB 實現

決定從 **Milestone 1 & 2（單板完整控制、多模式 Readout 與本地回饋）** 開始實作時，**硬體 IP** 與 **Python / Compiler 後端** 必須從第一天就協同設計（Hardware-Software Co-Design）。本單元針對「保留 QICK 寫作習慣」、「多區域 Sequencer 自動編譯」、以及「超長 RB 與 Pulse-to-Pulse Gapless」給出完整實作架構。

---

## 一、如何實現真正的 Pulse-to-Pulse Gapless（零間隙無縫銜接）？

如果 Sequencer 等前一個脈衝播完才去取下一條指令、查波形表，中間一定會產生數個 clock 的死區（Gap）。要做到 **100% Gapless**，必須靠硬體與編譯器三管齊下：

```mermaid
flowchart LR
    SEQ["qctrl_local_seq<br/>(提前送出未來 8~16 筆指令)"] --> FIFO["TX 內建 Command FIFO<br/>(Look-ahead 預取佇列)"]
    FIFO -->|"最後 1 sample 自動切換<br/>0-cycle 死區"| GEN["Waveform Engine<br/>(BRAM 包絡 + Virtual-Z + DRAG)"]
    GEN --> DAC["RFDC DAC<br/>(連續無縫波形)"]
```

1. **TX IP 內建 Command FIFO（預取佇列）**：
   - `qtx_xy_drive`、`qtx_flux_drive`、`qtx_ro_mux` 的輸入端都內建深度 16–32 的 **Command FIFO**。
   - `qctrl_local_seq` 不必死等前一個脈衝結束，而是提前把接下來幾個脈衝（含目標時間戳 `t_start` 或 `back_to_back` 旗標）推進 FIFO。
   - 當第 $k$ 個脈衝播到**最後一個 clock** 時，波形引擎直接從 FIFO 彈出第 $k+1$ 筆指令，在**下一個 clock 0-cycle 無縫接軌**（同時瞬時更新 Virtual-Z 相位與 BRAM 指標）。
2. **波形長度與時脈邊界對齊**：
   - 因為 RFDC 每個 FPGA clock 同時輸出多個 sample（例如 16 samples/clk），若脈衝長度不是 16 samples 的整數倍，傳統做法會被迫補 0 產生微隙。
   - **進階解法**：① 編譯器預設將常用單/雙量子位元閘長度對齊至 FPGA clock 邊界；② 若真需 sub-clock 解析度，TX IP 透過 **Barrel Shifter（樣本移位器）** 在最後一拍把下一個脈衝的頭接在上一個脈衝的尾。

---

## 二、如何優雅支撐「超長 RB（數千～上萬個隨機 Clifford 閘）」？

1. **極致壓縮波形與指令（Virtual-Z 合成法）**：
   - 任何單量子位元 Clifford 閘都能分解成「最多 2 個固定 $X_{\pi/2}$ 脈衝 ＋ Virtual-Z 相位旋轉」。
   - 因此 `qtx_xy_drive` 的 BRAM 裡只需存 **1 條 $\pi/2$ 波形**，RB 指令中只需傳入 16-bit 相位角，**1 個脈衝 = 1 條精簡指令**，大幅壓縮 PMEM 佔用量。
2. **Ping-Pong PMEM（雙緩衝無縫串流，支援無限長 RB）**：
   - 把 `qctrl_local_seq` 的指令記憶體切成 **Bank A / Bank B** 兩半。
   - 當 Sequencer 正在執行 Bank A 的第 1–4000 個閘時，背景 DMA 悄悄把第 4001–8000 個閘灌進 Bank B；Bank A 跑完最後一拍無縫切到 Bank B，徹底突破片上 BRAM 容量上限！
3. **硬體原生 RB 選項（選配）**：
   - 若未來需要極大量單發隨機序列，可在 Sequencer 裡加一顆超輕量 **PRNG（Xoshiro/LFSR）** 查 Clifford LUT 即時生成序列。

---

## 三、保留 QICK 習慣的四層後端軟體與 Compiler 架構

你可以繼續用自己最習慣的 QICK Python 寫實驗，但把底層重構為乾淨的 **四層解耦架構**：

```mermaid
flowchart TB
    L1["Layer 1: QICK-Style Python Frontend<br/>(declare_gen / add_pulse / pulse / measure / set_readout_mode / set_flux_iir)"]
    L2["Layer 2: Hardware-Agnostic IR (時間軸中間表示層)<br/>• 自動 Virtual-Z 合併<br/>• Gapless 時間衝突檢查<br/>• 自動拆解成多個 Tile-Local Sequencer 程式 + 插入 SYNC"]
    L3["Layer 3: Target Assembler<br/>(編成固定 64/128-bit 二進位指令流 + 波形/權重表)"]
    L4["Layer 4: Thin HAL / Driver (PYNQ / Pyro / gRPC)<br/>(讀 .hwh / hw_manifest.json → AXI-Lite 設定 + DMA 搬運 + 回傳 NumPy)"]

    L1 --> L2 --> L3 --> L4
```

### 為什麼一定要多出「Layer 2（IR 中間層）」？
- **解耦實驗腳本與硬體細節**：你在 Python 裡還是像寫單一程式一樣寫多通道實驗；**Layer 2 Compiler 會自動把整張時間軸拆成各個 `qctrl_local_seq` 的獨立微程式**，並在需要全域對齊（如雙量子位元 CZ 閘、Mid-Circuit Measurement）處自動插入 `SYNC_BARRIER`。
- **編譯期抓錯**：如果兩個脈衝重疊、違反 Gapless 對齊、或超過 FIFO 深度，在 Python 編譯期（幾毫秒內）就會立刻報錯，不用上板盲測。
- **自動最佳化**：連續的 Virtual-Z 旋轉在編譯期自動合併為單一相位值，零硬體開銷。

---

## 四、Milestone 1 & 2 軟硬體同步推進順序

| 階段 | 硬體先做（Vivado IP） | 後端同步做（Python / Compiler） | 驗收目標 |
|---|---|---|---|
| **M1-a** | `qctrl_sync_hub` + 1 顆 `qctrl_local_seq` + `qtx_ro_mux`（含 Command FIFO） | Layer 4 HAL + 精簡 Assembler + QICK-style API | DAC 打出連續 **Gapless** 多音脈衝，示波器確認零間隙 |
| **M1-b** | `qrx_mux_pipeline`（Tap A/B：PFB + 加權積分窗）+ `qrx_capture_hub` | 加入 `set_readout_mode('raw'/'boxcar'/'matched')` | 一鍵完成 TOF（Raw）→ 掃積分窗 → 畫 I/Q Blob → 灌權重表升級 Matched Filter |
| **M2-a** | `qtx_xy_drive`（即時 DRAG + Virtual-Z）+ `qtx_flux_drive`（硬體 IIR 預失真） | Layer 2 IR 加入自動 Virtual-Z 合併與多 Sequencer 自動切分 | 跑通數千閘 **Gapless 長 RB** 與 Flux 即時失真補償 |
| **M2-b** | `qrx_mux_pipeline` Stage 3（3-State + LLR）+ `qctrl_feedback_router` | IR 加入條件分支語法（`if_state(|1⟩ / |2⟩)`） | 實測 < 300 ns Active Reset 與 `|2⟩` Leakage Reduction |
