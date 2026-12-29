# Vivado 模擬紀錄

這個資料夾只放 Vivado 自己的模擬。第 1–4 節是主線 `qick2_216_1b`（v3.4），第 5–7 節是沒有用在 1b 的早期 IP 與封存設計。

- **工具**：Vivado 2023.1 的 xsim，行為模擬（behavioral simulation）。
- **日期與設計版本**：2026-12-28，1b 的 RTL 與 `.hwh` 對應 commit `e5bde7e`。
- **圖的來源**：本頁所有圖都是 Vivado 波形視窗的直接截圖（PNG），沒有用 Python 繪圖，也沒有重畫或修圖。
- **頻譜也是 Vivado 顯示的**：FFT 在模擬裡計算（[`spectrum.sv`](./spectrum.sv)），再當成波形播放，所以時間軸就是頻率軸，各圖會說明怎麼換算。陡峭的邊緣偶爾有小缺口，這是 Vivado 畫線的方式造成的。
- **圖和數字是同一次模擬**：每次模擬的輸出都另外存檔並由程式檢查，通過後才截圖。

## 結果總表

| 模擬 | 驗證內容 | 結果 | 圖 |
| :--- | :--- | :--- | :---: |
| mux 波形 | 1–8 tone 任選、餘弦邊緣、每 tone gain | 16,000 個樣本，與模型 0 個不同 | 1–5 |
| 新舊 mux 頻譜 | 同樣的 1–8 tone，新 mux 與 v24 用的官方 mux | 8 tone SFDR `94.9` 對 `79.9 dBc`，SNR `88.0` 對 `72.6 dB` | 11–12 |
| flux 波形 | 預失真關與開、長波形 | 52,920 個樣本，與模型 0 個不同；平台誤差 `1.31% → 0.0048%` | 6–9 |
| readout 波形 | 一顆 ADC 跨兩個 Nyquist zone 收 8 個 tone | 8 個通道都只收到自己的 tone，振幅誤差 `≤ 0.9%` | 10 |
| mux 完整測試 | 255 種 tone 組合、飽和、脈衝中更新、隨機設定等 16 項 | 295,152 個樣本，0 個不同；131 次暫存器讀回全對 | — |
| flux 完整測試 | 20 µs pulse、飽和、隨機極點、整個記憶體等 11 項 | 182,968 個樣本，0 個不同；61 次暫存器讀回全對 | — |
| Python 驅動 → mux | `qickv2` 編譯的 5 個程式，經官方 `sg_translator` 進 RTL | 42,480 個樣本，0 個不同 | — |
| Python 驅動 → flux | `qickv2` 編譯的 6 種 pulse，經官方 `sg_translator` 進 RTL | 65,928 個樣本，0 個不同 | — |
| readout 5 組 ADC 取樣率 | 每組取樣率各收 8 個 tone | 5 組全部通過，殘餘漣波最差 `−54.1 dB` | — |
| *ADC 切換（封存）* | 兩顆 ADC 之間切換通道 | 24 種切換，0 個錯誤 | 13–14 |
| *早期接收 IP* | 掃頻、四種輸出模式、DDC 頻譜 | 4 項測試通過，SFDR `90.7 dBc` | 15–20 |
| *M1/M2 原型* | 無縫脈衝、flux、同步掃頻、狀態判斷 | 5 項測試通過 | 21–22 |

「模型」是逐位元的 Python 整數模型，RTL 每一個輸出位元都要相同才算通過。把輸出資料故意改壞後，檢查程式都會報錯（mux 與 flux 改 1 個 bit，readout 對調兩個通道）。

## 1. mux：8-tone 讀出訊號產生器

IP：[`axis_sg_mux8_v3`](../ip/axis_sg_mux8_v3/README.md)，時脈 `491.52 MHz`，每個 clock 輸出 16 個樣本（`7.86432 GSPS`）。
測試頻率：`5550、5830、6110、6390、6670、6950、7230、7490 MHz`。

| 訊號 | 意思 |
| :--- | :--- |
| `command_accept` | mux 收下一個 tProc 命令 |
| `command_mask` | 命令選了哪些 tone，每個 bit 代表一個 tone |
| `tones_on` | 目前輸出中的 tone 數 |
| `output_valid` | 正在輸出 |
| `dac_sample` | 送進 DAC 的 16-bit 樣本，縱軸 `±33,000` |

