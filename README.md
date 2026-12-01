# rust-windows-compiler-optimizer

An Agent Skill for checking, measuring, and tuning Rust builds on Windows (`v1.1.0`). 給程式碼代理（Claude Code、Codex、Antigravity / AGY、Gemini CLI）使用的 Rust Windows 編譯最佳化技能：先檢查環境，再以量測結果決定設定。

> Looking for the full 3-skill Rust engineering suite (`rust-dev`, `rust-performance`, `rust-windows-compiler-optimizer`)? See **[stevenke1981/rust-skills](https://github.com/stevenke1981/rust-skills)**.

## 功能

- **環境檢查**（唯讀）：host triple（MSVC vs GNU 靜默忽略陷阱）、MSVC、Windows SDK、`rust-lld`、`sccache`、`Cranelift`、`llvm-tools`，以及會「看似有效其實沒作用」的設定。
- **建置量測**：乾淨與增量建置的中位數（支援 `-Package` 指定 workspace 單一套件），使用獨立暫存 `target` 目錄。
- **設定範本**：`dev`、`release`、`release-max`、`profiling` profile 與 `rust-lld`。
- **參考文件**：開發期加速、發佈期效能與 PGO、錯誤對照表。
- **雙向觸發邊界**：與 `rust-dev`（程式碼／Borrow Checker／Clippy 修正）及 `rust-performance`（執行期 CPU／記憶體剖析優化）精準分工。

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
| Shared Agents / Gemini CLI | `agents` | `%USERPROFILE%\.agents\skills` |
| OpenCode（選用） | `opencode` | `%USERPROFILE%\.config\opencode\skills` |

可用逗號指定多個，例如 `-Agent claude,codex,agy`；`-DryRun` 只預覽。既有版本會先移到 `%USERPROFILE%\.agents\skill-backups`（不會留在自動掃描目錄造成重複載入），並以 SHA-256 驗證安裝產物。安裝後請開新的 agent 工作階段。

## 使用

對 agent 說：

- 「檢查我的 Rust 編譯環境」
- 「這個專案增量編譯很慢，幫我量測並改善」
- 「幫我設定發佈用 profile 並縮小 exe」

也可以直接執行：

```powershell
pwsh -NoProfile -File scripts\check-env.ps1 -ProjectPath C:\path\to\project -Smoke
pwsh -NoProfile -File scripts\measure-build.ps1 -ProjectPath C:\path\to\workspace -Package my-crate -TouchFile crates\my-crate\src\lib.rs -Runs 3
```

## 測試

```powershell
pwsh -NoProfile -File tests\run-tests.ps1
```

需要 stable MSVC 工具鏈。測試只寫入暫存目錄。

## 結構

```text
SKILL.md                      入口與流程（agentskills.io 標準）
agents/openai.yaml            Codex UI 與自動觸發策略
references/                   fast-dev、release-perf、troubleshooting
assets/                       Cargo 設定範本
scripts/check-env.ps1         唯讀環境檢查
scripts/measure-build.ps1     建置時間量測（支援 workspace -Package）
scripts/install.ps1           Windows 跨代理安裝與 SHA-256 校驗
scripts/install.sh            POSIX / Git Bash 安裝腳本
tests/run-tests.ps1           自動化整合測試
.github/workflows/ci.yml      GitHub Actions Windows CI
```

## 授權

[MIT](LICENSE)
