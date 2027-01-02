---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# C 契約

[English](c-contract.md) | 繁體中文

本文譯自 [c-contract.md](c-contract.md)；兩者不一致時，以英文版為準。

`zerg` 寫出的 C，以及與它連結的 runtime，都遵循同一份契約，因此 POSIX 系統上的任何 C17 編譯器都能建置它們。
`make contract` 是 `make test` 的一部分，以 `PATH` 中的 `cc` 檢查這份契約。

## 規則

| 規則 | 要求                 | 說明                                                            |
| ---- | -------------------- | --------------------------------------------------------------- |
| 1    | **語言是 ISO C17**   | 不使用編譯器的擴充                                              |
| 2    | **函式庫是 ISO C17** | 以及下方列出的 POSIX 函式，除此之外不使用平台的任何東西         |
| 3    | **沒有警告**         | C 能通過 `-std=c17 -Wall -Wextra -pedantic -Werror`             |
| 4    | **名稱不會相撞**     | 程式的名稱絕不會撞上 C 的關鍵字、C 函式庫或 runtime 的名稱      |
| 5    | **行為有定義**       | implementation-defined 的行為不會改變程式做的事，下方列出的除外 |

## 涵蓋範圍

| C                                          | 是否涵蓋                                              |
| ------------------------------------------ | ----------------------------------------------------- |
| runtime，即 `src/runtime`                  | 是，所有規則                                          |
| `zerg` 為它接受的程式寫出的 C              | 是，所有規則，與 runtime 合成一個檔案時也是           |
| `zerg0` 為 `src/compiler/zerg.zg` 寫出的 C | 是，所有規則：每個 C 編譯器都從這份 C 開始建出 `zerg` |
| `zerg0` 為其他程式寫出的 C                 | 否：`zerg0` 的存在只為了建出 `zerg`                   |
| 程式交給 builtin `cc` 的 C                 | 否：那是程式自己的 C                                  |

有一種警告針對的是程式，而不是它的 C：函式在每條路徑上都呼叫自己時，Clang 會警告（`-Winfinite-recursion`）。
`zerg` 接受這種函式，它的 C 也保留這個呼叫。

## 名稱

| 在 C 中                | 代表                                                       |
| ---------------------- | ---------------------------------------------------------- |
| `f_<name>`             | 主檔案的函式，或 builtin                                   |
| `m<n><part>_<name>`    | 模組的函式：路徑的每一段都寫在它的大小 `<n>` 之後          |
| `std<n><part>_<name>`  | 在 `zerg` 中，標準函式庫的函式，或 runtime 自己的函式      |
| `type_<f>`             | `struct` 或 `enum`；`<f>` 與同名的函式相同，例如 `f_Point` |
| `keep_<f>`、`drop_<f>` | 複製與釋放該型別的函式                                     |
| `box_<f>`              | 包含自己的 `enum` 指向的內容，以 `v_box` 開頭              |
| `empty_<f>`            | 釋放 `box_<f>` 內容的函式                                  |
| `text_<f>`             | 給出它的 `str(x)` 的函式                                   |
| `same_<f>`             | 判斷兩個值是否相等的函式                                   |
| `items_<t>`            | list 所用的 `zg_items`；`<t>` 是項目的型別，例如 `int`     |
| `item_<name>_<t>`      | `items_` 的 `keep` 與 `drop`，接受項目的位置               |
| `same_list_<t>`        | 判斷該型別的兩個 list 是否相等的函式                       |
| `text_list_<t>`        | 給出該型別的 list 的文字的函式                             |
| `v_<name>`             | Zerg 的變數、`struct` 的欄位，或 `enum` 的變體             |
| `v_case`、`v_held`     | `enum` 是哪一種變體，以及它的值                            |
| `v_<n>`                | 變體的第 `<n>` 個值，從 0 開始                             |
| `v<n>_<name>`          | 在 `zerg` 中，shadow 其他變數的變數；`<n>` 是名稱的位移    |
| `t<n>`                 | 運算式的一步；在 `zerg` 中，`<n>` 是它的 token 內的位移    |
| `c<n>`                 | 在 `zerg` 中，位移 `<n>` 處的情況的值是否符合              |
| `b<n>`、`n<n>`         | 在 `zerg` 中，位移 `<n>` 處的迴圈之後與之前的標籤          |
| `l<n>`、`s<n>`、`d<n>` | `zerg` 的字面值、`zerg0` 的字面值，以及長字面值的位元組    |
| `zg_<name>`            | runtime，包括以 C 與以 Zerg 寫成的                         |
| `len`                  | `zg_list` 的長度，用於 `same_list_` 與 `text_list_`        |
| `ZG_<NAME>`            | runtime 的巨集                                             |
| `main`、`argc`、`argv` | 程式的起點                                                 |