`dac_sample` 是 DAC 內插與類比輸出之前的數位樣本，所以圖上看到的是折疊後的頻率，不是 5.5–7.5 GHz 本身。

**圖 1：Vivado 視窗全貌**（右側波形是圖 5 的內容）

![Vivado 視窗](./fig/vivado_window.png)

**圖 2：1 到 8 個 tone**

![1 到 8 個 tone](./fig/mux_1_tone_count.png)

8 個命令先排進佇列，`tones_on` 依序從 1 變到 8，每段 40 clock（81 ns）。`output_valid` 全程是 1，所以段與段之間沒有空隙。每個 tone 的 gain 固定，因此總振幅隨 tone 數增加，不會自動縮放。

**圖 3：餘弦邊緣，8／3／1 個 tone**

![餘弦邊緣](./fig/mux_2_cosine_edges.png)

三個脈衝用同一組邊緣設定，上升與下降各 16 clock（32.6 ns），任何 tone 數都適用。

**圖 4：命令到輸出的延遲**

![延遲](./fig/mux_3_latency.png)

圖 3 第一個脈衝的開頭放大。從收下命令到開始輸出固定是 32 clock（65.1 ns）。

**圖 5：每個 tone 各自的 gain**

![每個 tone 的 gain](./fig/mux_4_gain_per_tone.png)

一次只開一個 tone，gain 依序設成滿刻度的 8/8、7/8 … 1/8，輸出振幅也依序遞減。

## 2. flux：DC pulse 與預失真

IP：[`axis_flux_predist_v1`](../ip/axis_flux_predist_v1/README.md)，設定與 1b 相同（1 個快極點、3 個慢極點，邊緣記憶體 `N = 11`），時脈 `245.76 MHz`，輸出 `1.96608 GSPS`。

| 訊號 | 意思 |
| :--- | :--- |
| `correction_on` | 預失真是否開啟 |
| `ideal` | 想要的波形 |
| `dac_sample` | RTL 的實際輸出 |
| `at_chip` | 輸出經過線路模型之後，晶片會看到的波形 |
| `error_ppm` | `at_chip` 與 `ideal` 的差，單位是平台高度的百萬分之一（10,000 = 1%） |

線路模型是[計畫 5.3 節](../../docs/DESIGN_PLAN.md)的測例：`8 ns`、`60 ns`、`1 µs`、`30 µs` 四段失真，振幅 `−5%`、`3%`、`−2%`、`1.5%`。**線路模型是 testbench 裡的數學模型，不是量測結果。**

**圖 6：同一個 5 µs pulse，左邊關閉預失真，右邊開啟**

![預失真關與開](./fig/flux_1_off_and_on.png)

- 前三條波形只顯示平台附近（`15,000–16,800`），這樣才看得到 1% 的變化；平台高度是 `15,999`。
- 關閉時，`dac_sample` 是平的，但 `at_chip` 變形。
- 開啟時，`dac_sample` 事先反向變形，`at_chip` 就變平。
- 最下面兩條都是 `error_ppm`：上面的刻度是 `±30,000`（3%），下面是 `±300`（0.03%）。關閉時的誤差遠超過下面的刻度，所以貼在上下邊界。開啟後的誤差只剩 DAC 樣本捨入的大小（1 LSB = 62.5 ppm）。

| 誤差（相對平台高度的最大值） | 平台（邊緣後 5 ns 起） | 關閉後的尾巴 |
| :--- | :---: | :---: |
| 預失真關閉 | 1.31% | 1.29% |
| **預失真開啟** | **0.0048%** | **0.0045%** |

圖中約 `344.7 µs` 有一個小突波：在 pulse 之後才開啟預失真並清除舊狀態時，輸出會有 3 個 clock 的暫態，這裡是平台高度的 0.18%。所以預失真設定要在實驗開始前寫好，不要夾在 pulse 之間。

**圖 7：上升緣放大，預失真關閉**

![上升緣，關閉](./fig/flux_2_edge_off.png)

**圖 8：上升緣放大，預失真開啟**

![上升緣，開啟](./fig/flux_3_edge_on.png)

兩張圖的時間範圍相同（520 ns）。從收下命令到開始輸出固定是 45 clock（183 ns），關閉或開啟預失真都一樣。

