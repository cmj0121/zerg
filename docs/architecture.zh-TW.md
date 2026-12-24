---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# 從 Zerg 到執行檔

[English](architecture.md) | 繁體中文

本文譯自 [architecture.md](architecture.md)；兩者不一致時，以英文版為準。

Zerg 有兩個編譯器，兩者都把 Zerg 轉成 C，再呼叫 `cc`：

- `src/bootstrap` 中的 `zerg0` 是種子，以 Go 寫成。它只負責建出 `zerg1`，即 `zerg.zg` 的第一次建置，並在此前提下保持最小。
- `src/compiler` 中的 `zerg` 以 Zerg 寫成，並能編譯自己。`zerg.zg` 是它的主檔案，在這裡代表[所有檔案](#zerg-的檔案)。

```text
zerg.zg --zerg0--> zerg1 --zerg.zg--> zerg --zerg.zg--> zerg
```

`make build` 讓 `zerg0` 從 `zerg.zg` 建出 `zerg1`，再由 `zerg1` 建出 `zerg`。`make selfhost` 證明 `zerg` 能編譯自己：
`zerg` 重新建置 `zerg.zg` 得到同一個檔案，逐位元組相同。

## zerg0 的各個階段

| 階段  | 檔案        | 從 → 到                                          |
| ----- | ----------- | ------------------------------------------------ |
| Lex   | `lexer.go`  | 原始碼 → [`GRAMMAR`](../GRAMMAR) 的 token        |
| Parse | `parser.go` | token → 一棵樹；`GRAMMAR` 的每條規則各有一個方法 |
| Emit  | `emit.go`   | 所有檔案的樹 → 一個 C 檔                         |
| Build | `main.go`   | C 檔與 runtime → 執行檔，使用 `cc -std=c17`      |

`zerg0` 只讀取 `zerg.zg` 用到的語法形式：寫在同一行的 `{}`、`not not a`、`/`、`**`、一元 `-`、位元運算子、
十六進位數字、FLOAT、RUNE、BYTE，帶有 `as` 或 `pub`、或引入其他資料夾檔案的 `import`，有兩個 `.` 的名稱，
[`print`](language.zh-TW.md#print)，以及 [sugar](language.zh-TW.md#sugar) 在 `GRAMMAR` 中，但 `zerg0` 沒有。
`zerg0` 也沒有 [shadow](language.zh-TW.md#shadow)。
`zerg.zg` 開始使用新的形式、builtin，或在 C 中意義不同的跳脫字元時，`zerg0` 才隨之增加。

`zerg0` 不做任何檢查，因此錯誤的程式它也會建置：所有錯誤都由 `zerg` 找出。它只在 C 取決於型別時才求出型別，
也就是 C 變數的型別，以及 `str` 的行為。

### zerg.zg 有錯誤時

錯誤會產生 `cc` 拒絕的 C，或是一個本身帶有該錯誤的 `zerg1`。這個 `zerg1` 可能說得出哪裡有錯，也可能當掉、
指責正確的一行，或永遠不結束，因此 `make build` 會在一分鐘後停止它。

所以 `make build` 的任一步失敗時，`scripts/why.sh` 會以最後一個能建置的 commit 再建出 `zerg1`，讓它讀取目前的
`src/compiler`。它的訊息會指出有錯誤的檔案，並出現在最後，
接在 `zerg1 of <commit>, the last commit that builds, says:` 之後，應以它為準。
已經 commit 的錯誤也以相同方式找出，最多往回 10 個 commit。
`scripts/why.sh` 會在 10 秒後停止每個 `zerg1`，因此不會結束的 `zerg1` 不會卡住 `make build`。

C 的每一行都帶有 `#line`，因此 `cc` 的錯誤也會指出 `src/compiler` 的檔案與行。`make` 會設定 `ZERG_DEBUG_CC`，
因此 `zerg1` 會顯示 [`cc` 的訊息](#c-編譯器失敗時)。

## 第一個 zerg

`zerg` 是個陽春版：它能做到自身原始碼所需的事，其他的很少，例如整數型別與 `float` 的算術運算，以及 `import`。

- 它不建樹，逐一把 `GRAMMAR` 的語法形式轉成 C。token 是原始碼中的一個位置，因為還沒有 list。
- 它拒絕所有有錯誤的程式：見下方的約定。
- 它的 C 是沒有擴充的 C17，如 [C 契約](c-contract.zh-TW.md)所述。

### zerg 的檔案

import 不能形成循環，因此每個檔案只引入表中在它上面的檔案：

| 檔案          | 內容                                                       |
| ------------- | ---------------------------------------------------------- |
| `bytes.zg`    | 如何尋找、取代與分辨 `str` 的位元組                        |
| `scan.zg`     | 每個 token 在哪裡開始與結束，以及壞 token 壞在哪裡         |
| `source.zg`   | 一個檔案的原始碼、它的名稱，以及 `refuse`                  |
| `integer.zg`  | 任意大小的整數，以十進位數字表示                           |
| `token.zg`    | 每個 token 的內容，以及拒絕壞 token                        |
| `syntax.zg`   | `read_` 函式，`GRAMMAR` 的每條規則各一個，以及各部分的位置 |
| `scope.zg`    | 到目前為止宣告的名稱，包括 builtin，以及各自的意義         |
| `package.zg`  | 程式的所有檔案，以及它們之間的 import                      |
| `type.zg`     | 運算式的型別                                               |
| `constant.zg` | 常數的值                                                   |
| `check.zg`    | 一個檔案的檢查，從簽章到述句                               |
| `emit.zg`     | 函式的 C                                                   |
| `zerg.zg`     | `main`：命令列、工作的順序，以及呼叫 C 編譯器              |

## zerg 如何找到第一個錯誤

`zerg` 讀取每個檔案三次：先是 recognizer，為 `GRAMMAR` 的每條規則各寫一個函式；
接著是上方各表的檢查；最後是 C 產生器。token 就是它的位移，在規則需要時才做 lex，因此壞 token
只在被讀到時才會被拒絕。檢查與 C 產生器沒有自己的讀取器：它們以 `read_` 函式找出述句、區塊或運算式在哪裡結束，
所以語法錯誤只會來自 recognizer。C 產生器不拒絕任何程式。

```text
load(src: str, files: str, loading: str) -> str         # reads src and what it imports; returns files with them
read_program(src: str)                                  # refuses the first syntax error, or returns
read_import(src: str, pos: int) -> int                  # pos: the first token; returns the token after the rule
read_definition(src: str, pos: int) -> int              # also read_function, for one without pub
read_param(src: str, pos: int) -> int
read_block(src: str, pos: int, depth: int) -> int       # depth: the levels outside the rule
read_stmt(src: str, pos: int, depth: int) -> int
read_case(src: str, pos: int, depth: int) -> int        # one line of a match
read_expr(src: str, pos: int, depth: int) -> int        # also read_or, read_and, read_not, read_compare,
read_call(src: str, pos: int, depth: int) -> int        #   read_add, read_mul, read_unary, read_power and
read_call_args(src: str, pos: int, depth: int) -> int   #   read_primary, with the same arguments
check(src: str, known: str) -> str                      # refuses the first error of the checks, or returns the names
work_out(src: str, pos: int, functions: str, loading: str) -> str       # adds the value of the constant at pos
expr_type(src: str, pos: int, functions: str, variables: str) -> str    # refuses, or returns a type, or number
kind(src: str, pos: int) -> str     # its token in GRAMMAR, EOF, a keyword or an operator; refuses a bad token
next(src: str, pos: int) -> int     # the offset of the next token; stops at a comment that is not UTF-8
end_of(src: str, pos: int) -> int   # the offset after the token at pos, or below 0 for why it is bad; refuses nothing
nest(src: str, pos: int, depth: int) -> int             # depth + 1, or the depth error at pos; reads no token
expected(src: str, pos: int, wanted: str, why: str, help: str)          # refuses expected <wanted>, found <found>
refuse(src: str, pos: int, message: str, why: str, help: str)           # refuses the token at pos, and ends zerg
```

- 每個 `src` 都以模組的路徑與 `:` 開頭，例如 `a/b:`；主檔案只有 `:`。因此只憑一個位置，訊息就知道是哪個檔案，
  不必為每個函式多加一個引數。
- `load` 讓每個檔案各出現一次，全部放在一個 `str` 中，每個都寫在自己的大小之後，並排在它引入的檔案之後。
  `loading` 是正在等待 `src` 的檔案，循環由此找出。
- 緊接在字母、數字或 `_` 之後開始的 token，就是 `a number cannot be followed by` 的壞 token。
- 檢查與 C 產生器以深度 0 呼叫同樣的 `read_` 函式，處理的是 `read_program` 已接受的原始碼。
- 目前已宣告的名稱是一個 `str`，每個名稱在 `=` 之後帶有型別：`:f:=int(str,):` 是 `fn f(a: str) -> int`，
  `:a:=str:` 是變數，`:a:=str mut:` 是可以改變的變數。變數之中的 `:return:=int:` 是所在函式的結果。
  最新的變數排在最前面，因此找到的一定是它。
  名稱不含 `:` 或 `=`，也不會是關鍵字，因此不需要 list。區塊以值的形式取得外層的變數，所以它自己的變數會隨它結束。
  除了 builtin，每個名稱也帶有宣告它的行號，例如 `:a:=int mut 3:` 的 3，供拒絕的 `why` 使用。這裡列出的形式省略了它。
- 型別 `number`、`signed` 與 `whole` 屬於還沒有型別的運算式，說明它能成為什麼：任何數字型別、只有 `int` 或 `float`，
  或只有整數。`settle` 讓它取得旁邊的型別，不能是該型別時則是 `int`，並檢查每個數字。C 產生器寫出這些步驟時，
  在 C 取決於型別的地方留下空格，由 `typed` 填入。
- 每個檔案有自己的函式。其中 `:import b:=a/b:` 是模組 `b`，`:a/b.f:=int(str,):` 是 `a/b.zg` 的 `pub` 函式，
  `:private a/b.g:` 則是沒有 `pub` 的。`:module a.b:=a/b:` 是 `a/mod.zg` 公開的模組 `b`，
  `:private module a.c:` 則是沒有公開的。`:@io.f:=int(str,):` 是標準函式庫的函式：
  它的路徑以 `@` 開頭，因此 `io` 與 `pkg:io` 不會混淆。Zerg 的名稱不含空格、`/`、`.` 或 `@`。
- `:at C:=12:` 是這個檔案的常數，名稱位於 12；`:const C:=int 9:` 是它的值，由 `work_out` 加入。
  `:const a/b.C:=int 9:` 是 `a/b.zg` 的 `pub` 常數，`:private const a/b.D:` 則是沒有 `pub` 的。值是十進位整數、
  原始碼中的 `float`、`true` 或 `false`，或 `str` 在 C 中的文字，其中的 `:` 一律寫成跳脫字元。
- 整數以十進位數字計算，因此在檢查大小之前，沒有結果會大到 `zerg` 放不下：`zerg.zg` 只有 `int`，放不下每個 `uint`。
- `expr_type` 為運算式的每一層各有一個函式，從原始碼求出型別，不保存任何東西。C 產生器不詢問它：
  產生器寫出的每一步都帶著型別，因此沒有運算式會求兩次型別。

## 兩者寫出的 C

`zerg` 的 C，以及 `zerg0` 為 `zerg.zg` 寫出的 C，都遵循 [C 契約](c-contract.zh-TW.md)。

- 一個程式就是一個 C 檔，並 include `zerg.h`。函式 `f` 變成 `f_f`，變數 `v` 變成 `v_v`，
  因此 Zerg 的名稱不會撞上 C 或 runtime 的名稱。在 `zerg` 中，shadow 其他變數的 `v` 變成 `v57_v`，數字是它的名稱的位移：
  兩者可能同時存在於一個區塊，而 C 在同一個區塊中不允許兩個同名的變數。
- 模組 `a/b` 的函式 `f` 變成 `m1a1b_f`：`m`、路徑的每一段並在前面寫上它的大小、`_` 與名稱。每一段都不以數字開頭，
  因此兩個函式不會得到同一個名稱。這個名稱不取決於其他東西，包括寫 import 的檔案與它的 `as`。
  `a/mod.zg` 的函式屬於模組 `a`：`m1a_f`。標準函式庫的模組 `io` 的函式是 `std2io_f`，在 `zerg0` 的 C 中是 `m2io_f`。
- 常數在 C 中沒有名稱：每個使用處都是帶著它的值的一步。
- 運算式的每一步都放進自己的 C 變數，並帶有型別。在 `zerg` 中，變數以 token 的位移命名，因此不需要計數器。
  在 f-string 中則是它的大括號與各段文字的位移。
  C 不規定引數的求值順序；Zerg 由左到右執行。
- `and` 與 `or` 變成 `if`，所以右側只在需要時才執行。
- `match` 變成只執行一次的 `for (;;)`，其中每種情況是一個以 `break` 結尾的 `if`，因此情況再多，C 也不會更深。
  比對的值是迴圈之前的一步，它的 `str` 在情況的述句之前釋放。
- `print` 是以 `str(x)` 那一步呼叫 `zg_print`。
- C 的 `main` 依序呼叫 `zg_start`、程式的 `main` 與 `zg_end`。

## 呼叫 C 編譯器

兩者都呼叫在 `PATH` 中找到的 `cc`。命令列是 `zerg [build] <file.zg> -o <out>`；`zerg0 -v` 會記錄每個步驟。

`zerg0` 從本 repository 的根目錄找到 runtime，因此只能在那裡執行，`make install` 也不安裝它。
`make install PREFIX=<folder>` 把 `zerg` 安裝到 `~/.local` 以外的地方。

`zerg` 可以在任何資料夾執行。它不記住任何路徑，因此每次建出的 `zerg` 都相同：它從執行中的 `zerg` 所在的資料夾
（解開連結之後）先找 `../lib/zerg`，也就是 `make install` 放置 runtime 的位置，再找 `../src/runtime`。
builtin `program_folder` 提供這個資料夾。
POSIX 無法得知執行中的是哪個程式，所以它依照啟動 `zerg` 時所用的名稱，沒有 `/` 的名稱則在 `PATH` 中尋找。
它絕不在目前資料夾尋找，因為任何人都可能在那裡放一份 runtime。找不到 runtime 時，`zerg` 會說明，且不呼叫 `cc`。

`zerg` 在 `out` 旁的資料夾中建出程式，只在 `cc` 成功時才把它移到 `out`，因此失敗的建置會讓 `out` 保持原樣。
它只在 `out` 已經是程式時才取代它，絕不取代在 `cc` 執行期間出現在 `out`、或取代那裡程式的檔案。
它也拒絕含有零位元組的路徑。

| `zerg` 的結束碼 | 意義                                                  |
| --------------- | ----------------------------------------------------- |
| 1               | 程式或命令列被拒絕，或沒有 `cc`、runtime 或標準函式庫 |
| 2               | runtime exception，例如無法讀取或寫入檔案             |
| 3               | internal error：`cc` 無法編譯 `zerg` 寫出的 C         |

`zerg0` 讓 `cc` 直接寫入 `out`，不論那裡原本是什麼：只有 `make build` 會呼叫它。

失敗的建置絕不會留下可執行檔。

### C 編譯器失敗時

`zerg` 在呼叫 `cc` 之前就會拒絕錯誤的程式，因此 `cc` 拒絕的 C 是 `zerg` 的 bug。此時它會說
`internal error: the C compiler failed on generated code`，請使用者回報 bug，並以 3 結束。

`cc` 的訊息談的是使用者從未寫過的 C，因此 `zerg` 全部隱藏：錯誤、警告與 linker 的訊息。開發編譯器的人可用
`ZERG_DEBUG_CC=1 zerg main.zg -o main` 顯示它們。任何非空的值都有效，`make` 也會設定它。它是環境變數而不是選項，
因此由 script 執行的 `zerg` 也能收到。讀取它的是 builtin `cc`，因此它對每個呼叫 `cc` 的程式都有效。

| 發生的事                                                 | `zerg` 的結束碼 |
| -------------------------------------------------------- | --------------- |
| `cc` 以錯誤結束，不論來自編譯器或 linker                 | 3               |
| `cc` 被 signal 終止                                      | 3               |
| `PATH` 中沒有 `cc`，或它像找不到指令的 shell 以 127 結束 | 1               |
| 無法寫入 `out`，由 `zerg` 在 `cc` 之前或之後發現         | 2               |

`cc` 拒絕該 C、磁碟已滿，或它本身的安裝損壞時，結束碼都相同。因此 `zerg` 一律視為 internal error；
`ZERG_DEBUG_CC` 可以分辨它們。`make failures` 以替身 `cc` 檢查這張表。
