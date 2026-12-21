# 單元三：時脈與 `.xdc` 約束

Block Design 只告訴 Vivado「邏輯上誰連誰」，但 Vivado 並不知道**實體板子的接腳位置**與**多時脈之間的時間規則**。這些資訊都寫在 **`.xdc`（Xilinx Design Constraints）** 約束檔裡。

ZCU216 官方標準版把它拆成兩份非常乾淨的檔案：
- `firmware/projects/qick_tprocv2_216_standard/ios.xdc`（實體接腳與電壓）
- `firmware/projects/qick_tprocv2_216_standard/timing.xdc`（時脈群組與例外路徑）

---

## 1. 讀懂 `ios.xdc`：實體接腳與電壓標準

看 `ios.xdc` 的前兩行：

```tcl
set_property PACKAGE_PIN G15 [get_ports PMOD0_0_LS]
set_property IOSTANDARD LVCMOS18 [get_ports PMOD0_0_LS]
```

- **`PACKAGE_PIN G15`**：把 Block Design 拉出來的外部埠 `PMOD0_0_LS`，綁定到 ZCU216 晶片封裝（BGA）的 `G15` 實體腳位（查詢 ZCU216 官方電路圖 / Master XDC 取得）。
- **`IOSTANDARD LVCMOS18`**：指定電氣標準為 **1.8V**（必須與板子上該 IO Bank 的供電電壓一致，設錯可能無法生成 `.bit`，實務上甚至可能燒毀 IO）。
- 檔案最底下還有 `CLK104_CLK_SPI_MUX_SEL_LS[0:1]`，用來控制 ZCU216 上 **CLK104 時脈子卡** 的 SPI 切換腳位。

> **為什麼 DAC、ADC、DDR4 的幾百根腳位沒有寫在 `ios.xdc` 裡？**  
> 因為 `proj.tcl` 指定了 `board_part "xilinx.com:zcu216:part0:2.0"`，RFDC 與 DDR4 這些固定高速介面已經由 Board File 與 IP 自動帶入約束；只有你自己額外拉出來的 PMOD / GPIO 需要手寫進 `ios.xdc`。

---

## 2. 讀懂 `timing.xdc`：多時脈域與例外路徑

### A. 先找出全系統的 6 大時脈域（第 1–15 行）
ZCU216 內部不是單一時脈，而是同時有 6 個主要時脈在跑：
1. **`clk_axi`**：AXI-Lite 控制時脈（約 100 MHz，來自 PS）。
2. **`clk_core`**：tProc v2 核心邏輯時脈（來自 `clk_core` Clock Wizard）。
3. **`clk_dac2`**：DAC Tile 2 時脈（同時兼任 tProc 的 timing clock）。
4. **`clk_dac0`**：DAC Tile 0 時脈。
5. **`clk_adc2`**：ADC Tile 2 時脈。
6. **`clk_ddr4`**：DDR4 記憶體控制器時脈。

### B. 為什麼要寫 `set_clock_group -asynchronous`？（第 18–81 行）
```tcl
set_clock_group -name clk_tproc_to_dac0 -asynchronous \
    -group [get_clocks $clk_dac2] \
    -group [get_clocks $clk_dac0]
```
- **Vivado 預設很「多疑」**：只要你沒宣告，Vivado 會假設所有時脈都是**同步的**，進而去硬算兩個不同頻率時脈之間極小的最小公倍數相位差（可能只有 0.05 ns），導致繞線器拼命繞卻一定失敗（狂報 Timing Violation）。
- 寫 `set_clock_group -asynchronous` 就是告訴 Vivado：  
  **「這兩組時脈彼此非同步，我自己已經在電路裡放好 CDC 同步器（如 `axis_cdcsync_v1`、`axis_clock_converter`）了，不用硬算它們之間的時序！」**

### C. 為什麼要寫 `set_false_path`？（第 89–93 行）
```tcl
set_false_path -through [get_pins -hier -filter {name =~ */qick_processor_0/trig_*_o}]
set_false_path -through [get_pins -hier -filter {name =~ */rst_dac2/peripheral_aresetn[0]}]
```
- **`set_false_path` = 「這條路徑不需要做時序檢查」**。
- 例如 Reset 訊號只在初始化時拉動、平常靜態不變；或某些觸發訊號在接收端已有專門同步處理。標記為 False Path 可以避免工具浪費資源去優化不重要的路徑，把黃金繞線資源留給真正高速的資料流。

---

## 3. 新手最常踩的兩個 `.xdc` 致命地雷

1. **把 `set_false_path` / `-asynchronous` 當成「消紅字魔法」亂加**
   - `.xdc` 只是告訴檢查員「不要檢查」，**它不會幫你修硬體！**
   - 如果同一個時脈域裡明明跑不完，或者跨時脈卻沒放 CDC 同步器，硬加 `set_false_path` 只是把警報器拔掉——`.bit` 雖然編出來了，上板後卻會隨機當機或資料錯亂。
2. **改了 Block Design 裡的 IP 名字，卻忘記同步改 `.xdc`**
   - `timing.xdc` 是靠字串匹配（如 `*/qick_processor_0/trig_*_o`）抓物件的。改名沒同步更新時，Vivado 會報 `Critical Warning: No objects matched`，該條約束就會悄悄失效。
