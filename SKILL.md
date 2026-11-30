---
name: rust-windows-compiler-optimizer
description: Windows 上的 Rust 編譯與建置最佳化：先檢查環境（MSVC、Windows SDK、rust-lld、sccache、nightly/Cranelift、llvm-tools），再量測、套用並驗證「開發期快編譯」與「發佈期高效能」雙軌設定。當使用者說 Rust/Cargo 編譯太慢、連結太慢、檢查 Rust 編譯環境、設定 .cargo/config.toml 或 Cargo.toml profile、rust-lld、sccache、Cranelift、LTO、PGO、target-cpu、panic=abort、縮小 exe，或遇到 LNK 錯誤、STATUS_ILLEGAL_INSTRUCTION 閃退時使用。Use for slow Rust builds, linker setup, release tuning, PGO or Rust toolchain checks on Windows. 不適用於 Linux/macOS 建置、單純安裝 Rust，或與編譯設定無關的演算法效能問題。
---

# Rust Windows Compiler Optimizer

流程：**檢查 → 量測 → 只改一項 → 再量測 → 保留或還原**。沒有前後數字，就不要宣稱變快。

`<skill>` 指本 SKILL.md 所在資料夾。腳本相容 PowerShell 7 與 5.1（後者把 `pwsh` 換成 `powershell`）。

## 1. 檢查環境（唯讀）

```powershell
pwsh -NoProfile -File "<skill>\scripts\check-env.ps1" -ProjectPath . -Smoke
```

- 加 `-Json` 取得機器可讀輸出；`-Smoke` 會在暫存目錄實際編譯並執行 hello world，分別用預設連結器與 rust-lld。
- 結束碼 `0` 表示必要項目齊全，`1` 表示有必要項目失敗。`WARN` 不擋建置，但通常就是設定「看似有效其實沒作用」的原因。
- 腳本不安裝、不改設定。缺少的工具先列給使用者，得到同意後再裝，只裝這次任務用得到的。

**先看 host triple。** `rustc -vV` 的 host 若是 `*-windows-gnu`，`[target.x86_64-pc-windows-msvc]` 的設定會被靜默忽略。處理方式（由小到大）：

1. 單次：`cargo +stable-x86_64-pc-windows-msvc build`
2. 單一專案：`rustup override set stable-x86_64-pc-windows-msvc`，或 `rust-toolchain.toml`
3. 全域：`rustup default ...`，會影響使用者所有專案，必須先問。

專案若刻意使用 GNU（例如相依 MinGW 函式庫），就留在 GNU，不要強迫遷移。

## 2. 釐清目標並量測基準

| 症狀或需求 | 先做 | 讀 |
|---|---|---|
| 改一行要等很久 | 增量建置量測；rust-lld、debuginfo | [references/fast-dev.md](references/fast-dev.md) |
| 乾淨建置／多專案重複編譯慢 | `cargo build --timings`；sccache | [references/fast-dev.md](references/fast-dev.md) |
| 執行檔要更快、更小 | release profile、target-cpu、PGO | [references/release-perf.md](references/release-perf.md) |
| 錯誤、閃退、設定沒生效 | 對照錯誤表 | [references/troubleshooting.md](references/troubleshooting.md) |

```powershell
pwsh -NoProfile -File "<skill>\scripts\measure-build.ps1" -ProjectPath . -TouchFile src\main.rs -Runs 3
```

腳本使用獨立的暫存 target 目錄，不動專案的 `target\`；`-TouchFile` 只暫時更新檔案時間，結束後還原。用 `-CargoConfig` 可先試設定而不寫檔：

```powershell
pwsh -NoProfile -File "<skill>\scripts\measure-build.ps1" -ProjectPath . -TouchFile src\main.rs -CargoConfig "target.x86_64-pc-windows-msvc.linker='rust-lld'"
```

host 是 GNU 時，兩次都要加 `-Toolchain stable-x86_64-pc-windows-msvc`，否則比較的是同一個設定。

## 3. 套用設定

範本在 [assets/cargo-config.toml](assets/cargo-config.toml) 與 [assets/profiles.toml](assets/profiles.toml)。讀取既有檔案後**合併**，不要整檔覆蓋；workspace 的 `[profile.*]` 只在根 `Cargo.toml` 生效。

```toml
# .cargo/config.toml（專案層級）
[target.x86_64-pc-windows-msvc]
linker = "rust-lld"
```

```toml
# Cargo.toml（workspace 根）
[profile.dev]
debug = "line-tables-only"      # 需要在除錯器看變數時改回 true

[profile.dev.package."*"]       # 只影響非 workspace 成員的相依套件
opt-level = 2

[profile.release]
lto = "thin"

[profile.release-max]
inherits = "release"
lto = "fat"
codegen-units = 1
# panic = "abort"               # 確認不依賴 catch_unwind 後才開
```

`dev.package."*"` 會讓第一次建置變慢，換取開發時執行流暢，適合 UI、遊戲與影像處理；純 CLI 或 CRUD 專案通常不值得。

設定層級：工具偏好（sccache、Cranelift）屬於個人環境，提交到團隊專案會讓沒裝的人直接建置失敗。放在專案層級前先確認使用者要。

## 4. 驗證

1. `cargo build -v`，確認 `rustc` 命令列真的出現新參數。
2. 重跑 `measure-build.ps1`，用同樣參數比較中位數；差距落在各次量測的波動內就還原。
3. `cargo test`，並執行產物。`cargo test` 會忽略 profile 的 `panic` 設定，所以 `panic = "abort"` 要另外跑執行檔確認。
4. 發佈版再檢查檔案大小、相依 DLL，以及在最低規格機器上能否啟動。

## 5. 回報

依序給出：環境檢查結果與 `WARN`、改了哪些檔案、前後量測表（指標／前／後／差異）、未驗證項目、還原方式。

## 必須避免的錯誤

- **不要在 MSVC 用 `-C link-arg=-fuse-ld=lld`**：那是 GCC/Clang 驅動程式的參數，`link.exe` 只回 `LNK4044` 警告並忽略，等於沒換。用 `linker = "rust-lld"`。
- **不要寫 `linker = "lld-link.exe"`**，除非確認 LLVM 在 PATH；rustup 內附可直接使用的是 `rust-lld`。
- **`rustc-wrapper = "sccache"` 在 sccache 未安裝時會讓所有 cargo 建置失敗**，先裝再寫設定。
- **`RUSTFLAGS` 環境變數會整個取代設定檔的 `rustflags`**，不會合併。
- **公開發佈不要用 `target-cpu=native`**，舊 CPU 會 `0xC000001D`（STATUS_ILLEGAL_INSTRUCTION）閃退。`x86-64-v3` 也會排除沒有 AVX2/FMA 的 CPU，須由使用者決定。
- **Cranelift 只用於 dev 且需 nightly**；Windows 上 rustup 元件只支援 x86_64，ARM64 沒有。實測 Windows MSVC 下 panic 無法被攔截：`catch_unwind` 與 `#[should_panic]` 會讓程序以 `0xE06D7363` 結束，所以測試改用 LLVM。
- **不要期待 `strip = "symbols"` 明顯縮小 MSVC exe**：除錯資訊本來就在 `.pdb`。要縮小看 [references/release-perf.md](references/release-perf.md)。
- **不要自動加 Defender 排除項目**：那是降低防護，供應鏈攻擊的 build script 正好在這些目錄執行。優先建議 Dev Drive；使用者要排除時說明風險，由使用者自行操作。
