# rust-windows-compiler-optimizer

An Agent Skill for checking, measuring and tuning Rust builds on Windows. 給程式碼代理（Claude Code、Codex、Antigravity）使用的 Rust Windows 編譯最佳化技能：先檢查環境，再以量測結果決定設定。

## 功能

- **環境檢查**（唯讀）：host triple、MSVC、Windows SDK、rust-lld、sccache、Cranelift、llvm-tools，以及會「看似有效其實沒作用」的設定。
- **建置量測**：乾淨與增量建置的中位數，使用暫存 target 目錄。
- **設定範本**：dev、release、release-max、profiling profile 與 rust-lld。
- **參考文件**：開發期加速、發佈期效能與 PGO、錯誤對照表。

適用 Windows 10/11；不適用於 Linux/macOS 建置。

## 安裝

```powershell
git clone https://github.com/stevenke1981/rust-windows-compiler-optimizer
cd rust-windows-compiler-optimizer
pwsh -NoProfile -File scripts\install.ps1 -Agent all
```

| Agent | `-Agent` | 目錄 |
|---|---|---|
| Claude Code | `claude` | `%USERPROFILE%\.claude\skills` |
| Codex | `codex` | `%USERPROFILE%\.codex\skills` |
| Antigravity（agy） | `agy` | `%USERPROFILE%\.gemini\config\skills` |

可用逗號指定多個，例如 `-Agent claude,codex`；`-DryRun` 只預覽。既有版本會先移到 `%USERPROFILE%\.agents\skill-backups`。安裝後開新的 agent 工作階段。

## 使用

對 agent 說：

- 「檢查我的 Rust 編譯環境」
- 「這個專案增量編譯很慢，幫我量測並改善」
- 「幫我設定發佈用 profile 並縮小 exe」

也可以直接執行：

```powershell
pwsh -NoProfile -File scripts\check-env.ps1 -ProjectPath C:\path\to\project -Smoke
```

## 測試

```powershell
pwsh -NoProfile -File tests\run-tests.ps1
```

需要 stable MSVC 工具鏈。測試只寫入暫存目錄。

## 結構

```text
SKILL.md                      入口與流程
references/                   fast-dev、release-perf、troubleshooting
assets/                       Cargo 設定範本
scripts/check-env.ps1         唯讀環境檢查
scripts/measure-build.ps1     建置時間量測
scripts/install.ps1           安裝到各 agent
tests/run-tests.ps1           測試
```

## 查證

2026-11-30 以 Rust stable MSVC（Cargo 1.100.0）實測：

- 連結器、profile、rustflags 優先序。
- sccache 0.20.1：含 `regex` 的小專案，release 乾淨建置由 12.5 秒（無快取）降為 1.1 秒（有快取），各測一次。
- cargo-pgo 0.3.0：插樁、收集、最佳化流程可完成；未量測執行速度差異。
- cargo-show-asm 0.2.65：可輸出組合語言。
- Cranelift（nightly 1.102.0）：可建置與執行，但 `catch_unwind` 與 `#[should_panic]` 會讓程序以 `0xE06D7363` 結束。支援平台依當日 nightly manifest。

未實測：ARM64、大型專案上的效益。

## 授權

[MIT](LICENSE)
