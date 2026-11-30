# 開發期快速編譯

依「成本低、效益常見」排序，一次套用一項並量測。

## 1. 找出瓶頸

```powershell
cargo build --timings      # 報告在 target\cargo-timings\
```

- 最後一個 crate 很長且多在連結：看連結器與 debuginfo。
- 少數相依套件很長：關閉不需要的 feature、去除重複版本（`cargo tree -d`）。
- build script 或 proc macro 很長：看該套件本身，換連結器沒有幫助。
- 日常只檢查型別時，用 `cargo check` 取代 `cargo build`。

## 2. 連結器：rust-lld

```toml
[target.x86_64-pc-windows-msvc]
linker = "rust-lld"
```

ARM64 主機改用 `[target.aarch64-pc-windows-msvc]`。`rust-lld` 隨 rustup 的 MSVC 工具鏈提供，不需安裝 LLVM，但仍需要 Windows SDK 與 MSVC 的 `.lib`。若某個 C/C++ 相依在 lld 下失敗，移除此行即還原。

設定鍵必須等於實際目標。host 是 `windows-gnu` 且沒有 `--target` 時，這段不會被讀取，也不會有警告。

## 3. 減少除錯資訊

```toml
[profile.dev]
debug = "line-tables-only"   # backtrace 仍有檔名與行號
[profile.dev.package."*"]
debug = false
```

## 4. sccache

適合多專案、切換分支或 CI；對「改一行重編本機 crate」幾乎沒有幫助，因為 sccache 不快取增量編譯的 crate，而 dev 的 workspace 成員預設是增量編譯。相依套件不是增量編譯，所以可受益。

```powershell
cargo install sccache --locked     # 需使用者同意；或 winget install Mozilla.sccache
sccache --version                  # 成功後才寫設定
```

```toml
[build]
rustc-wrapper = "sccache"
```

用 `sccache --show-stats` 看命中率。CI 可設 `CARGO_INCREMENTAL=0` 提高命中率；本機不要設，會讓增量建置變慢。

## 5. Cranelift（nightly，x86_64 Windows）

```powershell
rustup toolchain install nightly-x86_64-pc-windows-msvc
rustup component add rustc-codegen-cranelift-preview --toolchain nightly-x86_64-pc-windows-msvc
$env:CARGO_PROFILE_DEV_CODEGEN_BACKEND = "cranelift"
cargo +nightly-x86_64-pc-windows-msvc build -Zcodegen-backend
Remove-Item Env:CARGO_PROFILE_DEV_CODEGEN_BACKEND
```

先用環境變數試，有效再寫進設定。寫進 `Cargo.toml` 的 `codegen-backend` 會讓 stable 使用者無法建置。遇到不支援的 SIMD 或 inline asm 時，改回 LLVM。

**panic 限制**（2026-11-30 實測，nightly 1.102.0，x86_64 MSVC）：`catch_unwind` 抓不到 panic，`#[should_panic]` 測試會讓整個測試程序以 `0xE06D7363` 崩潰；同一份程式用 LLVM 正常。test profile 繼承 dev，所以 `cargo test` 也會受影響，跑測試前先移除上述環境變數。新版 nightly 可能改善，以當下實測為準。

## 6. 磁碟與防毒

- **Dev Drive**（Windows 11，ReFS）：把原始碼、`CARGO_HOME` 與 `target` 放在受信任的 Dev Drive，Defender 會改用非同步的效能模式掃描，不必關閉防護。
- `CARGO_TARGET_DIR` 可把輸出移到較快的磁碟，但多專案共用同一目錄會互相等待檔案鎖。
- 路徑過長：把專案放在短路徑；啟用 `LongPathsEnabled` 需系統管理員且屬系統設定，先問。
- Defender 排除項目是最後手段，由使用者決定並自行操作。

## 7. 專案結構

- 把大型 crate 拆開，讓常改的程式碼位於相依圖末端。
- 減少大量泛型單態化；公開泛型函式內部委派給非泛型函式。