前綴一定存在，所以程式的函式 `printf` 是 `f_printf`，變數 `while` 是 `v_while`。沒有名稱以 `_` 開頭。
`zerg0` 還會寫出 `#line`，讓 C 編譯器的錯誤指向 `src/compiler` 的那個檔案與那一行。
產生的 C 只 include `zerg.h`，而 `zerg.h` 只 include `<stdbool.h>` 與 `<stdint.h>`。

在 `<t>` 中，內建型別是它的名稱，`struct` 與 `enum` 是 `<f>`，list 則是 `list_<t>`，例如 `list_int`。只有 `items_list` 用於
任何型別的 list。在 `zerg` 的 C 中，這些都是 `static`，而且檔案只有[它用到的那些](architecture.zh-TW.md#list-的項目)。

[`zerg build -c`](architecture.zh-TW.md#zerg-build--c) 把 runtime 與程式放進同一個檔案。runtime 的 header 與 `static`
名稱因此也在程式的 C 中，但沒有一個符合這張表的形式。

## runtime 可以使用的東西

`make contract` 會讀取這些表格。不在表中的函式會被拒絕，不在表中的 header，以及以 `__` 或 `_` 加大寫字母開頭的名稱也是。

| ISO C 的 header | 使用的項目                                                                                     |
| --------------- | ---------------------------------------------------------------------------------------------- |
| `<errno.h>`     | `errno`                                                                                        |
| `<float.h>`     | `FLT_RADIX`、`FLT_EVAL_METHOD`、`DBL_MANT_DIG`、`DBL_MAX_EXP`                                  |
| `<inttypes.h>`  | `PRId64`                                                                                       |
| `<signal.h>`    | `signal`、`sig_atomic_t`、`SIG_DFL`、`SIG_IGN`、`SIGINT`、`SIGTERM`                            |
| `<stdbool.h>`   | `bool`、`true`、`false`                                                                        |
| `<stdint.h>`    | `int64_t`、`uint64_t`、`uint32_t`、`uint8_t` 與它們的上下限、`SIZE_MAX`、`INT64_C`、`UINT64_C` |
| `<stddef.h>`    | `offsetof`                                                                                     |
| `<stdio.h>`     | `fclose`、`ferror`、`fflush`、`fopen`、`fprintf`、`fread`、`fwrite`                            |
| `<stdio.h>`     | `rename`、`rewind`、`tmpfile`                                                                  |
| `<stdlib.h>`    | `atexit`、`exit`、`free`、`getenv`、`malloc`、`qsort`、`realloc`                               |
| `<string.h>`    | `memchr`、`memcmp`、`memcpy`、`memmove`、`strcmp`                                              |
| `<string.h>`    | `strchr`、`strerror`、`strlen`、`strrchr`                                                      |

| POSIX 的 header | 使用的項目                                                    | 用途                 |
| --------------- | ------------------------------------------------------------- | -------------------- |
| `<unistd.h>`    | `fork`、`execv`、`_exit`、`dup2`、`STDIN_FILENO`              | 執行 `cc` 或程式     |
| `<unistd.h>`    | `STDOUT_FILENO`、`STDERR_FILENO`                              | 隱藏 `cc` 的訊息     |
| `<sys/wait.h>`  | `waitpid`、`WIFEXITED`、`WEXITSTATUS`                         | 它的結束碼           |
| `<sys/wait.h>`  | `WIFSIGNALED`、`WTERMSIG`                                     | 終止程式的 signal    |
| `<signal.h>`    | `sigaction`、`sigemptyset`、`kill`、`SIGHUP`、`SIGQUIT`       | 在程式之後才結束     |
| `<signal.h>`    | `SIGCHLD`                                                     | 它的結束碼           |
| `<signal.h>`    | `SIGXFSZ`                                                     | 檔案超過大小上限     |
| `<stdio.h>`     | `fileno`                                                      | `cc` 的 stdin 與輸出 |
| `<unistd.h>`    | `write`                                                       | 回報測試的結果       |
| `<unistd.h>`    | `access`、`R_OK`、`X_OK`、`link`、`rmdir`、`unlink`           | 尋找與放置檔案       |
| `<unistd.h>`    | `W_OK`、`fchown`、`readlink`                                  | 寫入檔案             |
| `<dirent.h>`    | `opendir`、`readdir`、`closedir`                              | 讀取檔案的確切名稱   |
| `<sys/stat.h>`  | `stat`、`lstat`、`S_ISREG`                                    | 判斷檔案是什麼       |
| `<sys/stat.h>`  | `S_ISDIR`                                                     | 尋找測試檔案         |
| `<sys/stat.h>`  | `S_ISLNK`、`fchmod`                                           | 寫入檔案             |
| `<stdlib.h>`    | `mkdtemp`、`realpath`                                         | 新資料夾、路徑       |
| `<stdlib.h>`    | `mkstemp`                                                     | 快取的新檔案         |
| `<unistd.h>`    | `close`                                                       | 快取的新檔案         |
| `<sys/stat.h>`  | `mkdir`、`utimensat`                                          | 快取的資料夾與時間   |
| `<fcntl.h>`     | `AT_FDCWD`                                                    | 目前資料夾           |
| `<sys/types.h>` | `pid_t`                                                       | process 的型別       |
| `<sys/types.h>` | `ssize_t`                                                     | 連結的長度           |
| `<errno.h>`     | `EEXIST`、`EINTR`、`ENOENT`、`ENOTSUP`、`EOPNOTSUPP`、`EPERM` | 呼叫失敗的原因       |
| `<errno.h>`     | `ENOTDIR`                                                     | 路徑的一段是檔案     |

`run()` 還不存在。它會需要 `fork`、`waitpid` 與 `execvp`，到時再把 `execvp` 加進這裡。

| 其他名稱           | 原因                                                          |
| ------------------ | ------------------------------------------------------------- |
| `_Noreturn`        | C17 的關鍵字                                                  |
| `_Static_assert`   | C17 的關鍵字                                                  |
| `_XOPEN_SOURCE`    | 向 header 要求 POSIX.1-2008                                   |
| `_DARWIN_C_SOURCE` | 向 macOS 的 header 要求被它隱藏的 `mkdtemp`；其他系統會忽略它 |

新的函式要同時寫進本文件的兩種語言，並與呼叫它的程式碼放在同一個變更中。

## C 仍然依賴的行為

POSIX 保證位元組是 8 位元，也保證有 `int64_t`，且它是二補數。其餘屬於 implementation-defined：

- **名稱的每個字元都有意義。** C17 只保證檔案內 63 個字元、檔案之間 31 個字元。
- **程式可能超過 C17 保證的大小。** 它保證 127 層巢狀區塊、一個區塊 511 個名稱，以及 4095 個 external 名稱。
  超過 4095 位元組的字串會寫成字元陣列，因為 `-pedantic` 拒絕更長的字面值。
- **`double` 是 IEEE-754 的 binary64**，並使用 C17 附錄 F 的算術，因此除以 0 是有定義的。
  `double` 的大小不同，或計算時使用比它更多的位元時，runtime 無法編譯。
- **數字會讀成最接近的 `double`。** 位數很多時，C17 允許得到它旁邊的值，但 GCC 與 Clang 都給出最接近的。
- **系統錯誤的文字**來自 `strerror`，因此各系統不同。

C 沒有規定的事，絕不交給 C 決定：

- **順序。** 運算式的每一步都是獨立的述句，因此由左到右執行。
  以 Zerg 寫成的 runtime 中，一個述句可以有多個只用變數、常數與只讀取的記憶體的運算子，
  也可以呼叫不改變這些內容的 `zg_` 函式，因此順序不影響結果。
- 以 Zerg 寫成的 runtime 以寫入時的型別讀取**記憶體**：`int64_t`、每個位址的 `const char *`，或任何內容的一個位元組
  `uint8_t`。`zg_str`、`zg_text`、`zg_box` 或狀態的各部分，位置與 `str.zg` 和 `box.zg` 使用的不同時，`zerg.c` 無法編譯。
  新的 `str` 的記憶體來自 `malloc`，因此它的型別就是寫入時的型別；新的 box 則是複製到該處的 `box_` 的型別。
- **函式**絕不轉成 `void *`，因為 C17 不允許：`empty_` 由產生的 C 寫入 box，由 `zerg.c` 的 `zg_empty_box` 呼叫。
- 整數的**溢位**在發生之前就會檢查，以 Zerg 寫成的 runtime 也是，它的 primitive 就是 C 的運算子。無號型別以 64 位元計算，因此 C 不會在運算途中把 `uint8_t` 變成 `int`。
- **位移量**不在 C 有定義的範圍內時會引發例外。`int` 的位元以不帶正負號的方式移動，因此結果不取決於編譯器如何位移或轉換負數。
- **`double` 轉成 `int64_t`** 之前，一定先檢查放得下。
- **`double` 的兩個會捨入的運算**絕不在同一個運算式中，以 Zerg 寫成的 runtime 也是：前一個的結果先放進變數。
  因此編譯器不會把兩個運算合成只捨入一次的運算：Clang 只在同一個運算式內這樣做，GCC 使用 `-std=c17` 時完全不做。
- **`double` 的文字**只由整數算出，不使用 `printf`，也不包含 NaN 的正負號。
- **`char` 可能有號。** 位元組以 `unsigned char` 讀取；不是可列印 ASCII 時，寫成八進位跳脫。
- **兩個位址**只在同一個物件內相減：`memchr` 找到的位置變成它與開頭的距離，找不到時是 -1。
- **沒有終點的迴圈**是 `for (;;)`，C 不得把它當成會結束的迴圈。

## 檢查

`make contract` 執行 `scripts/contract`。它不需要固定的位置或 port，也只讀取本 repository。

- 它編譯以 C 寫成的 runtime、`zerg0` 與 `zerg` 為 `zerg.zg` 寫出的 C，以及 `zerg` 為 `testdata/run` 與 `testdata/run-fail`
  中每個測試寫出的 C，全都使用規則 3 的 flags。每個程式都帶有以 Zerg 寫成的 runtime，即 `int.zg`、`bits.zg`、
  `unsigned.zg`、`float.zg`、`str.zg` 與 `box.zg` 的 C。
  沒有 submodule 時略過這些測試。
- 它拒絕產生的 C 中不在[名稱](#名稱)裡的任何名稱，因此也能找出沒有 flag 會回報的擴充，例如 GCC 的 `__auto_type`。
- 它拒絕 runtime 使用了、但上方表格沒有列出的東西。

`make programs` 也以這些 flags 建出測試並執行，再把每個測試的輸出與 exit code 對照同一份紀錄，因此每個 compiler
的結果都相同。CI 在 Linux 與 macOS 上以 GCC 與 Clang 執行這兩者。

`make single` 再以相同的 flags 建出這些測試，每個都來自 `zerg build -c` 寫出的一個檔案。

它們都看不出規則 5：那要靠變更的 review。
