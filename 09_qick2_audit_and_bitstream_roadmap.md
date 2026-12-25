# 單元九（架構總審視）：對標 SchusterLab / Upstream QICK 與 QubiC 2.0，如何務實打造真正的「QICK 2.0」並產出整顆 `.bit`？

在寫出第一版 RTL 原型後，停下來審視「方向是否正確」、「別人已經踩過哪些坑」、以及「怎麼真正編出能上 ZCU216 跑的 `.bit`」，是最關鍵的工程決策點。

---

## 一、橫向對標：別人的開源架構考慮了什麼？

我們把 **SchusterLab / Upstream QICK (`openquantumhardware/qick`)**、**LBNL 的 QubiC 2.0**、以及**我們規劃的 QICK 2.0** 放在一起對照：

| 維度 | SchusterLab / Upstream QICK (tProc v2) | LBNL QubiC 2.0 (ZCU216) | 我們的 QICK 2.0 目標定位 |
|---|---|---|---|
| **核心時序架構** | 單一強大中央 RISC 軟核（`qick_processor` v2，48-bit 絕對時間、支援函式呼叫與算術），外掛 `qick_com` (XCOM) | **分散式多核心**（每顆 Qubit 配一顆精簡軟核）＋ 獨立回饋路由器 **FPROC** | 吸收兩者優點：**先相容 tProc v2 快速上板**，第二階段演進為 **Tile-Local 分散式 Sequencer + `<20 ns` 本地回饋路由** |
| **超導實驗痛點 (SchusterLab 強項)** | 重視 **DC-coupled Fast Flux（如 Fluxonium）**、多音 Mux Readout (`mixmux8` + `pfb`)、以及 `slab_qick_calib` 自動化校正腳本；已有初步 `axis_weighted_buffer` | 重視 **CORDIC 即時相位（Virtual-Z）**、BRAM 包絡重用、Mid-Circuit Measurement 條件分支 | 補齊雙方尚未整合進單一流水線的硬體缺口：**硬體即時並聯 Flux IIR 預失真**、**硬體即時 DRAG**、**4-Tap 一體化 Readout（含 3-State `\|2⟩` Leakage + Soft LLR）** |
| **多板同步與 QEC** | 外接共用參考時脈 + PMOD Trigger，進階用 FMC **XCOM** 跨板通訊 | 自訂板間低延遲同步鏈路 | **RFDC MTS (`<20 ps`) + 板載 SFP28/GTY 25G 固定延遲光纖 + 100G RoCEv2 GPUDirect RDMA 直通 GPU 解碼** |

---

## 二、誠實自我審視：我們目前的方向對嗎？哪裡必須立刻修正？

### 方向正確的部分（真正有價值的創新點）
1. **問題抓得極準**：Gapless 長 RB、Flux 線路失真即時補償、校正前（Raw/Boxcar）到 QEC（Matched Filter + `|2⟩` Leakage + Soft LLR）免換 `.bit` 一體化管線——這些確實是目前現成開源方案還沒完全打通的痛點。
2. **分散式架構與 LBNL QubiC 2.0 不謀而合**：證明「不要靠單一中央大核拉線跨整顆 ZCU216」是完全正確的演進方向。

### 必須立刻修正的 3 個工程現實（沒改這三點會走冤枉路！）

#### 修正 1：**千萬不要從空白畫布重造 ZCU216 底層外殼（Shell）！**
- 一顆能開機的 ZCU216 `.bit`，有 80% 是基礎水電工程（`zynq_ultra_ps_e`、CLK104 SPI 時脈晶片初始化、`usp_rf_data_converter` Tile 時脈設定、DDR4 MIG、`axi_dma`、以及 PYNQ `.hwh` 自動解析）。從零重兜極易卡在開機或時脈鎖不住。
- **正確做法（借殼上市 / Shell + Custom Engines）**：直接保留官方 `qick_tprocv2_216_standard` 已經驗證過的 **PS + CLK104 + RFDC + DMA 外殼**，把我們自製的 QICK 2.0 IP 當成新積木替換進 Block Design！這樣**每個禮拜都能編出真正能上 ZCU216 實測的 `.bit`**。

