---
name: rust-windows-compiler-optimizer
description: Optimize Windows Rust/Cargo build speed, linker (rust-lld), sccache, Cranelift, Cargo profiles, LTO, PGO, and exe size with before/after timing. Use when Cargo builds or links slowly on Windows, checking MSVC/Windows SDK/GNU host triples, editing .cargo/config.toml or [profile.*], tuning target-cpu/crt-static/PGO, or fixing LNK*/0xC000001D/0xE06D7363 build crashes (Windows Rust 編譯太慢、連結太慢、rust-lld、sccache、Cranelift、LTO、PGO、縮小 exe). Do NOT use for Linux/macOS build tuning, Rust code/borrow-checker/Clippy fixes (use rust-dev), or algorithmic/CPU/memory hotspot optimization in Rust code (use rust-performance).
license: MIT
compatibility: Windows 10/11 with PowerShell 5.1 or pwsh 7+. Works across Antigravity (AGY), Claude Code, Codex, and Gemini CLI.
metadata:
  author: stevenke1981
  version: "1.1.0"
  updated: "2026-12-01"
  standard: agentskills.io
---

# Rust Windows Compiler Optimizer

核心紀律：**檢查環境 → 量測基準 → 一次只改一項 → 重跑量測 → 有改善才保留，否則還原**。沒有前後數據，絕不宣稱變快。

`<skill>` 指本 `SKILL.md` 所在資料夾。腳本皆為純 ASCII，同時相容 `pwsh`（PowerShell 7+）與 `powershell`（Windows PowerShell 5.1）。專案內既有規範（`AGENTS.md`、`CLAUDE.md`、`rust-toolchain.toml`）優先於本技能預設值。

## 邊界分流（先確認問題類型）

- **建置／連結慢、`.cargo/config.toml`、`[profile.*]`、Windows MSVC/GNU 工具鏈、PGO、縮小 exe** → 留在**本技能**。
- **`E0xxx` 編譯錯誤、Borrow Checker、Lifetime、Clippy 警告、Rust 語法與重構** → 改用 `rust-dev`。
- **程式執行期 CPU／記憶體配置熱點、演算法複雜度、Criterion 微基準測試** → 改用 `rust-performance`。

## 1. 檢查環境（唯讀，不改設定）

```powershell
pwsh -NoProfile -File "<skill>\scripts\check-env.ps1" -ProjectPath . -Smoke
```

- 加 `-Json` 取得結構化 JSON；`-Smoke` 會在系統暫存目錄實際編譯並執行最小測試程式（分別驗證預設連結器與 `rust-lld`）。
- 結束碼 `0` 表示必要項目齊全，`1` 表示缺少必要建置元件。`WARN` 不一定阻擋建置，但常是設定「看似寫了卻完全沒生效」的主因。
- 缺少工具時先列出清單與用途，取得使用者同意後才安裝，且只裝本次任務需要的工具。

**優先確認 Host Triple：**
若 `rustc -vV` 的 `host` 是 `*-windows-gnu`，寫在 `[target.x86_64-pc-windows-msvc]` 的設定會被 Cargo **靜默忽略**。依影響範圍由小到大處理：

1. 單次指令：`cargo +stable-x86_64-pc-windows-msvc build`
2. 單一專案：`rust-toolchain.toml` 或 `rustup override set stable-x86_64-pc-windows-msvc`
3. 全域預設：`rustup default stable-x86_64-pc-windows-msvc`（影響所有專案，必須先詢問使用者）

若專案刻意依賴 MinGW / GNU ABI，保留 GNU 工具鏈，不要強行切換。

## 2. 定位瓶頸並量測基準

| 症狀或目標 | 第一步診斷 | 必讀參考檔案 |
|---|---|---|
| 改一行程式碼重編要等很久 | 量測增量建置；檢查連結器（`rust-lld`）與 `debug` 等級 | [references/fast-dev.md](references/fast-dev.md) |
| 乾淨建置或多專案重編很慢 | `cargo build --timings`、`cargo tree -d`、`sccache` | [references/fast-dev.md](references/fast-dev.md) |
| 發佈執行檔要更快或更小 | Release profile、`lto`、`target-cpu`、`crt-static`、PGO | [references/release-perf.md](references/release-perf.md) |
| `LNK*`、閃退碼或設定沒生效 | 對照錯誤碼與 Cargo 設定優先序 | [references/troubleshooting.md](references/troubleshooting.md) |

在獨立暫存 `target` 目錄量測乾淨與增量建置（不會污染或刪除專案原本的 `target\`，也不違反禁止常規 `cargo clean` 的限制）：

```powershell
pwsh -NoProfile -File "<skill>\scripts\measure-build.ps1" -ProjectPath . -TouchFile src\lib.rs -Runs 3
```

- 多 crate workspace 可加 `-Package <crate>` 鎖定目標套件。
- `-TouchFile` 僅暫時推進檔案修改時間以觸發增量重編，結束時自動還原原始時間戳。
- 先用 `-CargoConfig` 試跑候選設定、確認有效後再寫入設定檔：

```powershell
pwsh -NoProfile -File "<skill>\scripts\measure-build.ps1" -ProjectPath . -TouchFile src\lib.rs -CargoConfig "target.x86_64-pc-windows-msvc.linker='rust-lld'"
```

若本機預設 host 為 GNU，基準與實驗兩組都必須加上相同的 `-Toolchain stable-x86_64-pc-windows-msvc` 才能公平比較。

## 3. 套用雙軌設定（合併而非覆蓋）

標準範本位於 [assets/cargo-config.toml](assets/cargo-config.toml) 與 [assets/profiles.toml](assets/profiles.toml)。務必先讀取現有檔案再**最小幅度合併**，保留既有註解與無關設定；workspace 的 `[profile.*]` 只能寫在**根目錄** `Cargo.toml`（寫在成員 crate 會被忽略並產生警告）。

```toml
# .cargo/config.toml（專案層級：團隊成員開箱可用）
[target.x86_64-pc-windows-msvc]
linker = "rust-lld"
```

```toml
# Cargo.toml（workspace 根目錄）
[profile.dev]
debug = "line-tables-only"      # 需要在除錯器檢視區域變數時改回 true 或 2