**圖 9：8.27 µs 的任意波形**

![長波形](./fig/flux_4_long_envelope.png)

1b 的邊緣記憶體有 2,048 clock（8.33 µs）。這裡用掉其中 2,032 clock，一次播完，中間不用接續。

## 3. readout：一顆 ADC 收 8 個 tone

RTL 是官方的 `axis_pfb_readout_v4`，沒有修改。頻率暫存器由 `qickv2` 依 1b 的 `.hwh` 計算。ADC 取樣率 `2457.6 MSPS`，zone 邊界在 `6144 MHz`，邊界兩側各 4 個 tone。

**圖 10：8 個 tone 每隔 0.75 µs 依序開啟**

![8 個 tone 的 readout](./fig/pfb_1_eight_tones.png)

`adc_i` 是 ADC 輸入，8 個 tone 逐一疊加。`ch0`–`ch7` 是 8 個通道解調後的 I（黃）與 Q（青），縱軸 `±4,000`。每個通道只在自己的 tone 開啟後變成固定值，表示頻率正確，而且沒有混到別的 tone。

| 通道 | tone | 輸出／輸入振幅 | 自己的 tone 開啟前 |
| :---: | :---: | :---: | :---: |
| 0 | `5571.2 MHz` | `1.008–1.009` | `≤ −77.1 dB` |
| 1 | `5998.3 MHz` | `1.004–1.006` | `≤ −77.1 dB` |
| 2 | `5851.1 MHz` | `0.996–0.998` | `≤ −64.1 dB` |
| 3 | `6344.4 MHz` | `1.008–1.009` | `≤ −64.1 dB` |
| 4 | `6486.0 MHz` | `1.007–1.009` | `≤ −62.1 dB` |
| 5 | `6631.8 MHz` | `1.004–1.005` | `≤ −61.1 dB` |
| 6 | `6787.4 MHz` | `0.996–0.998` | `≤ −62.1 dB` |
| 7 | `5703.1 MHz` | `0.992–0.993` | `≤ −64.1 dB` |

- 從 tone 開啟到輸出反應約 `0.58 µs`，這是濾波器本身的延遲。
- 別的 tone 瞬間開啟時，其他通道會有約 `0.4 µs` 的小擾動，表中的數字不含這段時間。
- 圖上的時間軸比實際短 1.7%，因為 testbench 的時脈週期是 `3.2 ns`，實際是 `3.255 ns`。表中的時間已換算。

**5 組 ADC 取樣率**（[`sim_pfb`](../projects/qick2_216_1b/sim_pfb/run.sh)，8 個 tone 同時開啟）：

| ADC 取樣率 | tone 範圍 | 殘餘漣波（最差） | 輸出／輸入振幅 |
| :---: | :---: | :---: | :---: |
| `2457.60 MSPS` | `5571–6787 MHz` | `−54.9 dB` | `0.993–1.009` |
| `2396.16 MSPS` | `5535–6847 MHz` | `−55.8 dB` | `0.992–1.007` |
| `2334.72 MSPS` | `5544–6825 MHz` | `−54.1 dB` | `0.992–1.009` |
| `2211.84 MSPS` | `6040–7285 MHz` | `−56.0 dB` | `0.992–1.009` |
| `2150.40 MSPS` | `5856–7100 MHz` | `−54.3 dB` | `0.995–1.010` |

## 4. 新舊 mux 的頻譜

舊 mux 是官方的 `axis_sg_mux8_v1`（`v24` 用的那一顆），RTL 沒有修改。兩顆收到相同的頻率與相位，各取 4,096 個 16-bit 數位樣本計算頻譜。`sfdr_x10` 與 `snr_x10` 是 dB 值乘以 10，`dBc_x100` 是 dBc 值乘以 100。

**圖 11：8 個 tone 的頻譜，上面是新 mux，下面是舊 mux**

![新舊 mux 頻譜](./fig/spec_1_new_and_stock_mux.png)

時間軸就是頻率：`105,550 ns` 是 `5,550 MHz`，每 1 ns 是 1 MHz。縱軸從 `−120` 到 `+5 dBc`。8 個峰的位置相同，新 mux 的底部低約 15 dB。

**圖 12：1 到 8 個 tone 的 SFDR 與 SNR**

