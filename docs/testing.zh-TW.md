---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# Zerg 的測試

[English](testing.md) | 繁體中文

本文譯自 [testing.md](testing.md)；兩者不一致時，以英文版為準。

`make test` 執行什麼，以及以 Zerg 寫成的測試如何運作。

## make test 執行的檢查

每個步驟都是獨立的 target，`make help` 不列出它們：

| 指令              | 作用                                                                                         |
| ----------------- | -------------------------------------------------------------------------------------------- |
| `make lint`       | 對所有檔案執行 `pre-commit` hooks，並執行 `go vet` 與 `zerg lint`                            |
| `make grammar`    | 證明 [`GRAMMAR`](../GRAMMAR) 只有一種讀法                                                    |
| `make testdata`   | 執行以 Zerg 寫成的測試；未取得 `testdata` submodule 時略過                                   |
| `make same`       | 證明 `zerg1` 與 `zerg` 的行為與產生的 C 都相同                                               |
| `make selfhost`   | 證明 `zerg` 能編譯自己，且結果逐位元組相同                                                   |
| `make anywhere`   | 證明 `zerg` 在任何資料夾都找得到 runtime 與標準函式庫                                        |
| `make failures`   | 證明 C compiler 失敗時 `zerg` 的回報，以及它隱藏 `cc` 的訊息                                 |
| `make objects`    | 證明程式的每個檔案都成為各自的目的檔                                                         |
| `make cache`      | 證明建置只從快取取用沒有改變的檔案，而且結果相同                                             |
| `make primitives` | 證明 `zerg0` 與 `zerg` 的 [primitive](architecture.zh-TW.md#以-zerg-寫成的-runtime) 行為相同 |
| `make items`      | 證明每種項目型別的 list 的 `==`、文字與釋放，而且 C 中沒有其他的項目型別                     |
| `make run`        | 證明 `zerg run` 與先建置再執行的結果相同，而且不留下任何檔案                                 |
| `make testfiles`  | 證明 `zerg test` 執行哪些測試、如何回報每一個，而且不留下任何檔案                            |
| `make files`      | 證明 `io` 讀寫整個檔案，而且 `str` 一定是 UTF-8                                              |
| `make print`      | 證明 `print` 能寫出每種型別的值與 list，而且不會遺失文字                                     |
| `make fmt`        | 證明 `zerg fmt` 寫出[唯一的風格](format.zh-TW.md)，且不改變行為                              |
| `make desugar`    | 證明 `zerg desugar` 不留下任何 [sugar](desugar.zh-TW.md)，且不改變行為                       |
| `make vim`        | 證明 Vim 與 Neovim 存檔時執行 `zerg fmt`，而且不會遺失任何內容                               |
| `make examples`   | 執行 `examples/` 中的每個程式，並與它的 `.out` 比對輸出                                      |
| `make explain`    | 證明 [`zerg lint`](lint.zh-TW.md) 的輸出，以及每個代碼的兩個範例                             |
| `make why`        | 證明錯誤使 `zerg1` 不結束時，`make build` 仍會說明原因                                       |
| `make gate`       | 以假的 `gh` 證明 `design-gate` 檢查會擋下哪些 pull request                                   |
| `make limits`     | 證明[時間限制](#時間限制)只停下太慢或卡住的指令                                              |
| `make contract`   | 證明產生的 C 與 runtime 都遵循 [C 契約](c-contract.zh-TW.md)                                 |
| `make programs`   | 以 C 契約的 flags 建出並執行以 Zerg 寫成的測試                                               |
| `make single`     | 證明 `zerg build -c` 的一個 C 檔案能建出與一般建置相同的程式                                 |

`make lint` 以 `scripts/lint.sh` 對 Zerg 自己的原始碼執行 [`zerg lint`](lint.zh-TW.md)：compiler 與 `examples/` 中的
每個程式。它列出每個程式的所有警告，最後才以失敗結束。

`make fmt` 也把 repository 中的程式的每個 `\n` 換成 `\r\n` 再建出，證明 `zerg` 的輸出與產生的 C 都相同。
這些檔案由它自己寫出，因為 git 可能改變檔案的換行。

`scripts/desugar` 中每種 sugar 都有一個程式，改寫後的結果在 `scripts/desugar/plain`，由 `make desugar` 比對。
[語言](language.zh-TW.md#sugar)的某種 sugar 沒有程式或規則時，它會失敗。
它也執行去除 sugar 後的範例、compiler 與 `testdata/run` 的每個測試。

`testdata` 中的測試是私有 submodule，所以 GitHub CI 只執行 `make grammar`，並在 Linux 上以 GCC 與 Clang
執行 `make build selfhost anywhere failures objects cache primitives items run testfiles files print fmt desugar vim examples`
與 `make explain gate limits contract single`，最後執行 `scripts/lint.sh`。
`zerg-testdata` 的 CI 每週以相同的 compiler 執行這些測試，也包括 macOS。
`scripts/with-cc.sh gcc make programs` 以指定的 C compiler 作為 `cc` 執行一個指令。

當 pull request 修改、搬移或刪除下列檔案時，`design-gate` 檢查會失敗：

- 語言本身：`GRAMMAR`、`docs/language.md`、`docs/language.zh-TW.md` 與 `editors/vim/` 中的所有檔案
- 檢查本身：`.github/workflows/design-gate.yml` 與 `scripts/design-gate.sh`

由人讀過改動並加上 label `design-approved` 後，檢查才會通過。新的 commit 會再拿掉這個 label。
無法讀到 pull request 改動的每個檔案時，不論有沒有 label，檢查也會失敗。

## 時間限制

`make test` 中的這些指令有兩種限制，超過任何一種就算失敗：

| 指令                                  | CPU time | Real time |
| ------------------------------------- | -------- | --------- |
| `bin/testdata` 執行的 compiler 或程式 | 30 秒    | 300 秒    |
| `make build` 中建出 `zerg` 的 `zerg1` | 60 秒    | 300 秒    |

- CPU time 是 user time 加 system time，用來找出太慢的指令。機器忙碌時，它的改變比 real time 小得多。
  `bin/testdata` 會加上該指令啟動的行程所花的時間，例如 `cc`；在 `make build` 中，每個行程各自有這個限制。
- Real time 的限制很寬鬆，只用來停下卡住而不用 CPU 的指令。

超過時，`bin/testdata` 回報 `<name> takes longer than <limit>`，`make build` 則執行 `scripts/why.sh`。

## 測試

`bin/testdata <zerg> <testdata>` 建置並執行測試中 `run`、`run-fail` 與 `compile-fail` 的每個測試。
後面可以加上要執行的種類或測試，例如 `run`、`run/a.zg` 或 `run/two_files`。

- 一個測試是檔案 `<kind>/<name>.zg`，或是資料夾 `<kind>/<name>/`，用於由多個檔案組成的程式。
  資料夾中只建置 `main.zg`，其他 `.zg` 都不是測試。兩者的 `<kind>/<name>.err` 都放在旁邊，
  內容是程式寫到 stderr 的文字；`<kind>/<name>.out` 則是它印出的文字，沒有這個檔案就表示什麼都不印。
- 在 `compile-fail` 中，檔案的 `.err` 以行號開頭；資料夾的 `.err` 以出錯檔案的路徑開頭，從該資料夾算起，
  例如 `a/b.zg:3:5: reason`。之後是[原始碼的那一行](errors.zh-TW.md#原始碼的那一行)。
- `bin/testdata` 對測試與切割結果的每個拒絕，都從原始碼算出那一行與它的標示。沒有它們，或第一行結尾沒有
  [代碼](errors.zh-TW.md#代碼)的拒絕就算失敗，不論 `.err` 寫了什麼。
- 永遠不會執行，或有兩種解讀的東西都算失敗，例如沒有 `main.zg` 的資料夾、沒有對應測試的 `.err`，以及同名的檔案與資料夾。

## 切割檢查

`bin/testdata -cuts <zerg> <testdata>` 切割每個 `run/*.zg`，編譯每個切割結果，並與測試中 `cuts/<name>.txt` 的答案比對。
資料夾測試不做切割。

- 邊界是某個 token 開始或結束的位移，以及字串或字元內的每個位移；0 與檔案結尾也是邊界。
  NEWLINE 就是它那一個 `\n`；結尾補上的 NEWLINE 與 EOF 沒有位元組。
- 切割結果是到某個邊界為止的原始碼，或移除某一個 token 的位元組後的原始碼。
- 答案是 `ok`，或拒絕的位置與原因。其他結果都算失敗，例如 `cc` 拒絕產生的 C。
  原始碼的那一行會檢查，但不在紀錄中。

紀錄中每個切割結果占一行：它如何產生，以及答案。改動 `run/*.zg` 或錯誤訊息之後，以 `make record` 重寫紀錄；
請像審查測試的改動一樣閱讀紀錄的差異。

`make testdata` 以在 `scripts/testdata/strict` 的 sanitizer 下建出的 `zerg` 執行測試與切割檢查。
未取得 `testdata` submodule 時兩者都略過。只有 `make primitives` 向 `zerg0` 詢問答案：
它只需要能編譯 `zerg.zg`。

## zerg1 與 zerg 的行為相同

`bin/testdata -same <zerg1> <zerg> <folder>...` 以兩個編譯器建置各資料夾下的每個 `.zg`；檔案可以代替資料夾。
兩者給出相同的結束碼與輸出、
交給 `cc` 相同的 C，建出的程式行為也相同。C 是在途中取得的：`PATH` 最前面的 `cc` 保留它的標準輸入，再呼叫真正的 `cc`。
資料夾測試只建置其中的 `main.zg`。

`make same` 對測試與 `src/compiler/zerg.zg` 執行它。出現差異，表示同一份原始碼由 `zerg0` 產生的 C 與由 `zerg` 產生的 C 行為不同。

## 範例

[`examples/`](../examples/README.md) 收錄小程式，從簡單到較複雜。每個範例教一兩件事，它的 `README.md` 列出閱讀順序。

- `examples/<name>.zg` 是一個程式，以它的 SPDX 行開頭。旁邊的 `examples/<name>.out`
  正好是它印出的文字，沒有 SPDX 行。
- 範例以 0 結束，不在 stderr 寫任何東西，不讀輸入，也不接受參數。

`scripts/examples.sh` 在 `make build` 之後從 repository 的根目錄執行，與 `scripts/print.sh` 相同。
它以 `bin/zerg` 建置每個 `examples/*.zg`，執行它，並將它印出的文字與它的 `.out` 比對。
範例在 stderr 寫了東西，或結束碼不是 0，都算失敗。
沒有 `.out` 的 `.zg`，或沒有 `.zg` 的 `.out`，都算失敗。遇到第一個失敗時，它印出 `FAIL  <name>: <why>` 並以 1 結束。
`make examples` 執行它，包含在 `make test` 中，GitHub CI 也以兩種 compiler 執行它。
範例沒有切割檢查，`-same` 不執行它們，也不以 sanitizer 建置。

## 單一的 C 檔案

`make single` 執行 `scripts/single.sh`：它檢查 [`zerg build -c`](architecture.zh-TW.md#zerg-build--c) 的規則，
從單一的 C 檔案建出每個範例，並讓這樣建出的 `zerg` 編譯自己。接著它以 `scripts/testdata/single` 執行測試；
這個 compiler 經過該檔案建出程式，因此每個測試的輸出與 exit code 都必須與一般建置相同。

## 編輯器

`scripts/vim.sh` 以 `scripts/install.sh` 把 `zerg` 與 `editors/vim` 安裝到暫存的家目錄，再於沒有畫面的 Vim 與 Neovim
執行 `scripts/vim/save.vim` 的檢查。未安裝的編輯器會略過，並由 script 說明。CI 會安裝這兩個編輯器。

## 建置的時間

`make bench` 量測 `zerg` 建置所花的時間，以秒為單位的 user time：機器忙碌時，它比 real time 穩定。
它不是檢查，因為時間會隨機器改變：`make test` 與 CI 都不執行它。

```text
make bench
make bench BENCH_ZERG=<zerg> BENCH_SOURCE=<folder>
```

| 行          | 量測什麼                                                                            |
| ----------- | ----------------------------------------------------------------------------------- |
| `itself`    | `zerg` 建置該資料夾的 `src/compiler/zerg.zg`，包含 `cc`                             |
| `1000`      | `zerg` 建置有 1000 個函式的程式，不含 `cc`：由 `PATH` 最前面的 `cc` 代替真正的 `cc` |
| `2000`      | 同上，有 2000 個函式                                                                |
| `2000/1000` | `2000` 的時間除以 `1000` 的時間                                                     |

程式的每個函式宣告一個變數，並呼叫前一個函式。沒有 `BENCH_ZERG` 時，`make bench` 先建出 `bin/zerg` 再量測它。
`BENCH_SOURCE` 是建出 `BENCH_ZERG` 的 repository，沒有它時就是這個 repository。
某個建置失敗時，`make bench` 印出 `FAIL  <line>: <why>` 而不是它的時間，並以 1 結束。