[profile.dev.package."*"]       # 僅最佳化外部相依套件：首次建置較慢，換取執行期流暢
opt-level = 2

[profile.release]
lto = "thin"

[profile.release-max]
inherits = "release"
lto = "fat"
codegen-units = 1
# panic = "abort"               # 確認不依賴 catch_unwind / 測試框架攔截後才啟用
```

- `dev.package."*"` 適合 GUI、遊戲、音訊與影像處理專案；純 CLI 或一般後端服務若無執行期卡頓，不必開啟以免拖慢首次編譯。
- **個人環境 vs. 團隊專案邊界：** `sccache`、`Cranelift` 等依賴額外本機元件的設定屬於個人環境（`~/.cargo/config.toml` 或環境變數），寫入專案版控前必須先向使用者確認，以免其他未安裝成員直接建置失敗。

## 4. 驗證與回歸檢查

1. 執行 `cargo build -v`（或對目標 crate 執行），確認實際傳給 `rustc` 的命令列已包含新參數。
2. 以完全相同的參數重跑 `measure-build.ps1`，比較前後**中位數（Median）**；若差異落在單輪波動範圍內，立即還原該項變更。
3. 執行目標測試（`cargo test`）並實際啟動產出執行檔。注意 `cargo test` 會忽略套件 profile 的 `panic = "abort"`，啟用 `abort` 時必須直接執行編譯出的二進位檔確認行為。
4. 發佈組態額外確認：`.exe` 體積變化、動態/靜態 VC Runtime 相依（`dumpbin /dependents` 或目標機測試），以及最低支援 CPU 等級。

## 5. 輸出契約（Output Contract）

每次任務結束時，依序回報以下 5 項（不貼冗長原始日誌）：

1. **環境與診斷摘要：** Host triple、工具鏈版本、`check-env.ps1` 的 `FAIL` / `WARN` 項目。
2. **實際變更清單：** 修改或新增的設定檔路徑與鍵值（若未修改任何檔案亦明確註明）。
3. **前後量測對照表：** `指標（Clean / Incremental / Exe Size） | 修改前 | 修改後 | 變化幅度`（含輪數與中位數）。
4. **驗證與未驗證項目：** 已跑過的測試／執行檔檢查，以及尚未涵蓋的項目（如跨機器舊 CPU 實測）。
5. **一鍵還原方式：** 如何精準撤銷本次新增的設定。

## 必須避免的錯誤（Windows 專屬陷阱）

- **禁止在 MSVC 使用 `-C link-arg=-fuse-ld=lld`：** 這是 GCC/Clang 參數，`link.exe` 只會印出 `LNK4044` 警告並忽略，實際完全沒換連結器；請用 `linker = "rust-lld"`。
- **禁止盲寫 `linker = "lld-link.exe"`：** 除非確認 LLVM 已在 `PATH`，否則直接用 rustup 隨附的 `rust-lld`。
- **未安裝前禁止寫入 `rustc-wrapper = "sccache"`：** 一旦寫入而找不到執行檔，所有 `cargo` 指令都會直接報錯中斷。
- **注意 `RUSTFLAGS` 覆蓋效應：** 環境變數 `CARGO_ENCODED_RUSTFLAGS` 或 `RUSTFLAGS` 會**整組取代**所有 `config.toml` 內的 `rustflags`，不會自動合併。
- **公開發佈禁止預設 `target-cpu=native`：** 在不支援對應指令集的使用者機器上會直接以 `0xC000001D`（`STATUS_ILLEGAL_INSTRUCTION`）閃退；`x86-64-v3`（需 AVX2/FMA）亦須由使用者明確決定，或改用執行期 `is_x86_feature_detected!`。
- **Cranelift 限制（Nightly x86_64 限定）：** Windows ARM64 尚無 rustup 元件；且在 Windows MSVC 下 `catch_unwind` 與 `#[should_panic]` 會以 `0xE06D7363` 異常終止，跑測試時應切回 LLVM。
- **別指望 `strip = "symbols"` 大幅縮小 MSVC `.exe`：** MSVC 除錯資訊預設分離在 `.pdb`，縮小執行檔請依 [references/release-perf.md](references/release-perf.md) 調整 `lto`、`codegen-units`、`panic` 與相依 feature。
- **禁止自動新增 Windows Defender 排除目錄：** Build script 與 proc-macro 會在建置目錄執行任意程式碼，關閉掃描屬資安降級；優先建議 Windows 11 **Dev Drive（ReFS）**，若使用者仍需排除目錄，僅說明風險由使用者自行操作。