#### 修正 2：**從「每拍 1 個 Sample」升級為「SSR 超採樣並行（每拍 8 或 16 個 Samples）」！**
- 我們剛才的 `m1m2_zcu216_core` 原型每拍處理 `1 sample`（32-bit I/Q），拿來驗證邏輯與學流程非常棒；**但真實 ZCU216 的 RFDC 跑在 6–9 GSPS，而 FPGA 跑在 ~400–491.52 MHz，所以 RFDC 的 AXI-Stream 是每拍同時吞吐 8 或 16 個平行 Samples（128-bit 或 256-bit 寬）！**
- 這代表正式上板的 IP 必須寫成 **SSR（Super-Sample Rate）向量化硬體**：
  - **XY / DRAG**：每拍同時從寬 BRAM 讀出 16 個包絡點、平行算 16 點差分與旋轉。
  - **Flux IIR 預失真（最關鍵數學！）**：傳統 `s[n] = a*s[n-1] + b*x[n]` 無法在 1 個 clock 內串行算 16 次，必須改用 **Look-Ahead Parallel IIR（狀態空間展開：用 $a^{16}$ 一次平行算出同拍 16 個輸出點）**！提早發現這點直接省掉後面砍掉重練的時間。

#### 修正 3：**善用倉庫裡現成的 `qick_peripheral_template` 與 `axis_weighted_buffer`**
- 你倉庫裡已經有 `firmware/ip/qick_peripheral_template`（tProc v2 官方預留的外掛協處理器介面）與 `firmware/ip/axis_weighted_buffer`（含初步 `matched_filter.vhd`）。
- **Phase 1 不要急著把 `tProc v2` 換掉**：先把我們的新世代 **SSR TX / Flux IIR / 4-Tap 3-State RX IP** 接在現有 `tProc v2` 後面跑通整顆 `.bit` 與真實 Qubit 實驗；等資料面全穩了，**Phase 2** 再把控制核心換成多顆分散式 `qctrl_local_seq`。

---

## 三、如何真正做出整顆可上板的 `qick2_216.bit` + `qick2_216.hwh`？（5 步實戰流程）

你電腦上已經有 Vivado 2023.1，打造整顆 `.bit` 的標準自動化流水線如下：

```mermaid
flowchart LR
    S1["Step 1: 升級 SSR 向量化 RTL<br/>+ 包上 AXI-Lite Slave<br/>(s_axi_* + 256-bit AXIS)"]
    S2["Step 2: 自動打包成 Vivado IP<br/>(package_ip.tcl → component.xml)<br/>放進 firmware/ip/qick2_*"]
    S3["Step 3: 裁切精簡版 ZCU216 BD<br/>(保留 PS+CLK104+RFDC+DMA+tProc)<br/>換上 QICK 2.0 新 IP"]
    S4["Step 4: 跑 Batch 編譯繞線<br/>(vivado -mode batch -source build.tcl)<br/>產出 qick2_216.bit + .hwh"]
    S5["Step 5: 寫 50 行 Python SocIp Driver<br/>(PYNQ 讀 .hwh 自動綁定)<br/>上板 ZCU216 實測！"]

    S1 --> S2 --> S3 --> S4 --> S5
```

1. **Step 1（SSR 介面與 AXI-Lite 外殼）**：把 IP 的資料匯流排對齊 RFDC 寬度（例如 DAC `256-bit = 16 samples × 16-bit`，PFB 後的解調通道則是降頻後的單流 `32-bit I/Q`，意味著 **我們的 `qrx_mux_pipeline` 其實已經可以直接接在 `axis_pfb_readout_v4` 後面！**）。
2. **Step 2（Tcl 一鍵打包 IP）**：用 Vivado Tcl（`ipx::package_project`）把模組打包進 `firmware/ip/qick2_rx_pipeline/`，生成標準 `component.xml`。
3. **Step 3（建立輕量版 ZCU216 專案 `firmware/projects/qick2_216_mvp/`）**：
   - 複製 `qick_tprocv2_216_standard` 的 `proj.tcl`、`ios.xdc`、`timing.xdc` 與 `bd_2023-1.tcl`。
   - 先刪掉用不到的多餘通道（例如先留 2 路 XY、2 路 Flux、1 組 8-ch Mux Readout），讓每次編譯 `.bit` 的時間從 **2.5 小時縮短到 ~30 分鐘**，Timing 也極容易全綠！
4. **Step 4（全自動 Batch 產出 `.bit` + `.hwh`）**：
   - 執行 `vivado -mode batch -source build_qick2.tcl`，自動跑完 `synth_1` → `impl_1` → `write_bitstream`，輸出 `qick2_216.bit`、`qick2_216.hwh`、`timing.rpt`、`utilization.rpt`。
5. **Step 5（Python 端無縫接軌 `qick_lib`）**：
   - 在 `qick_lib/qick/drivers/` 新增對應的 `SocIp` class（指定 `bindto = ['QICK2:QICK2:qrx_mux_pipeline:1.0']`）。把 `.bit` 和 `.hwh` 丟上 ZCU216，打開 Jupyter `QickSoc(bitfile="qick2_216.bit")` 就能直接控制你的新硬體！
