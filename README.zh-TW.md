# Zerg

[English](README.md) | 繁體中文

> Write the code as you think — one way, and only one way, to do it.

Zerg 是一門**編譯式、通用型程式語言**。編譯器把你的原始碼轉譯成 **C**，再交給 C 編譯器（`cc`）做出原生執行檔。

## Hello, world

```zerg
fn main() {
    print "Hello, Zerg!"
}
```

```sh
zerg run hello.zg                    # build it and run it
zerg hello.zg -o hello               # build the program hello
zerg build -c hello.zg -o hello.c    # write it as one C file, without a C compiler
zerg test                            # run the tests of every _test.zg
zerg lint hello.zg                   # warn about code that has a more standard form
```

`hello.c` 是完整的程式，不再需要 Zerg 的任何東西。在任何有 C 編譯器的機器上，
`cc -std=c17 hello.c -o hello` 就能建出它。

## 特色

| 特色                 | 說明                                                        |
| -------------------- | ----------------------------------------------------------- |
| **只有一種寫法**     | 每個概念只有一種形式，[文法](GRAMMAR)也只有一種讀法         |
| **會教人的錯誤訊息** | 顯示出錯的那一行、說明原因，並常附上修正方式                |
| **靜態型別**         | 由編譯器推導，而且不會自動轉換                              |
| **預設就安全**       | 只有 `mut` 變數能改變；`int` 溢位時程式會結束，不會悄悄繞回 |
| **小而可攜**         | 程式先轉成 C17，再由 GCC 或 Clang 編譯成原生執行檔          |
| **以自己寫成**       | 編譯器本身就是 Zerg 程式，重新編譯自己的結果逐位元組相同    |

錯誤訊息的樣子：

```text
demo.zg:3:5: count is not mut [E220]
  |
3 |     count = count + 1
  |     ^^^^^
  why: only a variable declared with mut can change, and line 2 declares count without it
  help: declare it as mut count := ...
```

## 代碼

`zerg build` 以 `E` 代碼拒絕錯誤的程式。`zerg lint` 以 `L` 代碼警告正確、但有更標準寫法的程式。
第一個數字指出它屬於哪一類：

| 代碼           | `E`：錯誤                 | `L`：警告                    |
| -------------- | ------------------------- | ---------------------------- |
| `E1xx`、`L1xx` | token 與語法              | 有更短的標準寫法，例如 sugar |
| `E2xx`、`L2xx` | import、名稱與宣告        | 多餘或不精確的宣告           |
| `E3xx`、`L3xx` | 型別與常數                | 型別容易誤解的運算           |
| `E4xx`、`L4xx` | 函式的流程、`main` 與測試 | 分支與流程的寫法             |

`zerg explain E220` 說明該代碼的規則，並附上違反它與遵守它的程式。
[docs/errors.zh-TW.md](docs/errors.zh-TW.md) 與 [docs/lint.zh-TW.md](docs/lint.zh-TW.md) 列出所有代碼。

## 開始使用

需要 Go 1.27、`make`，以及在 `PATH` 中名為 `cc` 的 GCC 或 Clang。

```sh
make build      # bin/zerg
make install    # ~/.local/bin/zerg
```

`make help` 會列出其他指令。

## 延伸閱讀

- [docs/language.zh-TW.md](docs/language.zh-TW.md)：Zerg 語言與標準函式庫
- [docs/errors.zh-TW.md](docs/errors.zh-TW.md)：所有錯誤訊息
- [docs/architecture.zh-TW.md](docs/architecture.zh-TW.md)：編譯器如何運作
- [docs/format.zh-TW.md](docs/format.zh-TW.md)：唯一的風格，由 `zerg fmt` 寫出
- [docs/desugar.zh-TW.md](docs/desugar.zh-TW.md)：每種 sugar 代表的程式碼，由 `zerg desugar` 寫出
- [docs/lint.zh-TW.md](docs/lint.zh-TW.md)：`zerg lint` 警告什麼
- [docs/testing.zh-TW.md](docs/testing.zh-TW.md)：`make test` 執行什麼
- [docs/c-contract.zh-TW.md](docs/c-contract.zh-TW.md)：它寫出的 C
- [examples](examples/README.md)：小程式，從簡單到較複雜
- [editors/vim](editors/vim/README.md)：Vim 與 Neovim 的語法，以及存檔時執行 `zerg fmt`

## DDD (Dream-Driven Development)

This project is based on the DDD (dream-driven development) methodology which means the project
is based on what I dream of.

All the features are based on my needs and my dreams.
