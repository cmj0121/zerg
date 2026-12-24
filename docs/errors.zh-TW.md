---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# 錯誤

[English](errors.md) | 繁體中文

本文譯自 [errors.md](errors.md)；兩者不一致時，以英文版為準。

`zerg` 拒絕什麼、依什麼順序，以及它說什麼。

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

## 原始碼的那一行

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

## why 與 help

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
  [The why of every message](errors.md#the-why-of-every-message)。

## lexer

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
- f-string 從 `f` 到最後的 `"` 是一個 token。它有字串的訊息，位置在 `f`，另外還有[大括號](language.zh-TW.md#fx)的訊息。
  這些問題都在 parser 讀取 `{}` 的內容之前找到。
- 字元從它的 `'` 開始，或從緊接在前的 `b` 開始。它的問題依表格的順序尋找。

`<byte>` 是被拒絕內容的第一個位元組，以單引號括住：

| 位元組                                                    | 顯示為                                        |
| --------------------------------------------------------- | --------------------------------------------- |
| `\`（0x5c）                                               | `'\\'`                                        |
| 0x20 到 0x7e 之間的其他位元組                             | 它本身，如 `'$'`                              |
| tab、`\n`、`\r`（0x09、0x0a、0x0d）                       | `'\t'`、`'\n'`、`'\r'`                        |
| 0x00 到 0x08、0x0b、0x0c、0x0e 到 0x1f，以及 0x7f 到 0xff | `'\xNN'`，小寫十六進位，如 `'\x07'`、`'\xc3'` |

## parser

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

## import

模組的來源只由路徑的文字決定，與磁碟上有什麼無關：

| 路徑                       | 來源                                       |
| -------------------------- | ------------------------------------------ |
| 以 `pkg:` 開頭             | 目前的 package：主檔案資料夾之下的檔案     |
| 不是上者，且第一段含有 `.` | 遠端 repo，`zerg` 目前還無法讀取           |
| 其他                       | [標準函式庫](language.zh-TW.md#標準函式庫) |

`import "pkg:a/b"` 的模組名稱是 `b`，`import "pkg:a/b" as c` 的是 `c`。
模組是檔案 `a/b.zg`；[資料夾](language.zh-TW.md#有-modzg-的資料夾) `a/b` 有 `mod.zg` 時，則是 `a/b/mod.zg`。每個 import 依此順序檢查：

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

## 名稱、signature 與路徑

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

## 常數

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

## 型別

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
