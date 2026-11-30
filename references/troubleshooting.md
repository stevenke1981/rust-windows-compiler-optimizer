# 錯誤對照表

| 現象 | 原因 | 處理 |
|---|---|---|
| `linker 'link.exe' not found` | 缺 VC Tools 或未被偵測 | 安裝 Build Tools 的「使用 C++ 的桌面開發」，重開終端機 |
| `LNK1181` 找不到 `kernel32.lib` | 缺 Windows SDK | 在 Visual Studio Installer 加裝 SDK |
| `LNK4044` 已忽略 `/fuse-ld=lld` | 在 MSVC 使用 GCC 參數 | 移除並改 `linker = "rust-lld"` |
| `linker 'lld-link.exe' not found` | LLVM 不在 PATH | 改 `rust-lld` |
| `could not execute process 'sccache ...'` | 設了 wrapper 但沒裝 | 安裝或移除 `rustc-wrapper` |
| config 沒作用、也沒警告 | host 是 gnu，設定寫在 msvc 目標 | 指定 msvc 工具鏈或 `--target` |
| rustflags 沒作用 | `RUSTFLAGS` 或 `CARGO_ENCODED_RUSTFLAGS` 環境變數取代 | 清除環境變數 |
| 缺少 Cargo feature `codegen-backend` | 在 stable 使用 Cranelift | 用 nightly 或移除設定 |
| panic 後以 `0xE06D7363` 結束、`catch_unwind` 無效 | 使用 Cranelift 後端 | 該專案或測試改回 LLVM |
| `0xC000001D` | CPU 不支援指令 | 降低 `target-cpu` |
| `0xC0000135` | 缺 DLL（常見為 VC runtime） | 裝 Redistributable 或 `crt-static` |
| `0xC0000005` 只在最佳化版出現 | 多半是 `unsafe` 未定義行為 | 先查 UB（Miri、sanitizer），不要用降最佳化掩蓋 |
| `os error 5` / `os error 32` | exe 仍在執行、防毒或 IDE 鎖檔 | 關閉程序；rust-analyzer 可設獨立 target 目錄 |
| `Blocking waiting for file lock` | 另一個 cargo 共用 target | 等待或分開 target |
| `profiles for the non root package will be ignored` | profile 寫在 workspace 成員 | 移到根 `Cargo.toml` |
| PGO 沒有 `.profraw` | 程式未正常結束或路徑無寫入權 | 正常關閉再試 |
| stable 的 gnu 與 msvc 版本不同 | 各工具鏈分開更新 | 比較 `rustc +<toolchain> -V`，必要時 `rustup update` |

設定優先序（高到低）：`--config` > 環境變數 > 專案 `.cargo/config.toml` > 上層目錄 > `%USERPROFILE%\.cargo\config.toml`。

rustflags 來源互斥，取第一個存在者：`CARGO_ENCODED_RUSTFLAGS` > `RUSTFLAGS` > `target.*.rustflags` > `build.rustflags`。

還原：刪除新增的設定行即可。改 rustflags 會觸發全部重編，屬正常現象。
