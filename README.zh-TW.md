# Zerg

[English](README.md) | 繁體中文

> Write the code as you think — one way, and only one way, to do it.

Zerg 是一門**編譯式、通用型程式語言**。編譯器把你的原始碼轉譯成 **C**，再交給 C 編譯器（`cc`）做出原生執行檔。

```text
hello.zg → lexer → parser → type check → C codegen → C17 → cc → ./hello
```

## 開始使用

需要 Go 1.27、`make`，以及在 `PATH` 中名為 `cc` 的 GCC 或 Clang。

```sh
make build                          # bin/zerg0（種子編譯器）、由它建出的 bin/zerg1，以及由 bin/zerg1 建出的 bin/zerg
bin/zerg hello.zg -o hello          # 把 hello.zg 編譯成程式 hello
./hello
```

`make install` 會建出 `zerg` 並安裝為 `~/.local/bin/zerg`；`make install PREFIX=<folder>` 則安裝到別處。
把該 `bin` 加入 `PATH` 後，在任何資料夾都能執行 `zerg hello.zg -o hello`。`zerg0` 不會被安裝：它只能在本 repository
的根目錄執行。先前安裝的 `zerg0` 會保留，可以自行移除。

程式可以由多個檔案組成。在檔案開頭寫 `import "pkg:a/b"`，就能以 `b.f()` 使用 `a/b.zg` 的 `pub` 函式，路徑從
`hello.zg` 的資料夾算起；寫成 `import "pkg:a/b" as c` 則用 `c.f()`。

有 `mod.zg` 的資料夾是一個模組：`import "pkg:parser"` 讀取 `parser/mod.zg`，資料夾外的檔案不能引入其中的其他檔案。
`mod.zg` 中的 `pub import "pkg:parser/expr"` 會公開該檔案，外面以 `parser.expr.f()` 使用。

沒有 `pkg:` 的 `import "io"` 是標準函式庫的模組，標準函式庫以 Zerg 寫成，放在 `src/std`：
`io.read_file(path)` 取得 `path` 的整個檔案，`io.write_file(path, s)` 把整個檔案的內容換成 `s`。
任一個失敗時程式以錯誤結束；無法寫入的檔案保持原樣。

在所有函式之外寫 `const TAB := 9`，就為編譯器算好的一個值取了名稱。整個檔案都能使用它；寫成 `pub const` 時，
其他檔案也能以 `b.TAB` 使用。

命令列是 `zerg [build] <file.zg> -o <out>`。`zerg` 檢查語言的所有規則，並只在既有的 `out` 已經是程式時才會取代它。
`zerg0` 只負責建出 `zerg1`：它不做任何檢查，只認得 `src/compiler` 用到的語法形式；`zerg0 -v` 會記錄每個步驟。
`src/compiler` 有錯誤時，`make build` 會失敗，並在最後顯示由 `zerg1` 指出該錯誤的訊息。
`ZERG_DEBUG_CC=1` 讓 `zerg` 顯示 C compiler 的訊息。
運作方式見 [docs/architecture.zh-TW.md](docs/architecture.zh-TW.md)，
它們寫出的 C 見 [docs/c-contract.zh-TW.md](docs/c-contract.zh-TW.md)，Vim 語法見 [editors/vim](editors/vim/README.md)。

| 指令            | 作用                                                                               |
| --------------- | ---------------------------------------------------------------------------------- |
| `make build`    | 建出 `bin/zerg0`，再以它建出 `bin/zerg1`，再以 `bin/zerg1` 建出 `bin/zerg`         |
| `make test`     | 執行以下所有檢查，不含 `record` 與 `install`                                       |
| `make lint`     | 對所有檔案執行 `pre-commit` hooks，並執行 `go vet`                                 |
| `make grammar`  | 證明 [`GRAMMAR`](GRAMMAR) 只有一種讀法                                             |
| `make testdata` | 執行以 Zerg 寫成的測試；未取得 `testdata` submodule 時略過                         |
| `make record`   | 記錄 `zerg` 對執行類測試的每個切割結果的回答                                       |
| `make same`     | 證明 `zerg1` 與 `zerg` 的行為與產生的 C 都相同                                     |
| `make selfhost` | 證明 `zerg` 能編譯自己，且結果逐位元組相同                                         |
| `make anywhere` | 證明 `zerg` 在任何資料夾都找得到 runtime 與標準函式庫                              |
| `make failures` | 證明 C compiler 失敗時 `zerg` 的回報，以及它隱藏 `cc` 的訊息                       |
| `make files`    | 證明 `io.write_file` 寫入整個檔案，否則什麼都不改變                                |
| `make print`    | 證明 `print` 能寫出每種型別的值，而且不會遺失文字                                  |
| `make why`      | 證明錯誤使 `zerg1` 不結束時，`make build` 仍會說明原因                             |
| `make contract` | 證明產生的 C 與 runtime 都遵循 [C 契約](docs/c-contract.zh-TW.md)                  |
| `make programs` | 以 C 契約的 flags 建出並執行以 Zerg 寫成的測試                                     |
| `make install`  | 把 `zerg`、其 runtime 與標準函式庫安裝到 `PREFIX`（`~/.local`）下，並安裝 Vim 語法 |

`testdata` 中的測試是私有 submodule，所以 GitHub CI 只執行 `make grammar`，並在 Linux 上以 GCC 與 Clang
執行 `make build selfhost anywhere failures files print contract`。`zerg-testdata` 的 CI 每週以相同的 compiler
執行這些測試，也包括 macOS。
`scripts/with-cc.sh gcc make programs` 以指定的 C compiler 作為 `cc` 執行一個指令。

## DDD (Dream-Driven Development)

This project is based on the DDD (dream-driven development) methodology which means the project
is based on what I dream of.

All the features are based on my needs and my dreams.