![SFDR 與 SNR](./fig/spec_2_by_number_of_tones.png)

| tone 數 | SFDR 新 | SFDR 舊 | SNR 新 | SNR 舊 |
| :---: | :---: | :---: | :---: | :---: |
| 1 | `113.4 dBc` | `85.6 dBc` | `97.7 dB` | `72.1 dB` |
| 2 | `107.3 dBc` | `83.1 dBc` | `94.5 dB` | `72.5 dB` |
| 3 | `105.5 dBc` | `82.8 dBc` | `92.8 dB` | `72.8 dB` |
| 4 | `101.4 dBc` | `84.2 dBc` | `91.2 dB` | `72.8 dB` |
| 5 | `98.8 dBc` | `82.0 dBc` | `90.3 dB` | `72.6 dB` |
| 6 | `97.7 dBc` | `81.6 dBc` | `89.2 dB` | `72.1 dB` |
| 7 | `94.3 dBc` | `82.0 dBc` | `88.6 dB` | `72.8 dB` |
| 8 | `94.9 dBc` | `79.9 dBc` | `88.0 dB` | `72.6 dB` |

- 4,096 個樣本的頻譜裡，新 mux 的 SFDR 受限於雜訊的峰值。用逐位元模型把樣本數加到 65,536，8 個 tone 是 `97.7 dBc`，所以和 [IP 說明](../ip/axis_sg_mux8_v3/README.md)的 `97.3 dBc`（最差值）不衝突。
- SFDR 以最弱的 tone 為準，沒有計入 0 Hz。
- 這是 DAC 之前的 16-bit 數位樣本。實際的 DAC 是 14-bit，還有類比雜散，上板後兩者的差距會變小。

## 5. ADC 切換（封存，沒有用在 1b）

IP：[`qick2_ro_select`](../ip/qick2_ro_select/README.md)。testbench 給每個樣本一個流水號與來源標記，遺失、重複或混到別的來源都看得出來。

| 訊號 | 意思 |
| :--- | :--- |
| `ch0_wanted_A`、`ch1_wanted_A` | 設定要用 ADC A（1）或 ADC B（0） |
| `ch0_from_A`、`ch1_from_A` | 輸出的樣本實際來自哪一顆 |
| `ch0_number`、`ch1_number` | 樣本的流水號；A 和 B 各自編號，所以切換時會跳到另一顆的號碼 |

**圖 13：兩個通道各自切換**

![兩次切換](./fig/sel_1_two_switches.png)

**圖 14：切換瞬間放大**

![切換瞬間](./fig/sel_2_at_the_switch.png)

通道 0 從 A 的 476 接到 B 的 546，通道 1 從 B 的 545 接到 A 的 477。切換前後的流水號都連續，沒有遺失或混到另一顆的樣本。

## 6. 早期接收 IP（沒有用在 1b）

IP：[`qick2_rx_pipeline`](../ip/qick2_rx_pipeline/README.md)。

**圖 15：寫一次暫存器只前進一步**

![掃頻一步](./fig/rx_1_one_step_per_write.png)

`step_register` 維持 1 很多個時脈，`frequency_word` 只增加一次（十六進位 `10000000 → 11000000 → 12000000`）。

**圖 16：輸出模式與三種狀態**

![模式與狀態](./fig/rx_2_modes_and_states.png)

第 1 次觸發是原始模式，只有 `raw_valid`。第 2 次是狀態模式但回授關閉，有積分值，沒有狀態輸出。後三次開啟回授，輸入由小到大，狀態依序判為 0、1、2。

**圖 17：DDC 輸出頻譜，SFDR `90.7 dBc`**

![DDC 頻譜](./fig/rx_3_spectrum.png)

時間軸就是頻率：`101,000 ns` 是 0 Hz，每 1 ns 是取樣率的 1/1000。最大的雜散在 0 Hz。

**圖 18：DDC 改版前後，SFDR `54.2 → 91.9 dBc`**

![DDC 新舊頻譜](./fig/early_1_ddc_old_and_new.png)

上面是舊版（256 點查表），下面是新版（1,024 點加內插）。

**圖 19：早期的讀出 mux，1、1（掃頻後）、2、8 個 tone**

![早期 mux 頻譜](./fig/early_2_mux_tones.png)

