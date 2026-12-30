# qick2_bundle（ZCU216 韌體整合發布包）

把 `qickv2` Python 套件（純 `main` `a91d8ed`，零相依官方 `qick`）與各已通過繞線的 `.bit`、`.hwh`、`.xdc`、Block Design TCL、繞線後時序/資源/CDC/DRC 報告放在一起，方便直接整包下載與上板。

## 資料夾結構

| 路徑 | 內容 |
| :--- | :--- |
| [`qick2_216_1b/`](./qick2_216_1b/README.md) | **主線 v3.4（推薦）**：新 `axis_sg_mux8_v3` + 8 路 `axis_flux_predist_v1` + 7 路 XY + 單 ADC（`2026-12-29` 改名後重新繞線，`WNS +0.001 ns`） |
| [`qick2_216_1a/`](./qick2_216_1a/README.md) | 早期 Phase 1a：8 路 `axis_flux_predist_v1` + 舊 `axis_sg_mux8_v1`（`2026-12-27` 繞線，`WNS 0.000 ns`） |
| `qickv2/` | 獨立 QICK 2.0 Python 套件（來自 `main` `a91d8ed`，含 `flux`、`mux` 等驅動） |
| `examples/` | `demo_qickv2_usage.py`、`qick2_216_1b_demo.ipynb` |
| `pyproject.toml` | 可在板子上執行 `pip install -e .` 安裝 |

每個韌體子資料夾都包含：
- `.bit` / `.hwh`：燒錄檔與硬體描述檔（必須成對使用）
- `xdc/`：`ios.xdc`（腳位約束）、`timing.xdc`（時脈與 CDC 約束）
- `bd/`：建立該 Block Design 的 TCL 腳本
- `reports/`：繞線後時序（`routed_timing_summary.rpt`、`routed_critical_paths.rpt`、`routed_clock_interaction.rpt`、`routed_result.txt`）、資源（`routed_utilization*.rpt`）、CDC（`routed_cdc*.rpt`）、繞線狀態（`routed_route_status.rpt`）與 DRC（`routed_drc.rpt`）

## 未收錄的版本

- `qick2_216_emission`：僅合成完成，**尚未全晶片繞線、無 `.bit`**。
- `qick2_216_1c`：雙 ADC 封存紀錄，無 `.bit`。
- `qick2_216_p1`：時序未過（`WNS = -0.617 ns`），**不可上板**。
- `m1m2_zcu216_core/qick2_core_307m.bit`：早期原型，無 `.hwh`。

## 快速使用（ZCU216）

```bash
pip install -e .                                                                      # 可選，或在同目錄直接 import qickv2
python examples/demo_qickv2_usage.py --bit qick2_216_1b/qick2_216_1b.bit info
python examples/demo_qickv2_usage.py --bit qick2_216_1b/qick2_216_1b.bit loopback
```

*(註：PYNQ 版本需低於 3.1，與官方 QICK 相同。尚未在實體 ZCU216 上板驗證。)*
