# qick2_216_1b：換上精簡 8-tone mux（Phase 1b）

以 [`qick2_216_1a`](../qick2_216_1a/README.md) 為底，只把官方的 `axis_sg_mux8_v1` 換成 [`qick2_sg_mux8`](../../ip/qick2_sg_mux8/README.md)（DAC 10）。時脈、flux、XY、readout 都和 1a 相同。規格見 [`DESIGN_PLAN.md`](../../../DESIGN_PLAN.md) 第 3 節。

## 建置

步驟和 1a 相同，在這個資料夾執行。`bd_v24_base.tcl`、`bd_1a.tcl`、`timing.xdc`、`ios.xdc`、`check_hwh.py` 直接使用 1a 資料夾裡的檔案；1a 建過的話，沒改到的 IP 會沿用它的快取。

```bash
vivado -mode batch -source proj.tcl
vivado -mode batch -source synth.tcl -tclargs 2
vivado -mode batch -source report.tcl                  # 要看到 @@SYNTH_GATE PASS
python ../qick2_216_1a/check_hwh.py <d_1.hwh>
vivado -mode batch -source impl.tcl                    # 1a 約 7 小時、24.5 GB；時序或繞線沒過就不輸出 .bit
```

## 結果（2026-12-27，Vivado 2023.1）

**合成關卡通過，還沒有繞線，也沒有 `.bit`。** 布局前的時序只是估計，不代表繞線會過。

| | 1b（合成後） | 1a（合成後） |
| :--- | :---: | :---: |
| DSP | 1,772（41.5%），其中 mux 292、flux 472 | 1,920（44.9%） |
| BRAM | 683.5（63.3%） | 935（86.6%） |
| LUT／FF | 186,292（43.8%）／290,354（34.1%） | 201,230（47.3%）／335,298（39.4%） |
| `RFDAC1_CLK` setup 估計（mux 所在的 tile） | `+0.492 ns` | `+0.304 ns` |

- 所有時脈的 setup 估計都是正值，critical CDC 沒有新的項目，兩顆新 IP 的 DSP pipeline 警告是 0。
- `.hwh` 的時脈檢查 24 項全部通過：mux 的命令經過一次跨時脈，`f_time` 是 `245.76 MHz`。
- **mux 驅動**：`python/tests/test_mux_1b.py` 用真正的 `.hwh` 測 1–8 tone，輸出和理想值最多差 1.5 LSB（滿刻度 32,767）。驅動產生的暫存器寫入與命令，重播到 `sg_translator`＋mux RTL，42,480 個輸出樣本和模型逐位元一致。故意放入的 4 個驅動錯誤都被測試抓到。

## 和官方韌體比較

基準是官方 `rfbv2_standard`，完整對照見 [`DESIGN_PLAN.md`](../../../DESIGN_PLAN.md) 1.1 節。

- **mux 輸出端每一項都不低於官方**，ADC 取樣率、降取樣與 PFB 設定和官方相同。
- **還比官方／目標差（繞線前待補齊，v3.4 主線）**：見 [`DESIGN_PLAN.md`](../../../DESIGN_PLAN.md) 6.3 節——(1) PFB `N_BUF/N_WGT` `8 → 10`（`26.7 µs`）、`dyn_readout` `11 → 12`（`13.3 µs`）；(2) 補第 2 路 `axis_dyn_readout_v1`（`IN_PORT_QTY = 11`）；(3) 8 路 flux `N=9 → 11`（`8.33 µs`）；(4) XY `≥ 2 µs`（Tile 1 `N=10`、Tile 0 `N=11`）；(5) Tile 0 升 `9.58464 GSPS`（`599.04 MHz`）。
- **維持單一 ADC（`Tile 2 blk 2`，與官方相同）**：遇到 zone 邊界滾降帶（`2.4576 GSPS` 時是 `6.02–6.27` 與 `7.25–7.50 GHz`），在 `QickSoc` 初始化時從 5 組取樣率切換即可把折痕移開（計畫 3.2 節）。*(原雙 ADC 方案 `1c` 已封存不採用。)*

## 用 Python 控制

flux 與 XY 的用法和 1a 相同。mux 的宣告、脈衝、readout 寫法和官方 QICK 相同，多了邊緣設定：

```python
soc = QickSoc("release/qick2_216_1b.bit")
soc.set_mux_edges(4, 0.0325)                    # 所有 readout 脈衝的上升、下降緣（us），最長 0.13；0 是矩形

class Readout(QickV2Program):
    def _initialize(self, cfg):
        freqs, gains = [6103.7, 6250.0, 6444.4], [0.3, 0.3, 0.4]
        self.declare_gen(ch=4, nqz=2, mux_freqs=freqs, mux_gains=gains, ro_ch=1)
        for ch, f in zip([1, 2, 3], freqs):
            self.declare_readout(ch=ch, length=1.0, freq=f, phase=0, gen_ch=4)
        self.add_pulse(ch=4, name="ro", style="const", length=1.0, mask=[0, 1, 2])

    def _body(self, cfg):
        self.pulse(ch=4, name="ro", t=0)
        self.trigger(ros=[1, 2, 3], t=0.2)
```

**從舊 mux 換過來要改的地方：**

- **gain**：新 mux 不會自動縮小。一起播放的 tone，gain 絕對值相加不能超過 1，超過時 `add_pulse()` 會報錯，不會默默削波。沒寫 `mux_gains` 時每個 tone 都是 1，所以多 tone 一定要自己設。
- **readout 觸發時間**：命令到輸出固定 32 clock（65 ns），和舊 mux 不同，要重新校正。
- **邊緣**：`set_mux_edges()` 只能在沒有輸出時呼叫。邊緣包含在脈衝長度內。
- 連線或重新啟動 `QickSoc` 後，所有 tone 都是關的，邊緣回到矩形。

不需要板子的檢查：`python python/tests/test_mux_1b.py`。
