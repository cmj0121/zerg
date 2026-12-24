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
[`print`](#print)，以及 [sugar](#sugar) 在 `GRAMMAR` 中，但 `zerg0` 沒有。
`zerg0` 也沒有 [shadow](#shadow)。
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

## 所有拒絕的約定

`zerg` 在第一個錯誤處拒絕程式，格式為 `file:line:col: message`。
行與欄從 1 起算，以位元組計，且只有 `\n` 會開始新的一行。哪個錯誤是第一個，由以下順序決定：

1. lexer 讀取原始碼直到第一個壞 token，並停在那裡。壞 token 只在 parser 讀到它時才回報，
   因此在它之前的 parser 錯誤優先。
2. parser 讀取 token。它只看下一個 token，並在第一個不符合的 token 處拒絕。
3. 一個檔案整份剖析完成後，依原始碼順序檢查它的 import。接著依同樣的順序，讓它引入的每個檔案經過 1 到 3，
   已經檢查過的檔案除外。
4. 程式的所有檔案都完成後，checker 再逐一檢查它們，每個檔案都排在它引入的檔案之後。在每個檔案中，它依原始碼順序讀取
   每個 signature 與每個常數的名稱，在主檔案中接著尋找 `main`，再計算每個常數，然後從第一個 token 到最後一個，
   逐一讀取每個函式。

主檔案是交給 `zerg` 的那個檔案，它的 `file` 就是輸入的路徑。模組的 `file` 是輸入的主檔案資料夾加上模組的路徑：
執行 `zerg src/main.zg` 時是 `src/a/b.zg:3:5`。

### 原始碼的那一行

每個拒絕都在訊息下方顯示那一行，並以 `^` 標出位置：

```text
demo.zg:3:9: count is not declared
  |
3 |     x = count + 1
  |         ^^^^^
```

- 第一行的格式永遠不變，因此讀取 `file:line:col: message` 的工具仍可使用。輸出沒有顏色，也沒有選項會改變顯示的內容。
- 標示與該位置的 token 一樣長。壞 token、註解、空格，以及行尾或檔案結尾，只標一個字元。
- 該行的 tab 在標示行中也是 tab，在 token 裡也一樣，此時標示中間會有空隙。其他字元不論占幾個位元組，
  都是一個空格或一個 `^`。欄位仍以位元組計算。
- tab 以外的控制字元，以及不是 UTF-8 的位元組，顯示為 U+FFFD，因此原始碼無法把顏色或其他控制碼送到終端機。
- 空白行，例如檔案最後一個 `\n` 之後的結尾，只顯示行號與 `|`。
- 這些全由 `source.refuse` 寫出，因此沒有拒絕會漏掉它。沒有對應原始碼位置的錯誤仍是一行：
  命令列錯誤、找不到 `cc`，以及 runtime exception。

已知限制：有些字元在終端機占兩格，例如 `中`；有些不占格，例如組合用的重音符號。同一行中，它們之後的 `^` 可能會偏移。

### why 與 help

標示之下，每個拒絕都說明原始碼違反了 Zerg 的哪一條規則，必要時也說明該改成什麼：

```text
demo.zg:3:5: i is not mut
  |
3 |     i = i + 1
  |     ^
  why: only a variable declared with mut can change, and line 2 declares i without it
  help: declare it as mut i := ...
```

- `why` 一定存在，而且只有一行。讀者不需要認識 Zerg 或 `zerg`：不論是人或 agent，只看原始碼與訊息就能繼續。
- 問題牽涉到其他程式碼時，例如名稱的宣告，`why` 會寫出它的行號；在另一個檔案時，也寫出檔案。
- 只有清楚知道該寫什麼時才有 `help`，內容是要寫的程式碼或要做的修改。修法不只一種時沒有 `help`，
  例如 `expected bool, found int`。
- `source.refuse` 同時接收兩者，沒有 `help` 時是 `""`。測試或切割檢查中的拒絕缺少 `why` 時，`make testdata` 會失敗。
  因此新的拒絕需要 `why`、一個顯示它的測試，以及列表中的一行。
- 每個訊息的 `why` 與 `help` 都是英文，完整列表只在英文版：
  [The why of every message](architecture.md#the-why-of-every-message)。

### lexer

| 訊息                                                                | 位置     | 時機                                |
| ------------------------------------------------------------------- | -------- | ----------------------------------- |
| `unexpected character <byte>`                                       | 該位元組 | 不開始任何 token 的位元組           |
| `unexpected '<operator>'; use '<keyword>'`                          | 它的開頭 | `&&`、`\|\|`，或後面不是 `=` 的 `!` |
| `a number cannot be followed by <byte>`                             | 該位元組 | 緊接在數字之後的 `[A-Za-z0-9_]`     |
| `the comment is not UTF-8`                                          | 它的 `#` | 到 `\n`、`\r` 或 EOF 為止不是 UTF-8 |
| `the string does not end on its line`                               | 它的 `"` | 結束前遇到 `\n`、`\r` 或 EOF        |
| `the string has an unknown escape; only \n, \t, \" and \\ exist`    | 它的 `"` | `\` 之後是其他字元或 EOF            |
| `the string is not UTF-8`                                           | 它的 `"` | 字串有結束，但不是 UTF-8            |
| `the character has an unknown escape; only \n, \t, \' and \\ exist` | 它的開頭 | `\` 之後是其他字元或 EOF            |
| `the character is not UTF-8`                                        | 它的開頭 | `'` 之後的位元組不是字元            |
| `a byte holds only an ASCII character`                              | 它的 `b` | BYTE 裡有大於 0x7f 的字元           |
| `single quotes hold exactly one character`                          | 它的開頭 | 沒有字元、超過一個，或之後沒有 `'`  |

- 不是字母、數字、`_`、空格、tab、`\n`、`#`、`"`、`'` 或運算子開頭的位元組，不開始任何 token。
  `\r` 就是這種位元組，即使它出現在註解的結尾也一樣。
- `&&`、`||` 與 `!` 同樣不開始任何 token，但訊息會說出 Zerg 的寫法：`and`、`or` 與 `not`。
  `!=` 是運算子，單獨的 `&` 或 `|` 也是。沒有程式會讓兩個 `&` 或 `|` 相鄰，因此不會影響其他寫法。
- `0` 是一個完整的 INT，所以 `01` 會在 `1` 處被拒絕；之後沒有十六進位數字的 `0x`，以及 `0X`，則在 `x` 處被拒絕。
  該位元組之前的 INT 是一個 token，parser 可能先拒絕它。
- FLOAT 的 `.` 兩側都有數字；指數是 `e`，之後可以有一個 `-`，再接數字。不符合的部分不屬於該數字：
  `1e+9` 與 `1E9` 在該字母處被拒絕，`1.` 則由 parser 在 `.` 處拒絕。
- 字串由左到右讀取，第一個問題優先，所以只有有結束的字串才會檢查 UTF-8。
- f-string 從 `f` 到最後的 `"` 是一個 token。它有字串的訊息，位置在 `f`，另外還有[大括號](#fx)的訊息。
  這些問題都在 parser 讀取 `{}` 的內容之前找到。
- 字元從它的 `'` 開始，或從緊接在前的 `b` 開始。它的問題依表格的順序尋找。

`<byte>` 是被拒絕內容的第一個位元組，以單引號括住：

| 位元組                                                    | 顯示為                                        |
| --------------------------------------------------------- | --------------------------------------------- |
| `\`（0x5c）                                               | `'\\'`                                        |
| 0x20 到 0x7e 之間的其他位元組                             | 它本身，如 `'$'`                              |
| tab、`\n`、`\r`（0x09、0x0a、0x0d）                       | `'\t'`、`'\n'`、`'\r'`                        |
| 0x00 到 0x08、0x0b、0x0c、0x0e 到 0x1f，以及 0x7f 到 0xff | `'\xNN'`，小寫十六進位，如 `'\x07'`、`'\xc3'` |

### parser

每個拒絕都是 `expected <wanted>, found <found>`，位於找到的 token 的第一個位元組。該 token 是壞 token 時，
改為給出它的 lexer 訊息。`<found>` 是 NAME、INT 或 FLOAT 的文字、`a string`、`an f-string`、`a rune`、`a byte`、
`the end of the line`、`the end of the file`，
或以單引號括住的關鍵字或運算子，如 `'fn'` 或 `':='`。`_` 是關鍵字。

NEWLINE 位於一串換行中的第一個 `\n`，這些換行之間只有空格與註解。檔案不以 `\n` 結尾時，結尾會有一個 NEWLINE，
位於 EOF 的位移。

| `<wanted>`                 | 規則                                    | 位置                                 |
| -------------------------- | --------------------------------------- | ------------------------------------ |
| `a function or a constant` | `head`、`body`                          | import 或定義之後，不是 EOF 的 token |
| `'fn' or 'const'`          | `definition`                            | `pub` 之後                           |
| `the end of the line`      | `head`、`body`、`block`                 | import、定義或述句之後               |
| `a string`                 | `import_stmt`、`pub_import`             | `import` 之後                        |
| `a name`                   | `import_stmt`、`call`、`primary_expr`   | `as` 或 `.` 之後                     |
| `a name`                   | `function`、`constant`、`param`、`type` | 定義的名稱、`,` 之後的參數、型別     |
| `'('`                      | `function`、`call`                      | 函式名稱之後                         |
| `':'`                      | `param`                                 | 參數名稱之後                         |
| `')'`                      | `function`、`primary_expr`、`call_args` | 參數、`(` expr 或引數之後            |
| `'{'`                      | `block`                                 | signature、條件或 `else` 之後        |
| `'{'`                      | `match_stmt`                            | `match` 的值之後                     |
| `'}'`                      | `block`                                 | `{` 之後沒有換行                     |
| `'}'`                      | FSTR                                    | f-string 的 `{}` 裡的值之後          |
| `':='`                     | `mut_stmt`、`constant`                  | `mut` 或 `const` 與名稱之後          |
| `':=', '=', '.' or '('`    | `name_stmt`                             | 開始述句的名稱之後                   |
| `a statement or '}'`       | `stmt`                                  | 區塊中一行的開頭                     |
| `a value`                  | `primary_expr`                          | 運算元開始的位置                     |
| `a case`                   | `match_stmt`                            | `match` 的第一行                     |
| `a case or '}'`            | `match_stmt`                            | `match` 中其他行的開頭               |
| `a value of a case`        | `case_value`                            | 情況中的 `\|` 之後                   |
| `an integer`               | `case_value`                            | 情況中的 `-` 之後                    |
| `'=>'`                     | `match_case`                            | 情況的值或條件之後                   |
| `a statement or '{'`       | `match_case`                            | `=>` 之後                            |

`an import comes before every function and constant` 位於定義之後的 `import`，前面有 `pub` 時也一樣。
`pub import keeps the name of the module; write it without as` 位於該 `as`。

有三種拒絕會說出該怎麼寫，位置都在不符合的 token：

| 訊息                                                | 位置       | 時機                                             |
| --------------------------------------------------- | ---------- | ------------------------------------------------ |
| `a constant needs const; write const <name> := ...` | 該名稱     | 在所有函式之外，`:=` 之前的名稱，包括 `pub` 之後 |
| `mut is only for a variable of a function; ...`     | 該 `mut`   | 在所有函式之外，包括 `pub` 之後                  |
| `const is only for a constant of a file, ...`       | 該 `const` | 區塊中一行的開頭                                 |

`nested more than 100 levels deep` 讓 `zerg` 與 C 編譯器的 stack 保持很小。一層是一個區塊、一個運算式
（述句的值、條件、引數，或括號與 `{}` 中的運算式）、一個 `not`、一個一元 `-` 或 `~`，或一個 `**`（它的右側在這一層裡）。
每個函式與每個常數都從 0 開始，第 101 層在進入時、讀取其第一個 token 之前就被拒絕：位於運算式的第一個 token，
或位於 `not`、`-`、`~` 或 `**`。被拒絕的永遠不會是區塊：
函式本體位於第 1 層，其他區塊都跟在同一層的條件之後，而條件會先被拒絕。`match` 與以同一個值為條件的 `if` 一樣深，
其中的情況也是：`=>` 之後的述句視為在一個區塊中。深度錯誤優先於該 token 上的
任何其他錯誤，壞 token 也一樣。

### import

模組的來源只由路徑的文字決定，與磁碟上有什麼無關：

| 路徑                       | 來源                                   |
| -------------------------- | -------------------------------------- |
| 以 `pkg:` 開頭             | 目前的 package：主檔案資料夾之下的檔案 |
| 不是上者，且第一段含有 `.` | 遠端 repo，`zerg` 目前還無法讀取       |
| 其他                       | [標準函式庫](#標準函式庫)              |

`import "pkg:a/b"` 的模組名稱是 `b`，`import "pkg:a/b" as c` 的是 `c`。
模組是檔案 `a/b.zg`；[資料夾](#有-modzg-的資料夾) `a/b` 有 `mod.zg` 時，則是 `a/b/mod.zg`。每個 import 依此順序檢查：

| 訊息                                                   | 位置     | 時機                                       |
| ------------------------------------------------------ | -------- | ------------------------------------------ |
| `only a mod.zg makes a module public; ...`             | 該 `pub` | 其他檔案中的 `pub import`                  |
| `a path is never relative; ...`                        | 該路徑   | 第一段是 `.` 或 `..`                       |
| `a module of a remote repository is not supported yet` | 該路徑   | 見上方                                     |
| `the standard library has no such module; ...`         | 該路徑   | 見上方；只有大小寫不同時也是               |
| `<part> is a keyword, not a name`                      | 該路徑   | `pkg:` 之後的某一段是關鍵字                |
| `a path of this package is names with ...`             | 該路徑   | 某一段不是 NAME，包括空的一段              |
| `the mod.zg beside the main file is ...`               | 該路徑   | 它是 `pkg:mod`                             |
| `mod.zg is the module of its folder; write "<path>"`   | 該路徑   | 最後一段是 `mod`                           |
| `only the files in <folder> can import this, ...`      | 該路徑   | 它進入對這個檔案封閉的資料夾               |
| `there is no file <file>, in this exact case`          | 該路徑   | 不是檔案，或大小寫與磁碟上的不同           |
| `<file> and <file> are the same module; ...`           | 該路徑   | `a/b.zg` 與 `a/b/mod.zg` 同時存在          |
| `the imports form a cycle: <file> -> ... -> <file>`    | 該路徑   | 該檔案正在等待這個檔案，或就是這個檔案     |
| `<file> is already imported`                           | 該路徑   | 之前的 import 已有這個路徑，不論 `as` 為何 |
| `<name> is a builtin; name the module with as`         | 該名稱   | 模組會與 builtin 同名                      |
| `<name> is a type; name the module with as`            | 該名稱   | 模組會與型別同名                           |
| `<name> is already a module; name this one with as`    | 該名稱   | 之前的 import 已有這個名稱                 |

- `<file>` 是從主檔案的資料夾算起的路徑，例如 `a/b.zg` 或 `a/b/mod.zg`；`io` 則是 `io of the standard library`。
  名稱是 `as` 之後的那一個，沒有 `as` 時是該路徑。
- 在 `pub import` 中，最後三個訊息的結尾是 `rename its file, since pub import keeps the name`。
- `file_exists` 會讀取每一層資料夾中的名稱，因此大小寫錯誤在 macOS 與 Linux 都會被拒絕。主檔案的路徑怎麼輸入都沒有影響。
- 被引入的檔案不需要 `main`；它可以有，但不會執行。
- 只有寫了 import 的檔案能使用該模組：除了 `pub import`，import 不會傳遞。

#### 有 mod.zg 的資料夾

`mod.zg` 讓它的資料夾成為一個模組，並決定這個資料夾對外公開什麼：

```zerg
# parser/mod.zg
pub import "pkg:parser/expr"

pub fn parse(src: str) -> int {
    return expr.read(src)
}

# main.zg
import "pkg:parser"

fn main() {
    a := parser.parse("1 + 2")
    b := parser.expr.read("1 + 2")
}
```

- 模組的路徑就是資料夾的路徑 `parser`，而且只有這一種寫法。沒有路徑以 `mod` 結尾。
- 資料夾是封閉的：外面的檔案只能引入資料夾本身。在該資料夾之下任何一層的檔案都算在裡面，`mod.zg` 也是。
  裡面的檔案互相引入的方式與一般資料夾相同；不形成循環時，也能引入 `pkg:parser`。
- 裡面的資料夾可以有自己的 `mod.zg`，這時它對 `parser` 的其他檔案也是封閉的。訊息指出對該檔案封閉的最外層資料夾，
  因為那才是該檔案能引入的。
- 主檔案的資料夾就是 package，所有檔案都在裡面。因此那裡的 `mod.zg` 不封閉任何東西，也沒有檔案能引入它。
  它可以是主檔案，這時也能使用 `pub import`。
- `pub import` 與 `import` 一樣讓 `mod.zg` 能使用該模組，並以模組自己的名稱公開它。它不接受 `as`，因此從
  `parser.expr` 的名稱一定看得出是哪個模組。`mod.zg` 能引入的模組都能公開，包括資料夾外的，以及裡面有 `mod.zg`
  的資料夾：這時可以寫 `parser.deep.leaf.f()`。
- 公開的模組與 `mod.zg` 的定義共用名稱，因此 `pub import "pkg:parser/expr"` 與 `fn expr` 並存是錯誤，與任何檔案相同。
- `parser.expr` 之中能使用的，是 `expr.zg` 中 `pub` 的函式與常數。
- 沒有 `mod.zg` 的資料夾只是路徑的一段。

### 名稱、signature 與路徑

任何位置的語法錯誤與錯誤的 import 都優先於以下的所有錯誤。每個 signature 依此順序檢查，檢查完一個才換下一個。
常數在這裡只檢查前三項：

| 訊息                         | 位置       | 時機                             |
| ---------------------------- | ---------- | -------------------------------- |
| `<name> is a builtin`        | 定義的名稱 | 它是某個 builtin 或型別的名稱    |
| `<name> is already a module` | 定義的名稱 | 該檔案的某個 import 已有這個名稱 |
| `<name> is already declared` | 定義的名稱 | 在它之前的定義已有這個名稱       |
| `<name> is not a type`       | 該型別     | 不是任何一種型別；結果最後       |
| `main cannot be pub`         | 該 `pub`   | 任何檔案中的 `pub fn main`       |
| `main takes no parameters`   | 第一個參數 | `main` 有參數                    |
| `main returns nothing`       | 該型別     | `main` 有結果                    |

主檔案的所有 signature 之後，`the program has no main` 位於 1:1。接著是[常數](#常數)。
然後依原始碼順序檢查每個函式，先檢查參數：

| 訊息                                      | 位置       | 時機                                  |
| ----------------------------------------- | ---------- | ------------------------------------- |
| `<name> is already a function`            | 宣告的名稱 | 某個函式或 builtin 已有這個名稱       |
| `<name> is already a constant`            | 宣告的名稱 | 該檔案的某個常數已有這個名稱          |
| `<name> is already a module`              | 宣告的名稱 | 該檔案的某個 import 已有這個名稱      |
| `<name> is already declared`              | 宣告的名稱 | 在它之前的參數已有這個名稱            |
| `<name> is already a mut variable; ...`   | 宣告的名稱 | scope 內的某個 `mut` 變數已有這個名稱 |
| `<name> is not declared`                  | 使用的名稱 | 沒有任何函式、常數或變數有這個名稱    |
| `<name> is a function, not a value`       | 使用的名稱 | 函式之後沒有 `(`，或是指派給函式      |
| `<name> is a module; ...`                 | 使用的名稱 | 模組之後沒有 `.`                      |
| `<name> is not a function`                | 使用的名稱 | 變數或常數之後有 `(`                  |
| `<name> is a constant, and never changes` | 使用的名稱 | 指派給常數                            |
| `<name> is not mut`                       | 使用的名稱 | 指派給參數，或宣告時沒有 `mut` 的變數 |
| `this is never reached`                   | 該述句     | 它之前的述句在每條路徑上都會 return   |
| `this is never reached`                   | 該情況     | 它之前有不帶條件的 `_`                |
| `<name> is a variable; ...`               | 使用的名稱 | 以變數作為情況的值                    |
| `this value already has a case`           | 該值       | 它之前的情況或同一個情況已有這個值    |
| `<name> can end without a return`         | 函式的名稱 | 它有結果，且有一條路徑沒有 `return`   |

呼叫沒有宣告的 `read_file` 時，訊息會加上應有的寫法：`import "io" and write io.read_file`。

呼叫 `b.f()` 與使用常數 `b.f` 都依此順序檢查。與該名稱有關的錯誤，包括下方的，位置都在 `f`。
在 `a.b.f` 中，模組是 `a.b`，每個 `.b` 都在 `f` 之前檢查：

| 訊息                                                   | 位置   | 時機                                |
| ------------------------------------------------------ | ------ | ----------------------------------- |
| `b is not an imported module`                          | 該 `b` | 該檔案沒有這個名稱的 import ¹       |
| `a.b is private; write pub before its import in ...`   | 該 `b` | `a` 的 `mod.zg` 在那裡沒有寫 `pub`  |
| `<file> has no public module b`                        | 該 `b` | 沒有這個模組，或該檔案不是 `mod.zg` |
| `main cannot be called from another file`              | 該 `f` | `f` 是 `main`，且該檔案有它         |
| `b.f is private; write pub before its fn in <file>`    | 該 `f` | 該函式沒有 `pub`                    |
| `b.f is private; write pub before its const in <file>` | 該 `f` | 該常數沒有 `pub`                    |
| `b.f is not a function`                                | 該 `f` | 常數之後有 `(`                      |
| `b.f is a function, not a value`                       | 該 `f` | 函式之後沒有 `(`                    |
| `a.b is a module; ...`                                 | 該 `b` | 模組之後沒有 `.`                    |
| `<file> has no function f`                             | 該 `f` | 沒有這個函式，或它是 builtin        |
| `<file> has no constant f`                             | 該 `f` | 沒有這個名稱，且之後沒有 `(`        |

¹ 標準函式庫有模組 `b` 時，訊息會接著寫 `; write import "b"`。

- 宣告的值先於它宣告的名稱，因此 scope 內沒有其他 `a` 時，`a := a` 在第二個 `a` 處被拒絕。
- 型別不是函式，因此變數可以叫 `str`。在它的範圍內，`str(x)` 是呼叫該變數，而不是轉型。
- 變數隨它的區塊結束，之後可以再次宣告同一個名稱。
- 只有不帶 `if` 的 `return`、兩個區塊都會 return 的 `if`，或每種情況都會 return 且涵蓋所有值的 `match`，
  才會結束一條路徑：迴圈可能一次也不執行。

#### Shadow

scope 內的名稱若永不改變，就可以再次宣告。新的變數會 shadow 舊的變數：

| scope 內的名稱            | 能否被 shadow                                |
| ------------------------- | -------------------------------------------- |
| 沒有 `mut` 的變數，或參數 | 可以，在同一個區塊或內層區塊                 |
| `mut` 變數                | 不行，在內層區塊也不行                       |
| 常數、函式、模組、builtin | 不行，不論檔案在哪裡定義它，包括在該變數之後 |

```zerg
fn show(n: int) -> str {
    n := n + 1          # 右邊的 n 是參數
    if n > 9 {
        n := "many"     # 另一種型別，直到這個區塊結束
        return n
    }
    return str(n)       # 又是 int
}
```

- 新的變數可以有不同的型別，也可以是 `mut`，例如 `mut x := x`。從那裡開始，`x` 是 `mut` 變數，
  因此在它的 scope 內再寫一次 `x := ...` 是錯誤。
- 區塊可以先使用外層的變數，之後再 shadow 它。迴圈的每一輪都重新從迴圈外的變數開始。
- `mut` 變數受到保護，因為迴圈中的 `i := i + 1` 多半是想寫 `i = i + 1`：這個迴圈將永遠不會結束。
  訊息會說明：`i is already a mut variable; write i = ... to change it`。它的 scope 結束後，名稱可以再次使用。
- 同一個函式的兩個參數不能同名。
- 舊的變數一直存在到它自己的區塊結束，它的 `str` 也是。

### 常數

`const TAB := 9` 定義檔案的常數，加上 `pub` 後，其他檔案以 `lexer.TAB` 使用它。它的值由字面值、運算子、轉型 `T(x)`
與其他常數組成。`zerg` 會算出它，結果與程式執行時完全相同，因此 import 不執行任何東西；
即使沒有任何地方使用該常數，其中的錯誤仍是錯誤。

常數依原始碼順序計算，但用到其他常數的會排在那些常數之後，因此定義的順序沒有影響。在常數的值中，由左到右檢查：

| 訊息                                                  | 位置       | 時機                                   |
| ----------------------------------------------------- | ---------- | -------------------------------------- |
| `a constant cannot call a function`                   | 函式的名稱 | 不是轉型的呼叫                         |
| `the constants form a cycle: <name> -> ... -> <name>` | 使用的名稱 | 該常數正在等待這個常數，或就是這個常數 |

接著如下檢查它的名稱與型別；沒有東西決定型別的數字是 `int`。最後才計算，程式執行時會引發 exception 的運算，以相同的文字
被拒絕，例如 `int overflow`、`division by zero`、`negative exponent`、
`shift count out of range` 或 `invalid rune`，位於該運算子，或轉型的型別名稱。
`and` 與 `or` 只計算程式會執行的那一側，但兩側都會檢查。

常數可以是 `float`：一個數字、它前面的 `-`、另一個常數，或整數的 `float(x)`。`zerg` 不會像 IEEE-754 那樣捨入，
因此無法讓 `float` 的其他運算得到與程式相同的結果。程式會執行到的這種運算都會被拒絕：

| 訊息                                        | 位置                           |
| ------------------------------------------- | ------------------------------ |
| `a constant cannot compute with float; ...` | 該運算子，或 `str(x)` 的 `str` |

它們是每個 `/`、一元 `-` 以外任何一側或結果是 `float` 的運算子，以及 `float` 的 `str(x)`。f-string 裡的 `float` 在該值處被拒絕。

### 型別

這些檢查依讀取原始碼的順序，穿插在名稱的檢查之間。`<type>` 是 `int`、`uint`、`byte`、`rune`、`float`、`bool` 或 `str`：

| 訊息                                                   | 位置        | 時機                                         |
| ------------------------------------------------------ | ----------- | -------------------------------------------- |
| `expected <type>, found <type>`                        | 該運算式    | 型別不是該處所需的，見下方                   |
| `<operator> cannot take <type> and <type>`             | 該運算子    | 兩側型別不同，或它不接受該型別               |
| `<operator> cannot take <type>`                        | 該運算子    | `~`、`<<` 或 `>>` 用於 `str`；`float` 見下方 |
| `<operator> cannot take bool; use <keywords>`          | 該運算子    | 位元運算子的旁邊有 `bool`                    |
| `arguments of <name>: expected <count>, found <count>` | 函式的名稱  | 引數與參數的數量不同                         |
| `<name> returns nothing`                               | 函式的名稱  | 把沒有結果的呼叫當成值使用                   |
| `the number is too large for <type>`                   | 該數字      | 大於該型別的最大值                           |
| `the number is too small for float`                    | 該數字      | 不是 0，卻會變成 0                           |
| `<type> cannot take <type>`                            | 型別的名稱  | 把 `str` 轉換成數字的型別                    |
| `<type> cannot take float; round it down ...`          | 型別的名稱  | 把 `float` 轉換成整數型別                    |
| `<type> cannot take bool; choose the value with an if` | 型別的名稱  | 把 `bool` 轉換成數字的型別                   |
| `there is no bool(x); compare instead, as in x != 0`   | 該 `bool`   | `bool` 之後有 `(`                            |
| `this function returns nothing`                        | 該 `return` | 函式沒有結果                                 |
| `match cannot take float; ...`                         | 該 `match`  | 它的值是 `float`                             |
| `the result of <name> is not used`                     | 函式的名稱  | 有結果的呼叫單獨成為述句                     |

- INT 沒有自己的型別，只由 INT、`(`、一元 `-`、`~` 與 `/` 以外的二元運算子組成的運算式也沒有。其中每個數字都配合另一側、參數、
  變數或函式結果的型別，在 `T(x)` 中則是 `T`。沒有東西決定型別，或它不能是該型別時，它就是 `int`。
  數字在型別確定後立刻檢查，因此 `256 + b` 要讀完 `b` 才檢查。
- 這種運算式可以成為 `float`，除非其中有 `//`、`%` 或位元運算子，因為它們不會得到 `float`：`x` 是 `float` 時，
  `x + 7 // 2` 會被拒絕，`x + float(7 // 2)` 則可以。含有一元 `-` 的只能是 `int` 或 `float`。
  位移量與 `float` 的指數裡的數字是 `int`，不參與其中。
- FLOAT 直接就是 `float`，因此 `n` 是 `int` 時，`n + 1.5` 會被拒絕。
- 除了 `T(x)`，沒有任何東西會改變型別：`n := 1` 之後，`n` 就是 `int`。
- 位移的型別是它左側的型別，因此 `b | 1 << n` 的 `1` 取得 `b` 的型別。位移量與引數一樣，一律是 `int`，不參與其中。
- 十六進位數字與其他數字相同：`0xFFFFFFFFFFFFFFFF` 放不進 `int`，不會變成 `-1`。
  它代表位元，因此放不進 `uint` 時，也放不進 `float`。
- 十進位數字會成為最接近的 `float`。從 `1.7976931348623158e308` 起太大，小於 `2.5e-324` 則太小。
- `-` 之後的數字單獨檢查，因此 `-9223372036854775808` 在該數字處被拒絕。
- 條件，以及 `and`、`or` 與 `not` 的每一側都需要 `bool`；引數需要其參數的型別；指派的值需要其變數的型別；
  `return` 的值需要函式結果的型別。
- `+` 接受整數型別、`float` 與 `str`；`-`、`*`、`/`、`//` 與比較大小的 `<`、`<=`、`>`、`>=` 接受整數型別與 `float`；
  `%` 接受整數型別；`==` 與 `!=` 接受所有型別。兩側型別必須相同，算術運算子的結果也是該型別，但有兩個例外：
  `/` 一律得到 `float`，兩個 `float` 的 `//` 得到 `int`。
- `**` 的兩側是相同的整數型別，或是一個 `float` 與一個 `int`，結果是左側的型別。右側是 `float` 時在該處被拒絕，
  訊息是 `expected int, found float`。
- 一元 `-` 需要 `int` 或 `float`，因為其他型別沒有小於 0 的值；錯誤位於它的運算元，與 `not` 相同。
- `&`、`|` 與 `^` 的兩側必須是相同的整數型別，`<<` 與 `>>` 接受一個整數與一個 `int`，`~` 接受任何整數。
  結果是左側的型別，只有一側時就是該側的型別。旁邊是 `bool` 時，訊息會說出 Zerg 的寫法：
  `&` 是 `'and'`，`|` 是 `'or'`，`~` 是 `'not'`，其他運算子則三者都列出。先檢查有沒有 `bool`，再檢查有沒有 `float`（`%` 也是），
  例如 `& cannot take float`，最後才是兩側的其他問題。
- `int`、`uint`、`byte`、`rune`、`float` 與 `str` 能轉換任何整數，後兩者也能轉換 `float`。
  `str` 接受所有型別，包括 `bool` 與 `str`。其他型別都不接受 `float`，
  因為如何取整是一種選擇：`x // 1` 是向下取整。轉型依序檢查引數的數量、引數，再檢查引數的型別。
- 運算式的位置是略過所有 `(` 之後的第一個 token，因此 `(1) + 2` 位於 `1`。
- `and` 與 `or` 檢查完一側才讀取下一側；其他運算子在讀完兩側之後才檢查兩側。
  呼叫依序檢查名稱、引數的數量，再由左到右檢查每個引數。
- 指派依序檢查變數、它是否為 `mut`、值與型別。`return` 依序檢查函式是否有結果、值、值的型別，以及 `if` 之後的條件。
  單獨成為述句的呼叫先檢查整個呼叫，再檢查它沒有結果。條件先於它的區塊。

### zerg 如何找到第一個錯誤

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

### make test 執行的檢查

每個步驟都是獨立的 target，`make help` 不列出它們：

| 指令            | 作用                                                         |
| --------------- | ------------------------------------------------------------ |
| `make lint`     | 對所有檔案執行 `pre-commit` hooks，並執行 `go vet`           |
| `make grammar`  | 證明 [`GRAMMAR`](../GRAMMAR) 只有一種讀法                    |
| `make testdata` | 執行以 Zerg 寫成的測試；未取得 `testdata` submodule 時略過   |
| `make same`     | 證明 `zerg1` 與 `zerg` 的行為與產生的 C 都相同               |
| `make selfhost` | 證明 `zerg` 能編譯自己，且結果逐位元組相同                   |
| `make anywhere` | 證明 `zerg` 在任何資料夾都找得到 runtime 與標準函式庫        |
| `make failures` | 證明 C compiler 失敗時 `zerg` 的回報，以及它隱藏 `cc` 的訊息 |
| `make files`    | 證明 `io.write_file` 寫入整個檔案，否則什麼都不改變          |
| `make print`    | 證明 `print` 能寫出每種型別的值，而且不會遺失文字            |
| `make why`      | 證明錯誤使 `zerg1` 不結束時，`make build` 仍會說明原因       |
| `make contract` | 證明產生的 C 與 runtime 都遵循 [C 契約](c-contract.zh-TW.md) |
| `make programs` | 以 C 契約的 flags 建出並執行以 Zerg 寫成的測試               |

`testdata` 中的測試是私有 submodule，所以 GitHub CI 只執行 `make grammar`，並在 Linux 上以 GCC 與 Clang
執行 `make build selfhost anywhere failures files print contract`。`zerg-testdata` 的 CI 每週以相同的 compiler
執行這些測試，也包括 macOS。`scripts/with-cc.sh gcc make programs` 以指定的 C compiler 作為 `cc` 執行一個指令。

### 測試

`bin/testdata <zerg> <testdata>` 建置並執行測試中 `run`、`run-fail` 與 `compile-fail` 的每個測試。
後面可以加上要執行的種類或測試，例如 `run`、`run/a.zg` 或 `run/two_files`。

- 一個測試是檔案 `<kind>/<name>.zg`，或是資料夾 `<kind>/<name>/`，用於由多個檔案組成的程式。
  資料夾中只建置 `main.zg`，其他 `.zg` 都不是測試。兩者的 `<kind>/<name>.err` 都放在旁邊，
  內容是程式寫到 stderr 的文字；`<kind>/<name>.out` 則是它印出的文字，沒有這個檔案就表示什麼都不印。
- 在 `compile-fail` 中，檔案的 `.err` 以行號開頭；資料夾的 `.err` 以出錯檔案的路徑開頭，從該資料夾算起，
  例如 `a/b.zg:3:5: reason`。之後是[原始碼的那一行](#原始碼的那一行)。
- `bin/testdata` 對測試與切割結果的每個拒絕，都從原始碼算出那一行與它的標示。沒有它們的拒絕就算失敗，
  不論 `.err` 寫了什麼。
- 永遠不會執行，或有兩種解讀的東西都算失敗：沒有 `main.zg` 的資料夾、沒有對應測試或放在資料夾裡的 `.err`、
  `compile-fail` 中的 `.out`，以及同名的檔案與資料夾。

### 切割檢查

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
未取得 `testdata` submodule 時兩者都略過。沒有任何測試向 `zerg0` 詢問答案：它只需要能編譯 `zerg.zg`。

### zerg1 與 zerg 的行為相同

`bin/testdata -same <zerg1> <zerg> <folder>...` 以兩個編譯器建置各資料夾下的每個 `.zg`；檔案可以代替資料夾。
兩者給出相同的結束碼與輸出、
交給 `cc` 相同的 C，建出的程式行為也相同。C 是在途中取得的：`PATH` 最前面的 `cc` 保留它的標準輸入，再呼叫真正的 `cc`。
資料夾測試只建置其中的 `main.zg`。

`make same` 對測試與 `src/compiler/zerg.zg` 執行它。出現差異，表示同一份原始碼由 `zerg0` 產生的 C 與由 `zerg` 產生的 C 行為不同。

## print

`print x` 是述句，把 `x` 的文字與換行寫到 stdout：

```zerg
fn main() {
    print "Hello, Zerg!"
    print 7 / 2             # 3.5
    print ""                # an empty line
}
```

- 文字與 `str(x)` 相同，所以只有值，不含型別。
- 它接受一個任何型別的值。這個型別是 `object`，所有型別都屬於它。目前只有 `print` 使用它：`object` 是 `GRAMMAR`
  中沒有任何規則使用的關鍵字，因此程式不能寫出它。
- 文字在下一個述句執行之前就已寫出，因此不論程式如何結束，都不會遺失。寫入失敗時會 raise，
  例如 `stdout: No space left on device`。
- `scope.zg` 的 `TYPES` 列出所有型別。`make print` 印出每種型別的一個值，遇到它沒有準備值的型別就會失敗。

## Sugar

Sugar 是 Zerg 既有寫法的簡短形式：

| Sugar           | 等同於              |
| --------------- | ------------------- |
| `return x if c` | `if c { return x }` |
| `match`         | 一層包一層的 `if`   |
| `f"a {x}"`      | `"a " + str(x)`     |

### return x if c

- `return x if c` 先求 `c`，成立時才求 `x`。`c` 不成立時函式會繼續執行，因此它永遠不會結束一條路徑。
- 這個 `if` 屬於 `return`，不是運算式的一部分：接在其他述句之後是語法錯誤，例如 `x := a if c`。它沒有 `else`。
- 錯誤依原始碼的順序回報，因此 `x` 的錯誤先於 `c` 的錯誤。

### match

`match` 依同一個值分成多種情況，每種情況各佔一行：

```zerg
match c {                               # v := c，然後：
    TAB => return "tab"                 # if v == TAB { return "tab" } else {
    10 | 13 => return "line"            # if v == 10 or v == 13 { return "line" } else {
    _ if c < 32 => return "control"     # if c < 32 { return "control" } else {
    _ => {                              # n = n + 1
        n = n + 1                       # return "other"
        return "other"                  # } } }
    }
}
```

- 比對的值只求一次。只執行第一個符合的情況。因為 `if` 不成立而不符合時，會繼續試下一種情況。
- 一種情況是一個或多個以 `|` 分開的值，或代表所有值的 `_`。`=>` 之後是一個述句或一個區塊，在其中宣告的變數隨該情況結束。
- 比對的值可以是 `float` 以外的任何型別，情況的每個值都要是同一個型別。情況可以是整數（前面可以有 `-`）、字串、rune、
  byte、`true`、`false`，或常數的名稱，如 `TAB` 或 `lexer.TAB`。名稱永遠不會宣告變數。
- 沒有任何情況符合時什麼都不做，與沒有 `else` 的 `if` 相同。這不是錯誤。
- 一個值只能有一種不帶 `if` 的情況，寫法不同也一樣，例如 `10` 與 `0xA`。不帶 `if` 的 `_` 之後不能再有情況。
  這兩者都是錯誤，因為那種情況永遠不會執行。帶有 `if` 的情況不影響它之後的情況。
- 有不帶 `if` 的 `_`，或 `true` 與 `false` 都有不帶 `if` 的情況時，才涵蓋所有的值。只有這時 `match` 才可能結束每條路徑。
- 先檢查比對的值，再依原始碼的順序檢查每種情況：能否執行到、由左到右的值、條件，最後是述句。
- `match` 與 `_` 是關鍵字，因此都不能當成名稱。

### f"{x}"

f-string 是帶有值的文字，寫出來就像它的結果：

| f-string               | 等同於                      |
| ---------------------- | --------------------------- |
| `f"{word} is not mut"` | `str(word) + " is not mut"` |
| `f"line {n + 1}"`      | `"line " + str(n + 1)`      |
| `f"{{{n}}}"`           | `"{" + str(n) + "}"`        |

- 每個 `{}` 裡是一個任何型別的運算式，顯示為 `str(x)` 的文字。這些值由左到右求值，每個只求一次。
- `{{` 是字元 `{`，`}}` 是 `}`。其他 escape 與字串相同。沒有 `f` 的字串中，大括號只是一般字元。
- `{}` 裡不能有字串、另一個 f-string 或註解：請先把文字存成變數。rune 與 byte 可以使用，`'}'` 與 `'"'` 也可以。
  因此不必讀取運算式就能找到 token 的結尾。
- `f` 緊接在 `"` 之前。變數仍然可以叫 `f`。
- 常數可以是 f-string，內容限於常數能有的值。
- `import` 與 `match` 的情況只接受字串，不接受 f-string。

運算式裡的錯誤指向它在運算式中的位置。以下是大括號的錯誤：

| 訊息                                                    | 位置   | 時機                                  |
| ------------------------------------------------------- | ------ | ------------------------------------- |
| `this '{' has no '}'; ...`                              | 該 `{` | 在它的 `}` 之前先遇到行尾或另一個 `{` |
| `this '}' has no '{'; ...`                              | 該 `}` | 文字中有單獨的 `}`                    |
| `a string cannot be inside {...}; give it a name first` | 該 `"` | `{}` 裡有 `"`，且同一行之後還有 `}`   |
| `a comment cannot be inside {...}`                      | 該 `#` | `{}` 裡有 `#`，且同一行之後還有 `}`   |
| `this {} is empty; ...`                                 | 該 `{` | `{}` 裡沒有內容，或只有空格           |

最後一個由 parser 找到，其他由 lexer 找到。`{}` 裡有 `"` 或 `#`，但同一行之後沒有 `}` 時，視為 `{` 沒有對應的 `}`。

### 新的 sugar

符合以下所有條件才加入新的 sugar，加入它的變更也要把它列進上表：

1. 它等同於 Zerg 既有的一種較長的寫法。
2. 它的行為與該寫法完全相同：以相同的順序執行相同的部分。
3. 真實的程式一再寫出較長的寫法。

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

## runtime

`src/runtime` 包含 `str`、有檢查的整數型別、`float`、它們的轉型與 builtin。它會編譯進每個執行檔。

- `int` 是有號 64 位元整數。`uint` 是 64 位元、`byte` 是 8 位元、`rune` 是 32 位元，三者都是無號整數。
  結果或轉型放不進它的型別時，會引發 runtime exception，例如 `int overflow` 或 `byte overflow`。
- `a % b` 永遠不為負，`a // b` 是與它相配的商：`a` 就是 `(a // b) * b + a % b`。因此 `-7 // 2` 是 `-4`，
  `7 // -2` 是 `-3`。`b` 為 0 會引發 `division by zero`。最小的 `int` `// -1` 是溢位，`% -1` 則一律是 0。
- `int` 的位元是它的二補數。`a << n` 丟掉移出的位元，永遠不會溢位。`a >> n` 在 `int` 上保留正負號，
  因此與 `//` 一樣向下取整；在其他型別上則補 0。`n` 小於 0，或不小於 `a` 的型別的位元數時，
  兩者都會引發 `shift count out of range`。
- `b` 小於 0 時，`a ** b` 會引發 `negative exponent`；`0 ** 0` 是 1。
- `float` 是 IEEE-754 的 binary64，也就是 C 的 `double`，它的算術運算不會引發例外：`1.0 / 0` 是無限大，`0.0 / 0` 是 NaN。
  兩個整數的 `a / b` 就是 `float(a) / float(b)`，因此 `7 / 0` 也是無限大。`float(n)` 是最接近的 `float`。
- 兩個 `float` 的 `a // b` 是 `a / b` 取整，方向與整數的 `//` 相同：`b` 大於 0 時向下，小於 0 時向上。
  因此 `-3.7 // 1` 是 `-4`，而 `1.0 // 0.1` 是 10，因為 `1.0 / 0.1` 就是 10。`b` 為 0 會引發 `division by zero`，
  NaN 會引發 `NaN is not an int`，`int` 放不下則會引發 `int overflow`。
- `float` 的 `x ** n` 以乘法計算，不呼叫 C 的 `pow`，因為它的最後幾位數在各系統不同。`n` 小於 0 時是 `1 / x ** -n`。
- `float` 的 `str(x)` 是一個 FLOAT，小於 0 時前面有 `-`，並使用能讀回 `x` 的最少位數：`3.0`、`0.1`、`-0.0`。
  從 `1e16` 起，以及小於 `0.0001` 時使用指數，如 `1.5e-7`。其餘是 `Inf`、`-Inf` 與 `NaN`。
  runtime 只用整數找出這些數字，因此每個系統的結果都相同。
- `bool` 的 `str(x)` 是 `true` 或 `false`，`str` 的 `str(x)` 是 `x` 本身。
- 整數的 `str(x)` 是 `x` 的十進位文字，但 `rune` 得到的是該字元的 UTF-8。`rune` 可能存有不是字元的數字，
  也就是 surrogate 或大於 0x10FFFF，而只有 `str(x)` 會引發 `invalid rune`。
- `str` 是一串永不改變的位元組，帶有擁有者計數。字面值永遠不會被釋放。
- 所有權只有一條規則：產生 `str` 的每一步擁有它，使用它的那一步則接手它。變數在取得另一個值時、
  所在區塊結束時，以及 `return` 之前釋放它的 `str`。
- runtime exception 會在 stderr 說明原因並以 2 結束。程式目前還無法處理它。

builtin 是 `zerg` 的原始碼需要、而 Zerg 無法表達的功能：

| Builtin                                        | 作用                                                             |
| ---------------------------------------------- | ---------------------------------------------------------------- |
| `arg(i: int) -> str`                           | 程式的一個引數，從 0 起算；數量不足時為空                        |
| `program_folder() -> str`                      | 程式所在的資料夾，以 `/` 結尾；找不到時為空                      |
| `file_exists(folder: str, path: str) -> bool`  | `folder` 之下的檔案，大小寫須完全相同；`folder` 可以是空的       |
| `len(s: str) -> int`                           | 位元組數                                                         |
| `byte_at(s: str, i: int) -> int`               | 一個位元組                                                       |
| `slice(s: str, from: int, to: int) -> str`     | 從 `from` 到 `to`（不含 `to`）的位元組                           |
| `cc(code: str, runtime: str, out: str) -> int` | 編譯 C；回傳 `cc` 的結束碼，沒有 `cc` 為 127，沒有 runtime 為 -1 |
| `fail(why: str)`                               | 在 stderr 說明原因並以 1 結束                                    |
| `internal_error(why: str)`                     | 在 stderr 印出 `internal error:` 與原因，並以 3 結束             |

## 標準函式庫

`src/std` 是以 Zerg 寫成的標準函式庫。`import "io"` 讀取 `src/std/io.zg`，並和其他模組一樣編譯進程式：

| 模組 | 函式                            | 作用                                                 |
| ---- | ------------------------------- | ---------------------------------------------------- |
| `io` | `read_file(path: str) -> str`   | 整個檔案；無法讀取時引發 runtime exception           |
| `io` | `write_file(path: str, s: str)` | 把整個檔案換成 `s`；無法寫入時引發 runtime exception |

```zerg
import "io"

fn size(path: str) -> int {
    return len(io.read_file(path))
}
```

- `make install` 把標準函式庫放在 `lib/zerg/std`。`zerg` 尋找它的方式與 [runtime](#呼叫-c-編譯器) 相同：從自己的資料夾
  先找 `../lib/zerg/std`，再找 `../src/std`，絕不在目前資料夾尋找。沒有標準函式庫時，不使用它的程式仍能編譯，
  使用它的程式則以 `no standard library: ...` 拒絕。
- 它的檔案可以呼叫其他檔案不能呼叫的 runtime 函式，也就是 `scope.zg` 的 `RUNTIME` 所列的函式，例如 `zg_read_file`，
  名稱與在 C 中相同。在一般程式中，`zg_read_file` 只是一個普通的名稱，而且沒有宣告。
- 新增這種函式時，要加入 `zerg.c`、`zerg.h`、`RUNTIME` 與 `scripts/contract` 認得的名稱；
  它所在的模組由 `zerg.zg` 引入時（例如 `io`），也要加入 `zerg0` 的 builtin。
- `zerg0` 從 `src/std` 讀取標準函式庫，因為 `zerg.zg` 也使用它。

`io.write_file` 換掉整個檔案，否則什麼都不改變：

- 它先寫到檔案旁邊的新資料夾 `.zerg-XXXXXX`，只有該使用者能開啟，再把寫好的檔案 rename 成目標檔案。因此其他程式只會看到
  舊的或新的檔案，不會看到一部分。任何一步失敗時，它先移除該資料夾再引發例外。只有終止程式的 signal 會留下該資料夾。
- 連結會保留，寫入的是它指向的檔案，即使那個檔案還不存在。
- 既有的檔案保留它的擁有者、群組，以及讀、寫與執行的權限；無法保留時引發例外。新檔案的權限由 umask 決定。
- 目標是資料夾或裝置（例如 `/dev/null`），或使用者不能寫入該檔案時，會引發例外。使用者也必須能寫入檔案所在的資料夾。
- 對系統來說這是一個新檔案：舊檔案的其他 hard link 仍是舊的內容，而舊檔案的其他設定（例如 ACL）不會保留。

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