最大的雜散在 0 Hz：1、2、8 個 tone 依序是 `−73.9`、`−67.9`、`−55.8 dBc`。這顆不是 1b 用的 `axis_sg_mux8_v3`。

**圖 20：mux 輸出直接接回接收端**

![回送測試](./fig/early_3_loopback.png)

mux 開啟時，`mixed_i` 降到直流，積分值是 `−13,071,971`；mux 關閉後的第二次觸發，積分值是 0。這項測試沒有設定判斷門檻，所以 `state` 不代表量子位元狀態。

## 7. M1/M2 原型（沒有用在 1b）

RTL：[`m1m2_zcu216_core`](../../m1m2_zcu216_core/README.md)，每個時脈一個樣本的邏輯原型。

**圖 21：五項測試的全貌**

![五項測試](./fig/m1m2_1_all_tests.png)

由左到右：三個無縫 XY 脈衝、flux 預失真、4 步同步掃頻、三種狀態的讀出。最後三次觸發的 `state` 依序是 0、1、2，判為 1 時送出 `reset_pulse`。前 4 次觸發屬於掃頻測試，當時的 `state` 沒有意義。

**圖 22：三個 XY 脈衝之間沒有空隙**

![無縫脈衝](./fig/m1m2_2_gapless_pulses.png)

三個命令先送進佇列，`xy_active` 連續 48 個時脈都是 1。第 2、3 個脈衝各多轉 90 度，所以訊號在 I 與 Q 之間移動。

## 沒有模擬到的部分

- **類比特性**：DAC 與 ADC 的頻寬、雜訊、時脈抖動、鏡像，以及真正的線路失真。這些要上板量。
- **RFDC 的數位濾波器**：DAC 內插沒有包含在模擬裡；ADC 降取樣用理想濾波器代替，所以看不到 zone 邊界附近的滾降。
- **XY 產生器**：1b 使用官方 `axis_signal_gen_v6`，沒有修改，也沒有重新模擬，只檢查了合成、繞線與驅動設定。
- **整顆晶片**：沒有做全晶片模擬。各 IP 分開模擬，IP 之間的連接由 Block Design 驗證、`.hwh` 檢查與繞線報告確認。
- **繞線後時序**：這裡是行為模擬，不含延遲；時序由[繞線報告](../projects/qick2_216_1b/README.md)確認。

## 重新執行

在 Git Bash 執行，`PYTHON` 要有 numpy：

```bash
export PYTHON=<有 numpy 的 python>
../projects/qick2_216_1b/sim_pfb/run.sh ../projects/qick2_216_1b/release/qick2_216_1b.hwh   # 5 組 ADC 取樣率，圖 10 也需要它的輸出
./run.sh                                      # 圖中的模擬與兩個驅動測試，全部通過才會回傳 0；新舊 mux 比較約 2 分鐘
./run.sh early                                # 圖 18–20，另外需要 ip/qick2_ro_mux（不在 GitHub 上）
powershell -ExecutionPolicy Bypass -File shot.ps1     # 開啟 Vivado 並截圖（圖 18–20 另外加 -Kinds early），存到 work/png/
../ip/axis_sg_mux8_v3/tb/run_sim.sh             # mux 完整測試
../ip/axis_flux_predist_v1/tb/run_sim.sh 1 3    # flux 完整測試
```

| 檔案 | 用途 |
| :--- | :--- |
| `wave_*.sv` | 包住原本的 testbench，只加上容易讀的訊號；`wave_spec.sv` 自己產生新舊 mux 的比較 |
| `spectrum.sv` | 在模擬裡計算 FFT、SFDR 與 SNR，並把頻譜播放成波形 |
| `gen_old_mux.tcl` | 產生舊 mux 內部 DDS 的模擬模型 |
| `record.py` | 產生測試內容、檢查輸出、產生波形視窗設定 |
| `replay.py` | 把 `qickv2` 產生的命令送進 RTL 並檢查 |
| `shot.tcl`、`shot.ps1` | 開啟 Vivado 波形視窗並截圖，只擷取 Vivado 自己的視窗 |

想在 Vivado 裡自己看波形：跑完 `run.sh` 後，在 Tcl Console 執行 `open_wave_database work/mux/wave_mux.wdb`，再用 `open_wave_config` 開啟同資料夾的 `.wcfg`。
