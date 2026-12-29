# 單元九（架構總審視）：對標 SchusterLab / Upstream QICK 與 QubiC 2.0，務實打造 QICK 2.0 `.bit`

> **版本狀態**：v3.4（2026-12-27，衝突處已對齊 [`DESIGN_PLAN.md`](./DESIGN_PLAN.md)）。

在進場編譯整顆 ZCU216 `.bit` 前，對照兩大開源參考專案與本 repo 真實原始碼，重新校正工程邊界。

---

## 一、橫向對標：SchusterLab / Upstream QICK vs QubiC 2.0 vs QICK 2.0

| 維度 | Upstream QICK / `SchusterLab` (`openquantumhardware/qick`) | LBNL **QubiC 2.0** (`arXiv:2309.10333`) | 我們的 **QICK 2.0** 定位 |
| :--- | :--- | :--- | :--- |
| **核心時序** | `tProc v2`（`c_clk`/`t_clk` 分離、`ARITH`/`DIV`/`LFSR`）；但標準版 `PMEM_AW=12`、`WMEM_AW=10`、`LIFO DEPTH=8`、11-bit jump | **分散式輕量多核**（`500 MHz`，72-bit 命令緩衝）＋ **FPROC** 低延遲回饋 | **Phase 1 借殼 `tProc v2`（記憶體沿用 BRAM）**；**Phase 2 轉分散式多核 + FPROC 風格回饋**，同時消滅 18× `sg_translator` |
| **波形與相位** | `sg_v6`/`int4_v2`/`mixmux8`；實查存在 `signal_gen.v` L354/L372 截斷與 `sg_mux8` 無包絡/無掃頻/`GAIN_REG` 不同步 | **BRAM 包絡重用 ＋ 即時 Virtual-Z（CORDIC）** | 吸收基底波重用 + Virtual-Z；**Mux 邊緣窗與高 SFDR DDS 已完成**（`axis_sg_mux8_v3`）；DRAG 直接寫進波形，不做即時硬體 |
| **Flux / Z 預失真** | `peripherals.py` 僅有 `QICK_XTalk_Compensation` 框架，標準版無完整 DC IIR/FIR 鏈 | 偏重微波 XY 閘 | 專設 **DC-coupled `axis_flux_predist_v1`**：**4 極點高解析 IIR**（配自製 DC 板）；短 FIR 選配，**Crosstalk 先移除（穩定後再評估）** |
| **Readout / PFB** | `pfb_v4` 僅 7 taps/branch、16-bit 內寬、`ddsprod.sv` 純截斷；**`tProc v2` 已內建 Active Reset (`read_and_jump`)** | 硬體狀態分類（GMM）直進 FPROC | Phase 1 沿用官方 PFB（**維持單一 ADC**，可切換 5 組取樣率避開死區）+ 官方 Active Reset，波形記憶體加大到官方 `1,024 / 4,096` 點並補到 `2` 路 `dyn_readout`；長期可選升級 4-Tap（`12–16+` taps、`18–24 bit`、`|0⟩/|1⟩/|2⟩` + Soft LLR） |
| **軟體 / 模擬** | `QickProgramV2` / `AveragerProgramV2` + `slab_qick_calib` 自動校正 | **`QubiC-IR`** + **`qubic_emulator`** | `python/qickv2/`（保留 QICK 寫法 + 輕量 IR + **壓縮 RB `Gate-ID + VZ`** + cycle-accurate 模擬） |
| **多板同步** | **`XCOM`（`arXiv:2603.18977`）**：FMC LVDS，**`<100 ps` 同步、`62–185 ns` 通訊（5–15 板）** | 自訂板間同步鏈路 | **Tier 1 直接沿用 `XCOM`**；**Tier 2（遠期）** `4× zSFP+/SFP28` → 外部 Hub FPGA（100G RoCEv2） |

---

## 二、必須守住的 5 個工程現實

1. **不要從零重畫 ZCU216 外殼（Shell）**：沿用 `v24` 已收斂的 PS + CLK104 + RFDC + DMA，把新 IP 換進 Block Design。
2. **每顆新 IP 先單獨收斂，再進全晶片**：`qick2_216_p1` 一次換上全部新 IP，繞線後 `WNS = -0.617 ns`（96% 失敗端點來自未單獨驗證的 flux IP）且 Tiles 2/3 `Fabric_Freq = 122.880 MHz` 與 `Outclk_Freq = 245.760 MHz` 差 2×，已停用不可上板。現在一次只換一顆。
3. **URAM 要用在對的地方**：ZCU111/4x2/216（DS889）皆有 **80 顆 URAM（22.5 Mb）**，但因「單一時脈、無 `INIT`、固定 `4K×72b`」官方完全沒用（詳見 `12`）；正確用法是放在 **`PMEM`/`DMEM`/`WMEM`、大 `avg_buffer`、壓縮 RB 表、raw burst buffer**，小表與雙時脈 FIFO 續留 BRAM。
4. **以 `v24/mux8_7864_n9_pfb226_weight` 當施工起點，以官方 `rfbv2_standard` 當比較基準**：mux 從 DAC 到 ADC 每一項都不得低於官方（`DESIGN_PLAN.md` 1.1 節）。v24 的用量與時序：`1,042 BRAM (96.5%)` / `0 URAM` / `2,160 DSP (50.6%)` / `160k LUT (37.5%)` / `WNS = +0.021 ns`。
5. **拆成兩顆 `.bit`（雙專案策略）**：
   - **`qick2_216.bit`**：主軸 16-DAC 量子控制。
   - **`emission_1dac.bit`**（之後再做）：`4–8 GHz` 單頻 `≤ 1 ns` 低雜訊底發光偵測（1 DAC + 1 ADC、免類比 Mixer、雙時脈 `2.4576 / 2.21184 GSPS` + 外部 BPF），不與 16-DAC 搶資源或引入開關雜訊。

---

## 三、打造 `qick2_216.bit` + `.hwh` 的 5 步自動化流程

```mermaid
flowchart LR
    S1["Phase 0: flux IP RTL<br/>+ 逐位元模型 + OOC 收斂<br/>+ AXI-Lite / AXIS 封裝"]
    S2["Step 2: Vivado Tcl 打包 IP<br/>(package_ip.tcl → component.xml)"]
    S3["Step 3: 複製 v24 BD<br/>(Tiles 2–3 換成 flux，<br/>改動清單見單元十)"]
    S4["Step 4: Batch 繞線產檔<br/>(qick2_216.bit + .hwh + 報告<br/>對標 v24 baseline)"]
    S5["Step 5: python/qickv2/ 上板<br/>(Tap A raw 驗自製轉接板 SFDR<br/>→ 壓縮 RB → Active Reset)"]

    S1 --> S2 --> S3 --> S4 --> S5
```
