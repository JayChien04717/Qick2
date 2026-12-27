# 單元八（軟體與編譯器架構）：`python/qickv2/`、QubiC-IR 啟發多核編譯與壓縮版 Gapless 長 RB

> **版本狀態**：v3.4（2026-12-27，衝突處已對齊 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md)）。Python 套件確定維持獨立的 `python/qickv2/`（2026-12-27 決定）；壓縮 RB 與多核編譯屬於後續階段。

硬體 IP 與 **Python / Compiler 後端** 必須從第一天協同設計。本單元說明如何在保留 QICK 寫作習慣的同時，徹底解決長 RB `compile()` 失敗與未來多核自動編譯。

---

## 一、真正的 Pulse-to-Pulse Gapless（零間隙）

```mermaid
flowchart LR
    SEQ["tProc v2 / qctrl_local_seq<br/>(提前送出未來指令)"] --> FIFO["TX 內建 FWFT Command FIFO<br/>(深度 16–32 預取佇列)"]
    FIFO -->|"最後 1 clock 自動切換<br/>0-cycle 死區"| GEN["SSR Waveform Engine<br/>(單一基底 BRAM + Virtual-Z + DRAG)"]
    GEN --> DAC["RFDC DAC"]
```

1. **FWFT Command FIFO 預取**：TX 引擎播到第 $k$ 個脈衝最後一拍時，零間隙彈出第 $k+1$ 筆指令並同步更新 Virtual-Z 相位。
2. **Clock 邊界對齊**：編譯器預設將長度對齊各通道自己的 fabric 時脈：XY／mux `491.52 MHz`（`2.035 ns`）、flux `245.76 MHz`（`4.069 ns`）；如需 sub-clock 解析度再選配 Barrel Shifter。

---

## 二、徹底根治長 RB `compile()` 失敗（三層方案）

### 為什麼官方 QICK 長 RB 一定會爆？
- 實查 6 個官方 `qick_tprocv2_*_standard` BD：**`PMEM_AW = 12`（4,096 指令）**、**`WMEM_AW = 10`（1,024 筆波形）**、**`DMEM_AW = 14`（16,384 words）**、`LIFO DEPTH = 8`，且 `asm_v2.py` L568 只要 `pmem_size > 2048` 每個跳轉就膨脹成 **2 條指令**。

### QICK 2.0 的根治設計：**不要把 RB unroll 成 128-bit 原始指令！**

1. **單一基底波形重用（借鏡 QubiC 2.0 Virtual-Z 分解法）**：  
   任何單量子位元 Clifford 閘最多只需「2 個固定 $X_{\pi/2}$ 脈衝 + Virtual-Z 相位」。`qtx_xy_drive` BRAM 只需要存 **1 條 $\pi/2$ 波形**，BRAM 用量直接砍到原本 1/10 以下。
2. **32-bit 壓縮 `Gate-ID + Virtual-Z` 序列（URAM + 選配 DDR4 Ping-Pong）**：
   - 把每個 RB gate 壓縮成 **32-bit descriptor**（例如：`[Gate-ID 8b | VZ phase 16b | flags 8b]`），比直接串流 128-bit 原始指令省下 **4 倍頻寬與容量**！
   - **短期（需要長 RB 時再做，不在 Phase 1）**：直接塞進 URAM-backed `DMEM`（輕鬆 `128k–512k` 筆 gate，零 DMA 斷流風險，compile 幾毫秒完成）。
   - **中長期（Phase 2，多核串流）**：5 顆 `qctrl_local_seq` 同時跑每 `20 ns` 一閘時，壓縮格式總頻寬僅 **`5 × 200 MB/s = 1,000 MB/s`**（遠低於 `> 3,000 MB/s` DDR4/DMA 頻寬；原本串流 128-bit 會飆到 `4,000 MB/s` 直接爆掉！），並強制加裝 **硬體 `underrun` 錯誤計數暫存器**（絕不允許靜默斷裂）。
3. **選配硬體 PRNG（LFSR/Xoshiro）**：若要超長無重複隨機測試，可在 Sequencer 內直接查 Clifford LUT 即時生成。

---

## 三、四層解耦軟體架構（`python/qickv2/` 獨立套件，零 `import qick`）

```mermaid
flowchart TB
    L1["Layer 1: QICK-Style Frontend (python/qickv2/)<br/>QickV2Program / AveragerProgramV2 / 相容 slab_qick_calib 自動校正流程"]
    L2["Layer 2: Lightweight Timeline IR (借鏡 QubiC-IR)<br/>• Virtual-Z Folding • Overlap / Clock 對齊檢查<br/>• 壓縮 RB Gate-ID 編譯 • Phase 2 自動拆多核 + 插 SYNC_BARRIER"]
    L3["Layer 3: Target Assembler & DMA Packer<br/>(Phase 1: tProc v2 / Phase 2: 5× 128b + 32b 壓縮 RB 表)"]
    L4["Layer 4: Thin PYNQ HAL + Verilator/xsim Emulator<br/>(讀 .hwh bindto 自動綁定；借鏡 qubic_emulator 免上板盲測)"]

    L1 --> L2 --> L3 --> L4
```

### 為什麼一定要把 Emulator 當一等公民？
借鏡 QubiC 的 **`qubic_emulator`**，改完 IR、壓縮 RB 編譯器或 RTL 後，先在 PC 上跑 cycle-accurate 模擬確認 `0` underrun、`0` overlap 與預期相位，再燒錄上 ZCU216 實測，能省掉大量除錯時間。

---

## 四、軟硬體同步推進順序

| 階段 | 硬體（Vivado IP） | 軟體（`python/qickv2/`） | 驗收門檻 |
| :--- | :--- | :--- | :--- |
| **Phase 0** | flux IP 單獨繞線 | Python 逐位元參考模型＋testbench | 逐位元一致；`245.76 MHz` 時 `WNS ≥ +0.2 ns` |
| **Phase 1** | v24 換上 8 路 flux；精簡 mux | flux／mux 驅動、flux 校正流程（步階響應 → 擬合 → 係數）、ADC 切換、軟體掃頻找 resonator（**都已完成並離線測試**） | 全晶片 `WNS ≥ 0`；flux 步階響應通過；1–8 tone 正確 |
| **Phase 2a** | 選配短 FIR（Crosstalk 先移除，等單路穩定再評估） | 依需要補齊 FIR 校正 | 依 Phase 1 實測資源決定 |
| **Phase 2b** | 分散式多核＋`feedback_router`＋`underrun` 計數＋`XCOM` | IR 自動切核、`SYNC_BARRIER`、`if_state`、壓縮 RB、模擬器 | `0` underrun、`~200–400 ns` 實體 Active Reset、雙板同步 |
