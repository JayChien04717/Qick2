# 單元二：製作與打包自己的 IP

在 Vivado 裡，**IP（Intellectual Property）** 就是可以重複拖曳到 Block Design 畫布上的積木。本單元以 QICK 倉庫裡最經典、結構最完整的迷你 IP——`firmware/ip/axis_constant_iq` 為例，帶你看懂一顆 IP 的組成與打包流程。

---

## 1. 一顆標準 Vivado IP 資料夾長什麼樣？

打開 `firmware/ip/axis_constant_iq/`，裡面只有三個核心部分：

```text
axis_constant_iq/
├── src/
│   ├── axis_constant_iq.vhd   ← 頂層模組（把控制面與資料面組裝起來）
│   ├── axi_slv.vhd            ← AXI-Lite Slave（讓 Python 讀寫暫存器）
│   ├── synchronizer_n.vhd     ← 跨時脈同步器（把慢速設定安全交給高速資料區）
│   └── tb.sv                  ← Testbench（打包前跑模擬驗證用）
├── component.xml              ← ★ IP 的身分證與介面規格書（Vivado 靠它認得這顆積木）
└── xgui/
    └── axis_constant_iq_v1_0.tcl  ← 雙擊積木時跳出來的 GUI 參數視窗（Vivado 自動產生）
```

---

## 2. QICK 自製 IP 的標準內部結構

幾乎所有「可由 Python 控制、又能串流高速資料」的 QICK IP（從最簡單的 `axis_constant_iq` 到複雜的 `axis_signal_gen_v6`、`axis_avg_buffer`），內部都遵循同一套三段式架構：

```mermaid
flowchart LR
    PS["ARM CPU / Python<br/>(s_axi_aclk, 慢速)"] -->|AXI-Lite| SLV["axi_slv<br/>暫存器介面<br/>(收 I/Q、Gain、Start)"]
    SLV --> SYNC["synchronizer_n / FIFO<br/>跨時脈同步 (CDC)"]
    SYNC --> CORE["核心邏輯<br/>(運算 / 波形產生 / 解調)<br/>(m_axis_aclk, 高速)"]
    CORE -->|AXI-Stream| OUT["下游 IP / DAC<br/>(m_axis_tdata, tvalid)"]
```

### 關鍵設計技巧：介面命名慣例
打開 `axis_constant_iq.vhd`，你會發現它的 Port 命名非常規律：
- 控制介面全部以 `s_axi_` 開頭（如 `s_axi_awaddr`、`s_axi_wdata`、`s_axi_rdata`、`s_axi_aclk`）。
- 資料流介面全部以 `m_axis_` 或 `s_axis_` 開頭（如 `m_axis_tdata`、`m_axis_tvalid`、`m_axis_aclk`）。

**為什麼要照這樣命名？** 因為 Vivado 打包 IP 時會自動掃描這些標準字首，直接把 20 根散落的線「捆成一整條 `S_AXI` 和 `M_AXIS` 總線接頭」，在畫布上只要拉一條粗線就接完了！

---

## 3. 從零做一顆 IP 到 Python 呼叫的 5 步流程

### Step 1：寫程式碼 + 先跑模擬（Simulation）
- 寫完 Verilog / SystemVerilog / VHDL 後，先寫一支簡單的 `tb.sv`（Testbench）在 Vivado Simulator 跑模擬。
- 模擬只需幾秒鐘，**務必確認波形正確才去打包與合成**，千萬不要沒模擬就直接編譯 1 小時的 `.bit`。

### Step 2：在 Vivado 打包成 IP（Create and Package New IP）
在 Vivado 上方選單點 `Tools → Create and Package New IP → Package a specified directory`（或打包目前專案），重點檢查三個頁籤：
1. **Identification**：填寫 Vendor（如 `QICK`）、Name、Version。
2. **Ports and Interfaces**：
   - 確認 `s_axi_*` 已自動打包成 `S_AXI`、`m_axis_*` 已打包成 `M_AXIS`。
   - **最常見地雷**：檢查每個時脈接腳的 `ASSOCIATED_BUSIF` 屬性（例如 `s_axi_aclk` 要綁定 `s_axi`，`m_axis_aclk` 要綁定 `m_axis`）。沒綁定的話，放進 Block Design 做 Validate 時會報錯。
3. **Customization Parameters**：挑選哪些 `Generic` / `parameter`（例如位元寬度 `B`、並行數 `N`）要開放給使用者在畫布上雙擊修改。

按下 **Package IP** 後，Vivado 就會自動生成 `component.xml` 和 `xgui/`。

### Step 3：掛載到專案的 IP Repository
將打包好的資料夾放進 `firmware/ip/`，專案就會自動掃描到它（對應 `proj.tcl` 中的 `ip_repo_paths` 與 `update_ip_catalog -rebuild`）。

### Step 4：拉進 Block Design 接線 + 確認位址
1. 在 Block Design 按 `+` 搜尋你的 IP 名稱並拖進畫布。
2. 接上時脈、Reset、AXI-Stream 資料線；點 `Run Connection Automation` 讓 Vivado 自動把 `S_AXI` 接到 `ps8_0_axi_periph`。
3. 打開 **Address Editor**，確認 Vivado 已分配一組記憶體位址給這顆 IP（例如 `0xA000_0000`）。

### Step 5：編譯出 `.bit` + `.hwh`，在 Python 直接控制
- 編譯完成後，你這顆 IP 的名稱與記憶體位址會自動寫進 `.hwh`。
- 在 ZCU216 的 Python（PYNQ / QICK）載入 `.bit` 後，就能直接透過 MMIO 讀寫你在 Step 1 定義的暫存器（例如寫入 `0x00` 改常數值、讀 `0x04` 看狀態）。

---

## 4. 補充：除了「手寫 RTL + 打包 IP」，還有兩種常見做法

| 做法 | 特色 | 什麼時候用？ |
|---|---|---|
| **手寫 Verilog/VHDL + Package IP** | 控制度最高、可跨專案複用、效能最佳 | 正式儀器模組、QICK 核心元件（如 `axis_signal_gen_v6`） |
| **Block Design `Add Module`（免打包）** | 直接把 `.v` / `.vhd` 拖進畫布，不用產生 `component.xml` | 只用在單一專案的小膠水邏輯（Glue Logic）或快速原型測試 |
| **Vitis HLS（C/C++ 轉 IP）** | 用 C++ 寫演算法，工具自動轉成 AXI-Lite / AXI-Stream IP | 複雜數學演算法（濾波器、矩陣運算、ML 推論），想省去手寫狀態機的時間 |
