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
bin/zerg0 hello.zg -o hello         # 把 hello.zg 編譯成程式 hello
./hello
```

`zerg0` 與 `zerg` 的命令列相同：`[build] <file.zg> -o <out>`；`zerg0 -v` 會記錄每個步驟。
兩者都檢查語言的所有規則，並以相同的第一個錯誤與訊息拒絕程式。
兩者都只在既有的 `out` 已經是程式時才會取代它。運作方式見 [docs/architecture.zh-TW.md](docs/architecture.zh-TW.md)，
它們寫出的 C 見 [docs/c-contract.zh-TW.md](docs/c-contract.zh-TW.md)，Vim 語法見 [editors/vim](editors/vim/README.md)。

| 指令            | 作用                                                                             |
| --------------- | -------------------------------------------------------------------------------- |
| `make build`    | 建出 `bin/zerg0`，再以它建出 `bin/zerg1`，再以 `bin/zerg1` 建出 `bin/zerg`       |
| `make test`     | 執行 `lint`、`grammar`、`testdata`、`same`、`selfhost`、`anywhere` 與 `contract` |
| `make lint`     | 對所有檔案執行 `pre-commit` hooks，並執行 `go vet`                               |
| `make grammar`  | 證明 [`GRAMMAR`](GRAMMAR) 只有一種讀法                                           |
| `make testdata` | 執行以 Zerg 寫成的測試；未取得 `testdata` submodule 時略過                       |
| `make record`   | 記錄 `zerg` 對執行類測試的每個切割結果的回答                                     |
| `make same`     | 證明 `zerg1` 與 `zerg` 的行為與產生的 C 都相同                                   |
| `make selfhost` | 證明 `zerg` 能編譯自己，且結果逐位元組相同                                       |
| `make anywhere` | 證明 `zerg` 在任何資料夾都找得到 runtime                                         |
| `make contract` | 證明產生的 C 與 runtime 都遵循 [C 契約](docs/c-contract.zh-TW.md)                |
| `make install`  | 把 `zerg0` 與其 runtime 安裝到 `PREFIX`（`~/.local`）下，並安裝 Vim 語法         |

`testdata` 中的測試是私有 submodule，所以 GitHub CI 只以 GCC 與 Clang 執行 `make grammar` 與
`make build selfhost anywhere contract`。

## DDD (Dream-Driven Development)

This project is based on the DDD (dream-driven development) methodology which means the project
is based on what I dream of.

All the features are based on my needs and my dreams.
