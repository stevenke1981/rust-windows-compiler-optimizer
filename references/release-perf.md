# 發佈期效能與大小

## Profile

| 設定 | 效果 | 代價 |
|---|---|---|
| `lto = "thin"` | 跨 crate 最佳化 | 建置變慢 |
| `lto = "fat"` + `codegen-units = 1` | 最佳化空間最大 | 建置明顯變慢、記憶體用量高；未必比 thin 快，要量測 |
| `panic = "abort"` | 較小、少 unwind 路徑 | `catch_unwind` 失效；任一執行緒 panic 都會結束整個程序 |
| `opt-level = "s"` / `"z"` | 較小 | 可能較慢 |

`opt-level = 3` 與 `codegen-units = 16` 是 release 預設值，不用重寫。

## 除錯符號

MSVC 的除錯資訊在獨立 `.pdb`，發佈時不附 `.pdb` 即可。要能解析使用者的當機 dump，保留行號並封存對應的 `.pdb`：

```toml
[profile.release]
debug = "line-tables-only"
split-debuginfo = "packed"
```

縮小 exe 的順序：`lto`、`codegen-units = 1`、`panic = "abort"`、`opt-level = "z"`、移除不用的 feature。每步都記錄大小。

## target-cpu

| 等級 | 代表指令 | 用途 |
|---|---|---|
| 預設（x86-64） | 見 `rustc --print cfg` | 相容性最高 |
| `x86-64-v2` | SSE4.2、POPCNT | 較保守的公開發佈 |
| `x86-64-v3` | AVX2、FMA、BMI | 明確要求新 CPU 的公開發佈 |
| `native` | 本機全部 | 只在本機執行 |

```toml
[target.x86_64-pc-windows-msvc]
rustflags = ["-C", "target-cpu=x86-64-v3"]
```

要同時支援舊 CPU 又用 AVX2，對熱點函式使用 `is_x86_feature_detected!` 執行期分派。沒有指定 `--target` 時，rustflags 也會套用到 build script 與 proc macro；交叉或發佈建置請加 `--target`。

## 靜態 CRT

```toml
[target.x86_64-pc-windows-msvc]
rustflags = ["-C", "target-feature=+crt-static"]
```

免除目標機安裝 VC++ Redistributable。若連結了以動態 CRT 編譯的 C/C++ 函式庫會衝突；與 DLL 外掛交換記憶體時也要避免。

同一個 `rustflags` 鍵不能寫兩次，多個旗標放同一陣列。

## PGO

```powershell
rustup component add llvm-tools --toolchain stable-x86_64-pc-windows-msvc
cargo install cargo-pgo --locked
cargo +stable-x86_64-pc-windows-msvc pgo info
cargo +stable-x86_64-pc-windows-msvc pgo build
# 執行 cargo pgo build 印出的執行檔，跑具代表性的負載，並正常結束程式
cargo +stable-x86_64-pc-windows-msvc pgo optimize
```

- `cargo pgo info` 若只缺 `llvm-bolt`、`merge-fdata`，會顯示 requirements not satisfied，但不影響 PGO；BOLT 是另一項選用功能。
- 程式要正常結束才會寫出 `.profraw`；被強制終止或 abort 時可能沒有資料。
- 訓練負載要像真實使用，否則可能變慢。用另一組負載評估，避免自我驗證。
- 改程式碼或換 rustc 版本後重新收集。
- 只有執行效能確實是瓶頸、且 LTO 已套用後才值得做。

## 檢查組合語言

```powershell
cargo install cargo-show-asm --locked
cargo asm --release --lib crate_name::hot_function
```

出現 `ymm` 只代表使用 AVX 暫存器，不等於變快；以 benchmark（例如 criterion）為準。
