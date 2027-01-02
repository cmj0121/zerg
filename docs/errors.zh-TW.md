---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# 錯誤

[English](errors.md) | 繁體中文

本文譯自 [errors.md](errors.md)；兩者不一致時，以英文版為準。

`zerg` 拒絕什麼、依什麼順序，以及它說什麼。

## 所有拒絕的約定

`zerg` 在第一個錯誤處拒絕程式，格式為 `file:line:col: message [code]`，其中[代碼](#代碼)指出違反的規則。
行與欄從 1 起算，以位元組計，且只有 `\n` 會開始新的一行。`\r\n` 讀成 `\n`，
因此兩種換行的檔案，在相同的位置有相同的錯誤。哪個錯誤是第一個，由以下順序決定：

1. lexer 讀取原始碼直到第一個壞 token，並停在那裡。壞 token 只在 parser 讀到它時才回報，
   因此在它之前的 parser 錯誤優先。
2. parser 讀取 token。它只看下一個 token，並在第一個不符合的 token 處拒絕，或指向在它之前、
   [沒有關閉的括號](#parser)。
3. 一個檔案整份剖析完成後，依原始碼順序檢查它的 import。接著依同樣的順序，讓它引入的每個檔案經過 1 到 3，
   已經檢查過的檔案除外。
4. 程式的所有檔案都完成後，checker 再逐一檢查它們，每個檔案都排在它引入的檔案之後。在每個檔案中，它依原始碼順序讀取
   每個 signature、每個常數的名稱與每個 `struct` 的欄位與每個 `enum` 的變體，在主檔案中接著尋找 `main`，再找出無法建立值的型別，
   再計算每個常數，然後從第一個 token 到最後一個，逐一讀取每個函式。

主檔案是交給 `zerg` 的那個檔案，它的 `file` 就是輸入的路徑。模組的 `file` 是輸入的主檔案資料夾加上模組的路徑：
執行 `zerg src/main.zg` 時是 `src/a/b.zg:3:5`。執行 `zerg test` 時是從目前資料夾算起的路徑，測試檔案則在它的模組之後
經過 1 到 4。

## 原始碼的那一行

每個拒絕都在訊息下方顯示那一行，並以 `^` 標出位置：

```text
demo.zg:3:9: count is not declared [E218]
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
demo.zg:3:5: i is not mut [E220]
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
- `source.refuse` 同時接收兩者，沒有 `help` 時是 `""`。測試或切割檢查中的拒絕缺少 `why` 或代碼時，`make testdata` 會失敗。
  因此新的拒絕需要 `why`、代碼、一個顯示它的測試，以及下方表格中的一行。
- 每個訊息的 `why` 與 `help` 都是英文。

## 代碼

每個拒絕的第一行結尾都是原始碼違反的規則的代碼：

```text
demo.zg:3:5: i is not mut [E220]
```

`zerg explain E220` 印出那條規則、一個違反它的程式，以及一個沒有違反的程式：

```text
E220: only a variable declared with mut changes

A variable that is declared with := never changes, nor does an item or a field of it. Declare it
with mut to change it. A parameter changes only with a &mut before its type, and so does the variable
of the caller, which is a mut one too. Without it, mut x := x starts a copy that changes.

wrong:
fn main() {
    i := 0
    i = i + 1
    print i
}

right:
fn main() {
    mut i := 0
    i = i + 1
    print i
}
```

- 代碼是 `E` 加三個數字。`E1xx` 是 token 與語法，`E2xx` 是 import、名稱與宣告，`E3xx` 是型別與常數，
  `E4xx` 是函式的流程、`main` 與測試。
- 代碼指向規則，而不是訊息：訊息的文字可以改，代碼不變。同一條規則的兩個訊息有同一個代碼。
- 代碼永遠不改作其他規則。不再使用的規則在下表中保留它的那一行，標為 `retired`。
- `zerg explain` 不需要網路。它從 `zerg` 所在的資料夾讀取 `../lib/zerg/explain`，否則讀取 `../src/compiler/explain`
  中的 `<code>.txt` 並印出。沒有這個檔案時，它印出 `no refusal has the code <code>; the codes are in docs/errors.md`，
  並以 1 結束。不是這種格式的代碼也得到同樣的回答。
- 在檔案中，`wrong:` 這一行開始違反規則的程式，`right:` 開始遵守規則的程式。兩者中，`file: <path>`
  這一行開始程式的另一個檔案，路徑從主檔案的資料夾算起。`<0xNN>` 代表一個位元組 `NN`，因為文字檔放不下不是 UTF-8 的位元組。
- `make explain` 建出每個代碼的兩個程式：第一個以該代碼被拒絕，第二個能 build。`src/compiler` 的代碼沒有檔案或下表沒有那一行，
  或檔案、表中的一行沒有對應的代碼時，它會失敗。

| 代碼   | 規則                                             | 訊息                                             |
| ------ | ------------------------------------------------ | ------------------------------------------------ |
| `E101` | 位元組開始一個 token                             | `unexpected character <byte>`                    |
| `E102` | Zerg 寫 `and`、`or` 與 `not`                     | `unexpected '&&'; use 'and'`, and of `\|\|`, `!` |
| `E103` | 數字在字母、數字或 `_` 之前結束                  | `a number cannot be followed by <byte>`          |
| `E104` | 原始碼是 UTF-8                                   | `the comment is not UTF-8`, of a string, a rune  |
| `E105` | 字串在同一行結束                                 | `the string does not end on its line`            |
| `E106` | 只有 `\n`、`\r`、`\t`、`\0`、引號與 `\\` 是跳脫  | `the string has an unknown escape; ...`, a rune  |
| `E107` | byte 是 ASCII                                    | `a byte holds only an ASCII character`           |
| `E108` | 單引號只放一個字元                               | `single quotes hold exactly one character`       |
| `E109` | f-string 的每個 `{` 都有它的 `}`                 | `this '{' has no '}'; ...`, and of `}`           |
| `E110` | f-string 的值裡沒有字串                          | `a string cannot be inside {...}; ...`           |
| `E111` | f-string 的值裡沒有註解                          | `a comment cannot be inside {...}`               |
| `E112` | f-string 的 `{}` 放一個值                        | `this {} is empty; ...`                          |
| `E113` | token 依照 `GRAMMAR`                             | `expected <wanted>, found <found>`               |
| `E114` | 最多 100 層                                      | `nested more than 100 levels deep`               |
| `E115` | import 在最前面                                  | `an import comes before every function, ...`     |
| `E116` | `mut` 只在函式中                                 | `mut is only for a variable of a function; ...`  |
| `E117` | 常數以 `const` 開始                              | `a constant needs const; ...`                    |
| `E118` | `pub import` 沒有 `as`                           | `pub import keeps the name of the module; ...`   |
| `E119` | `const` 只在函式之外                             | `const is only for a constant of a file, ...`    |
| `E120` | struct 只以完整的值建立                          | `<name>{...} is always a whole value; ...`       |
| `E121` | 每個括號都有關閉                                 | `this '(' has no ')'`, and of `[` and `{`        |
| `E201` | 只有 `mod.zg` 有 `pub import`                    | `only a mod.zg makes a module public; ...`       |
| `E202` | 路徑不是相對的                                   | `a path is never relative; ...`                  |
| `E203` | 尚不支援遠端 repository                          | `a module of a remote repository is not ...`     |
| `E204` | 沒有 `pkg:` 的路徑在標準函式庫中                 | `the standard library has no such module; ...`   |
| `E205` | 路徑的每一段都是名稱                             | `<part> is a keyword, not a name`, `a path ...`  |
| `E206` | 沒有檔案 import 套件的 `mod.zg`                  | `the mod.zg beside the main file is ...`         |
| `E207` | 有 `mod.zg` 的資料夾以自己的路徑 import          | `mod.zg is the module of its folder; ...`        |
| `E208` | 有 `mod.zg` 的資料夾是封閉的                     | `only the files in <folder> can import ...`      |
| `E209` | 路徑指向一個檔案，大小寫完全相同                 | `there is no file <file>, in this exact case`    |
| `E210` | 路徑只指向一個檔案                               | `<file> and <file> are the same module; ...`     |
| `E211` | import 不形成循環                                | `the imports form a cycle: ...`                  |
| `E212` | 檔案只 import 一個模組一次                       | `<file> is already imported`                     |
| `E213` | 名稱不取代 builtin 或型別                        | `<name> is a builtin`, `<name> is a type; ...`   |
| `E214` | 名稱在它的位置只宣告一次                         | `<name> is already declared`, `... a module`     |
| `E215` | 每個欄位與變體都有自己的名稱                     | `<name> is already a field`, `... a variant`     |
| `E216` | 變數不遮蔽定義、模組或型別                       | `<name> is already a function`, and the others   |
| `E217` | 新變數不遮蔽 `mut` 變數                          | `<name> is already a mut variable; ...`          |
| `E218` | 名稱在使用前宣告                                 | `<name> is not declared`                         |
| `E219` | 型別是 Zerg 或檔案的型別                         | `<name> is not a type`                           |
| `E220` | 只有以 `mut` 宣告的變數會改變                    | `<name> is not mut`                              |
| `E221` | 常數與變體永不改變                               | `<name> is a constant, and never changes`        |
| `E222` | 函式只能被呼叫                                   | `<name> is a function, not a value`              |
| `E223` | 模組透過它的函式與常數使用                       | `<name> is a module; ...`                        |
| `E224` | 只有函式能被呼叫                                 | `<name> is not a function`                       |
| `E225` | 模組在使用前 import                              | `<name> is not an imported module`               |
| `E226` | 其他檔案只用 `pub` 的部分                        | `<name> is private; write pub before ...`        |
| `E227` | 模組只給其他檔案它的 `pub import`                | `<file> has no public module <name>`             |
| `E228` | 沒有檔案呼叫 `main`                              | `main cannot be called from another file`        |
| `E229` | 模組只有它自己的檔案定義的名稱                   | `<file> has no function <name>`, and the others  |
| `E230` | 變體是值，它的 `enum` 是型別                     | `<name> is a variant, not a type`                |
| `E231` | 只有 struct 以 `{ }` 建立                        | `<name> is not a struct`                         |
| `E232` | `enum` 的值是它的一個變體                        | `<name> is an enum, not a value`, and others     |
| `E233` | struct 的值以 `{ }` 寫出                         | `<name> is a struct, not a value`, and one       |
| `E234` | `enum` 只有定義中的變體                          | `<enum> has no variant <name>`                   |
| `E235` | 任何值之後的 `.` 指向它的 struct 的欄位          | `<name> has no field <field>`                    |
| `E236` | 每個欄位只給一個值                               | `the field <field> already has a value`          |
| `E237` | 欄位依定義的順序                                 | `the field <field> comes before <field>`         |
| `E238` | struct 以所有欄位建立                            | `the field <field> of <name> has no value`       |
| `E239` | 有私有欄位的 struct 在它的檔案中建立             | `only <file> can create a <name>`                |
| `E240` | 變體的每個型別各給一個值                         | `values of <name>: expected <count>, ...`        |
| `E241` | 沒有型別的變體沒有 `( )`                         | `<name> holds no value; write it without ( )`    |
| `E242` | case 是常數，不是變數                            | `<name> is a variable; ...`                      |
| `E243` | case 是常數或變體，不是函式                      | `<name> is a function; a case takes only ...`    |
| `E244` | 有 `\|` 的 case 不取出值                         | `a case with a '\|' takes no value out; ...`     |
| `E245` | 沒有檔案引入測試檔案                             | `<file> holds tests, which no file imports`      |
| `E301` | 值有它的位置需要的型別                           | `expected <type>, found <type>`                  |
| `E302` | 運算子只接受它的型別                             | `<operator> cannot take <type> and <type>`       |
| `E303` | 位元運算子不接受 `bool`                          | `<operator> cannot take bool; use <keywords>`    |
| `E304` | 呼叫的每個參數各有一個引數                       | `arguments of <name>: expected <count>, ...`     |
| `E305` | 沒有結果的呼叫不是值                             | `<name> returns nothing`                         |
| `E306` | 數字符合它的型別                                 | `the number is too large for <type>`, too small  |
| `E307` | 轉換接受數字，`str(x)` 接受任何值                | `<type> cannot take <type>`, and the others      |
| `E308` | 沒有 `bool(x)`                                   | `there is no bool(x); ...`                       |
| `E309` | `match` 不接受 `float`、struct、`object` 或 list | `match cannot take <type>; ...`                  |
| `E310` | 只有 list 有項目                                 | `<type> has no items; only a list does`          |
| `E311` | `for` 走過 list 或 `str`                         | `a for goes through a list or a str, ...`        |
| `E312` | 空 list 有已知的型別                             | `the type of [] is not known`                    |
| `E313` | 型別只有自己的函式                               | `<type> has no function <name>`                  |
| `E314` | list 的函式只改變變數                            | `<name> changes only the list of a variable`     |
| `E315` | 結果不會被丟棄                                   | `the result of <name> is not used`               |
| `E316` | 每個型別都能建立值                               | `no <name> can ever be created: ...`             |
| `E317` | 常數是數字、`bool` 或 `str`                      | `a constant cannot be or use a list`, and two    |
| `E318` | 常數不呼叫函式                                   | `a constant cannot call a function`              |
| `E319` | 常數不形成循環                                   | `the constants form a cycle: ...`                |
| `E320` | 常數不以 `float` 計算                            | `a constant cannot compute with float; ...`      |
| `E321` | 常數不引發 exception                             | `int overflow`, `division by zero`, and others   |
| `E322` | `&mut` 參數只接受變數，或它的欄位或項目          | `a &mut parameter takes only a variable ...`     |
| `E323` | 一次呼叫只把一個變數給一個 `&mut` 參數           | `<name> is already given to a &mut ...`          |
| `E401` | 程式有 `main`                                    | `the program has no main`                        |
| `E402` | `main` 不是 `pub`                                | `main cannot be pub`                             |
| `E403` | `main` 不接受參數                                | `main takes no parameters`                       |
| `E404` | `main` 不回傳                                    | `main returns nothing`                           |
| `E405` | 有結果的函式在每條路徑上都 return                | `<name> can end without a return`                |
| `E406` | 每個敘述與每個 case 都能到達                     | `this is never reached`                          |
| `E407` | `enum` 的 `match` 涵蓋每個變體                   | `the match has no case for <name>, ...`          |
| `E408` | 每個值只有一個 case                              | `this value already has a case`                  |
| `E409` | `break` 與 `continue` 在迴圈中                   | `<keyword> is outside every loop`                |
| `E410` | 沒有結果的函式不回傳值                           | `this function returns nothing`                  |
| `E411` | 有結果的函式回傳值                               | `this return has no value`                       |
| `E412` | 測試不接受參數                                   | `a test takes no parameters`                     |
| `E413` | 測試不回傳                                       | `a test returns nothing`                         |
| `E414` | 情況的範圍至少有一個值                           | `this range is empty`                            |

## lexer

| 訊息                                                    | 位置     | 時機                                |
| ------------------------------------------------------- | -------- | ----------------------------------- |
| `unexpected character <byte>`                           | 該位元組 | 不開始任何 token 的位元組           |
| `unexpected '<operator>'; use '<keyword>'`              | 它的開頭 | `&&`、`\|\|`，或後面不是 `=` 的 `!` |
| `a number cannot be followed by <byte>`                 | 該位元組 | 緊接在數字之後的 `[A-Za-z0-9_]`     |
| `a number cannot be followed by <byte>; write <number>` | 該位元組 | `1e+5`、`1E5` 或 `0XFF`             |
| `the comment is not UTF-8`                              | 它的 `#` | 到 `\n`、`\r` 或 EOF 為止不是 UTF-8 |
| `the string does not end on its line`                   | 它的 `"` | 結束前遇到 `\n`、`\r` 或 EOF        |
| `the string has an unknown escape; ...`                 | 它的 `"` | `\` 之後是其他字元或 EOF            |
| `the string is not UTF-8`                               | 它的 `"` | 字串有結束，但不是 UTF-8            |
| `the character has an unknown escape; ...`              | 它的開頭 | `\` 之後是其他字元或 EOF            |
| `the character is not UTF-8`                            | 它的開頭 | `'` 之後的位元組不是字元            |
| `a byte holds only an ASCII character`                  | 它的 `b` | BYTE 裡有大於 0x7f 的字元           |
| `single quotes hold exactly one character`              | 它的開頭 | 沒有字元、超過一個，或之後沒有 `'`  |

- 後面不是 `\n` 的 `\r` 不開始任何 token，即使它出現在註解的結尾也一樣。`!=` 是運算子，單獨的 `&` 或 `|` 也是。
- `0` 是一個完整的 INT，所以 `01` 會在 `1` 處被拒絕；之後沒有十六進位數字的 `0x`，以及 `0X`，則在 `x` 處被拒絕。
  該位元組之前的 INT 是一個 token，parser 可能先拒絕它。
- 不符合 FLOAT 的部分不屬於該數字：`1e+9` 與 `1E9` 在該字母處被拒絕，`1.` 則由 parser 在 `.` 處拒絕。
- `<number>` 是整個數字在 Zerg 的寫法：`1e+5` 與 `1E5` 是 `1e5`，`1E-5` 是 `1e-5`，`0XFF` 是 `0xFF`。這樣仍不是數字時，
  例如 `1E` 或 `0XG`，訊息在 `<byte>` 之後結束。
- 字串由左到右讀取，第一個問題優先，所以只有有結束的字串才會檢查 UTF-8。字元的問題依表格的順序尋找。
- 未知跳脫的訊息以全部的跳脫結尾：字串是 `only \n, \r, \t, \0, \" and \\ exist`，字元是 `only \n, \r, \t, \0, \' and \\ exist`。
- f-string 是一個 token，有字串的訊息，位置在它的 `f`。大括號的訊息在下方。

`<byte>` 是被拒絕內容的第一個位元組，以單引號括住：

| 位元組                                                    | 顯示為                                        |
| --------------------------------------------------------- | --------------------------------------------- |
| `\`（0x5c）                                               | `'\\'`                                        |
| 0x20 到 0x7e 之間的其他位元組                             | 它本身，如 `'$'`                              |
| tab、`\n`、`\r`（0x09、0x0a、0x0d）                       | `'\t'`、`'\n'`、`'\r'`                        |
| 0x00 到 0x08、0x0b、0x0c、0x0e 到 0x1f，以及 0x7f 到 0xff | `'\xNN'`，小寫十六進位，如 `'\x07'`、`'\xc3'` |

| 訊息                                                    | 位置   | 時機                                  |
| ------------------------------------------------------- | ------ | ------------------------------------- |
| `this '{' has no '}'; ...`                              | 該 `{` | 在它的 `}` 之前先遇到行尾或另一個 `{` |
| `this '}' has no '{'; ...`                              | 該 `}` | 文字中有單獨的 `}`                    |
| `a string cannot be inside {...}; give it a name first` | 該 `"` | `{}` 裡有 `"`，且同一行之後還有 `}`   |
| `a comment cannot be inside {...}`                      | 該 `#` | `{}` 裡有 `#`，且同一行之後還有 `}`   |
| `this {} is empty; ...`                                 | 該 `{` | `{}` 裡沒有內容，或只有空格           |

最後一個由 parser 找到，其他由 lexer 找到。`{}` 裡有 `"` 或 `#`，但同一行之後沒有 `}` 時，視為 `{` 沒有對應的 `}`。
運算式裡的錯誤指向它在運算式中的位置。

## parser

每個拒絕都是 `expected <wanted>, found <found>`，位於找到的 token 的第一個位元組。該 token 是壞 token 時，
改為給出它的 lexer 訊息。`<found>` 是 NAME、INT 或 FLOAT 的文字、`a string`、`an f-string`、`a rune`、`a byte`、
`the end of the line`、`the end of the file`，
或以單引號括住的關鍵字或運算子，如 `'fn'` 或 `':='`。`_` 是關鍵字。

NEWLINE 位於一串換行中的第一個 `\n`，這些換行之間只有空格與註解。檔案不以 `\n` 結尾時，結尾會有一個 NEWLINE，
位於 EOF 的位移。`( )` 或 `[ ]` 內的換行不是 NEWLINE。

| `<wanted>`                        | 規則                                     | 位置                                 |
| --------------------------------- | ---------------------------------------- | ------------------------------------ |
| `a function, a constant ...`      | `head`、`body`                           | import 或定義之後，不是 EOF 的 token |
| `'fn', 'const', ...`              | `definition`                             | `pub` 之後                           |
| `the end of the line`             | `head`、`body`、`block`                  | import、定義或述句之後               |
| `a string`                        | `import_stmt`、`pub_import`              | `import` 之後                        |
| `a name`                          | `import_stmt`、`indexed`                 | `as` 或 `.` 之後                     |
| `a name`                          | `primary_expr`、`operand`                | `.` 之後                             |
| `a name`                          | `function`、`constant`、`struct`、`enum` | 定義的名稱                           |
| `a name`                          | `param`、`type`                          | `,` 之後的參數、型別                 |
| `'mut'`                           | `param`                                  | 參數的 `&` 之後                      |
| `a name`                          | `field`、`fields`                        | 欄位                                 |
| `a name`                          | `list_for`                               | list 裡的 `for` 之後                 |
| `'in'`                            | `list_for`                               | 該名稱之後                           |
| `'('`                             | `function`                               | 函式名稱之後                         |
| `':'`                             | `param`、`field`、`fields`               | 參數或欄位的名稱之後                 |
| `')'`                             | `function`、`operand`、`call_args`       | 參數、`(` expr 或引數之後            |
| `'{'`                             | `block`                                  | signature、條件或 `else` 之後        |
| `'{'`                             | `match_stmt`                             | `match` 的值之後                     |
| `'{'`                             | `struct`、`enum`、`value`                | 型別的名稱或 `object` 之後           |
| `'}'`                             | `block`                                  | `{` 之後沒有換行                     |
| `'}'`                             | `struct`、`fields`、`value`              | 欄位之後，或 `object{}` 的 `{` 之後  |
| `'}'`                             | FSTR                                     | f-string 的 `{}` 裡的值之後          |
| `':='`                            | `constant`                               | `const` 與名稱之後                   |
| `':='`                            | `drop_stmt`                              | 開始述句的 `_` 之後                  |
| `':=' or ':'`                     | `mut_stmt`                               | `mut` 與名稱之後                     |
| `':=', ':', '=', '.', '[' or '('` | `name_stmt`                              | 開始述句的名稱之後                   |
| `'='`                             | `declare`                                | 變數的型別之後                       |
| `'=' or '.'`                      | `indexed`                                | 述句開頭的索引之後                   |
| `'=' or '('`                      | `change`                                 | 開始述句、帶有 `.` 的名稱之後        |
| `a field or '}'`                  | `struct`                                 | 檔案在 `struct` 中結束               |
| `'['`                             | `type`                                   | `list` 之後                          |
| `']'`                             | `type`、`list`、`index`                  | 型別、索引或 list 的內容之後         |
| `a variant`                       | `enum`                                   | `enum` 的第一行                      |
| `a variant or '}'`                | `enum`                                   | `enum` 其他行的開頭                  |
| `the end of the line`             | `enum`                                   | 它的 `{` 或一種變體之後              |
| `')'`                             | `variant`、`takes`                       | 型別之後，或情況中的名稱之後         |
| `a statement or '}'`              | `stmt`                                   | 區塊中一行的開頭                     |
| `a value`                         | `operand`                                | 運算元開始的位置                     |
| `a case`                          | `match_stmt`                             | `match` 的第一行                     |
| `a case or '}'`                   | `match_stmt`                             | `match` 中其他行的開頭               |
| `a value of a case`               | `case_value`                             | 情況中的 `\|` 之後                   |
| `a name or '_'`                   | `taken`                                  | 情況中變體的 `( )` 內                |
| `an integer`                      | `bound`                                  | 情況中的 `-` 之後                    |
| `an integer, a rune or a byte`    | `case_value`                             | 情況中的 `..` 或 `..=` 之後          |
| `'=>'`                            | `match_case`                             | 情況的值或條件之後                   |
| `a statement or '{'`              | `match_case`                             | `=>` 之後                            |

以下各有自己的 `why`：

| 原始碼                     | `<wanted>`            | 位置                   |
| -------------------------- | --------------------- | ---------------------- |
| `} else if b {`            | `'{'`                 | 該 `if`；應該寫 `elif` |
| `else` 之後的 `} elif b {` | `the end of the line` | 該 `elif`              |
| `for` 之後的 `} elif b {`  | `the end of the line` | 該 `elif`              |
| 一行開頭的 `elif b {`      | `a statement or '}'`  | 該 `elif`              |
| 當成變數名稱的 `elif := 1` | `a statement or '}'`  | 該 `elif`              |
| 參數以外的型別之前的 `&`   | `a name`              | 該 `&`                 |
| `f(&mut n)`                | `a value`             | 該 `&`                 |

`in` 除非緊接在 `for` 與單獨一個名稱之後，否則在條件或述句結束的地方被拒絕。list 裡的第二個 `for` 或 `if`，在應該是
`]` 的地方被拒絕。範圍不是值，因此其他地方的 `..` 在它之前的值結束的地方被拒絕。

`this '(' has no ')'` 位於 `(`、`[` 或建立 `struct` 的 `{`，時機是外面的括號、所在的區塊或檔案先結束。這種括號之後的換行都是
NEWLINE，所以 parser 停在它的行尾，或 `fields` 中更後面的一行：檔案結尾，或以述句開頭的一行，也就是 `print` 這類關鍵字，或
`:=` 之前的 NAME；在值之後，還包括 `(`、`.` 或 `[` 之前的 NAME。`}` 一定結束 `fields`，即使它原本要結束的是區塊。
與該括號同一行、不符合的 token，則和其他 token 一樣被拒絕。

`an import comes before every function, constant, struct and enum` 位於定義之後的 `import`，前面有 `pub` 時也一樣。
`pub import keeps the name of the module; write it without as` 位於該 `as`。

有三種拒絕會說出該怎麼寫，位置都在不符合的 token：

| 訊息                                                | 位置       | 時機                                              |
| --------------------------------------------------- | ---------- | ------------------------------------------------- |
| `a constant needs const; write const <name> := ...` | 該名稱     | 函式之外，`:=` 或 `:` 之前的名稱，包括 `pub` 之後 |
| `mut is only for a variable of a function; ...`     | 該 `mut`   | 在所有函式之外，包括 `pub` 之後                   |
| `const is only for a constant of a file, ...`       | 該 `const` | 區塊中一行的開頭                                  |

`nested more than 100 levels deep` 讓 `zerg` 與 C 編譯器的 stack 保持很小：

- 一層是一個區塊、一個運算式（述句的值、條件、引數、欄位、項目、索引，或括號與 `{}` 中的運算式）、一個 `not`、
  一個一元 `-` 或 `~`，或一個 `**`（它的右側在這一層裡）。在型別中，每個 `list` 是一層。
- 每個函式與每個常數都從 0 開始。`match` 與 `if` 一樣深，`=>` 之後的述句視為在一個區塊中。`elif` 比前一個 `if` 或 `elif` 深一層，
  與 `else` 裡的 `if` 相同。
- 第 101 層在讀取其第一個 token 之前就被拒絕，因此這個錯誤優先於該 token 上的任何其他錯誤。它位於運算式的第一個 token，
  或位於 `list`、`not`、`-`、`~` 或 `**`，永遠不會是區塊：同一層的條件會先被拒絕。

## import

[模組的來源](language.zh-TW.md#模組)只由路徑的文字決定。每個 import 依此順序檢查：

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
  `<folder>` 是對該檔案封閉的最外層資料夾，因為那才是該檔案能引入的。
- 名稱是 `as` 之後的那一個，沒有 `as` 時是該路徑。在 `pub import` 中，最後三個訊息的結尾是
  `rename its file, since pub import keeps the name`。

## 名稱、signature 與路徑

任何位置的語法錯誤與錯誤的 import 都優先於以下的所有錯誤。每個 signature 依此順序檢查，檢查完一個才換下一個。
常數在這裡只檢查前三項：

| 訊息                         | 位置       | 時機                             |
| ---------------------------- | ---------- | -------------------------------- |
| `<name> is a builtin`        | 定義的名稱 | 它是某個 builtin 或型別的名稱    |
| `<name> is already a module` | 定義的名稱 | 該檔案的某個 import 已有這個名稱 |
| `<name> is already declared` | 定義的名稱 | 在它之前的定義已有這個名稱       |
| `<name> is not a type`       | 該型別     | 不是該檔案能用的型別；結果最後   |
| `main cannot be pub`         | 該 `pub`   | 任何檔案中的 `pub fn main`       |
| `main takes no parameters`   | 第一個參數 | `main` 有參數                    |
| `main returns nothing`       | 該型別     | `main` 有結果                    |

主檔案的所有 signature 之後，`the program has no main` 位於 1:1。接著是[常數](#常數)。
然後依原始碼順序檢查每個函式，先檢查參數：

| 訊息                                      | 位置       | 時機                                           |
| ----------------------------------------- | ---------- | ---------------------------------------------- |
| `<name> is already a function`            | 宣告的名稱 | 某個函式或 builtin 已有這個名稱                |
| `<name> is already a type`                | 宣告的名稱 | 它是型別的名稱，例如 `str`                     |
| `<name> is already a constant`            | 宣告的名稱 | 該檔案的某個常數已有這個名稱                   |
| `<name> is already a struct`              | 宣告的名稱 | 該檔案的某個 `struct` 已有這個名稱             |
| `<name> is already an enum`               | 宣告的名稱 | 該檔案的某個 `enum` 已有這個名稱               |
| `<name> is already a module`              | 宣告的名稱 | 該檔案的某個 import 已有這個名稱               |
| `<name> is already declared`              | 宣告的名稱 | 在它之前的參數已有這個名稱                     |
| `<name> is already a mut variable; ...`   | 宣告的名稱 | scope 內的 `mut` 變數或 `&mut` 參數已有它      |
| `<name> is not a type`                    | 該型別     | 變數的型別不是任何一種型別                     |
| `<name> is not declared`                  | 使用的名稱 | 沒有任何函式、常數或變數有這個名稱             |
| `<name> is a function, not a value`       | 使用的名稱 | 函式之後沒有 `(`，或是指派給函式               |
| `<name> is a module; ...`                 | 使用的名稱 | 模組之後沒有 `.`                               |
| `<name> is not a function`                | 使用的名稱 | 變數或常數之後有 `(`                           |
| `<name> is a constant, and never changes` | 使用的名稱 | 指派給常數                                     |
| `<name> is a variant, and never changes`  | 該變體     | 指派給它                                       |
| `<name> is not mut`                       | 使用的名稱 | 它、它的部分或它的 list 會改變，但它不是 `mut` |
| `this is never reached`                   | 該述句     | 它之前的述句結束了每條路徑                     |
| `this is never reached`                   | 該情況     | 它之前有不帶條件的 `_`                         |
| `<name> is a variable; ...`               | 使用的名稱 | 以變數作為情況的值                             |
| `this value already has a case`           | 該值       | 它之前的情況或同一個情況已有這個值             |
| `this range is empty`                     | 第一端     | 情況的範圍裡沒有整數                           |
| `<keyword> is outside every loop`         | 該關鍵字   | `break` 或 `continue` 外面沒有 `for`           |
| `<name> can end without a return`         | 函式的名稱 | 它有結果，且有一條路徑沒有 `return`            |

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
- 只有不帶 `if` 的 `return`、兩個區塊都會 return 的 `if`，或每種情況都會 return 且涵蓋所有值的 `match`，
  才會結束一條路徑：迴圈可能一次也不執行。在迴圈中，`break` 與 `continue` 和 `return` 一樣會結束一條路徑。

## struct 與 enum

每個 `struct` 的名稱與欄位，以及每個 `enum` 的變體，和 signature 一起，依原始碼的順序檢查：

| 訊息                                           | 位置   | 時機                       |
| ---------------------------------------------- | ------ | -------------------------- |
| `<name> is already a field`                    | 該欄位 | 在它之前的欄位已有這個名稱 |
| `<name> is already a variant`                  | 該變體 | 在它之前的變體已有這個名稱 |
| `no <name> can ever be created: <name> -> ...` | 該型別 | 在尋找 `main` 之後         |

其他檔案的型別 `b.P` 有[模組的名稱](#名稱signature-與路徑)的錯誤，以及：

| 訊息                                                    | 位置   | 時機                   |
| ------------------------------------------------------- | ------ | ---------------------- |
| `b.P is private; write pub before its struct in <file>` | 該 `P` | 該 `struct` 沒有 `pub` |
| `b.P is private; write pub before its enum in <file>`   | 該 `P` | 該 `enum` 沒有 `pub`   |
| `<file> has no type P`                                  | 該 `P` | 沒有這個型別           |
| `<name> is a variant, not a type`                       | 該變體 | 把變體寫成型別         |

在函式中，`<name>{...}` 建立一個值：

| 訊息                                          | 位置             | 時機                               |
| --------------------------------------------- | ---------------- | ---------------------------------- |
| `<name>{...} is always a whole value; ...`    | 該名稱           | 不是一整個值 ¹                     |
| `a constant cannot be or use a struct`        | 該名稱           | 在常數的值中                       |
| `<name> is not a struct`                      | 該名稱           | 該檔案沒有這個名稱的 `struct`      |
| `<name> is a struct, not a function; ...`     | 該名稱           | 之後有 `(`                         |
| `<name> is a struct, not a value`             | 該名稱           | 之後沒有 `{` 也沒有 `(`            |
| `<name> has no field <field>`                 | 該欄位           | 該 `struct` 或其他型別沒有這個欄位 |
| `the field <field> already has a value`       | 該欄位           | 寫了兩次                           |
| `the field <field> comes before <field>`      | 該欄位           | 不是定義的順序                     |
| `the field <field> of <name> has no value`    | 下一個欄位或 `}` | 漏了它                             |
| `only <file> can create a <name>`             | 該名稱           | 屬於其他檔案，且有 private 欄位    |
| `the field <field> of <name> is private; ...` | 該欄位           | 在其他檔案讀取或修改               |

¹ 見[可以建立值的位置](language.zh-TW.md#可以建立值的位置)。list 的項目是一整個值，索引則不是。
由 parser 找到，因此先於這裡的其他錯誤。

欄位逐一檢查，先檢查名稱，再檢查它的值。

變體 `Shape.Rect`，或其他檔案的 `b.Shape.Rect`，在建立值與情況中有以下錯誤：

| 訊息                                                | 位置      | 時機                     |
| --------------------------------------------------- | --------- | ------------------------ |
| `<enum> has no variant <name>`                      | 該變體    | 沒有這個變體             |
| `values of <name>: expected <count>, found <count>` | 該變體    | 值的數量與型別的數量不同 |
| `<name> holds no value; write it without ( )`       | 該變體    | 不帶值的變體之後有 `( )` |
| `<name> has no field <field>`                       | 該欄位    | 變體或它的值之後有 `.`   |
| `<name> is an enum, not a value; ...`               | 該 `enum` | 之後沒有變體             |
| `<name> is an enum, not a function; ...`            | 該 `enum` | 之後有 `(`               |
| `<name> is an enum, not a struct`                   | 該 `enum` | 之後有 `{`               |
| `a constant cannot be or use an enum`               | 該變體    | 在常數的值中             |

以下只用於比對 `enum` 的 `match`：

| 訊息                                          | 位置       | 時機                                       |
| --------------------------------------------- | ---------- | ------------------------------------------ |
| `the match has no case for <name>, ...`       | 該 `match` | 檢查完它的情況之後，列出每個沒有情況的變體 |
| `a case with a '\|' takes no value out; ...`  | 該名稱     | 這種情況的 `( )` 中有名稱                  |
| `<name> is already declared`                  | 該名稱     | 同一種情況中寫了兩次                       |
| `<name> is already a mut variable; give ...`  | 該名稱     | scope 內的某個 `mut` 變數已有這個名稱      |
| `<name> is a function; a case takes only ...` | 該名稱     | 模組的函式出現在變體的位置                 |

## 常數

[常數](language.zh-TW.md#常數)依原始碼順序計算，但用到其他常數的會排在那些常數之後。在常數的值中，由左到右檢查：

| 訊息                                                  | 位置       | 時機                                   |
| ----------------------------------------------------- | ---------- | -------------------------------------- |
| `a constant cannot call a function`                   | 函式的名稱 | 不是轉型的呼叫                         |
| `the constants form a cycle: <name> -> ... -> <name>` | 使用的名稱 | 該常數正在等待這個常數，或就是這個常數 |

`a constant cannot be or use a list` 位於該 `[`。

接著如下檢查它的名稱與型別。最後才計算，程式執行時會引發 exception 的運算，以相同的文字被拒絕，例如 `int overflow` 或
`division by zero`，位於該運算子，或轉型的型別名稱。`and` 與 `or` 只計算程式會執行的那一側，但兩側都會檢查。

`a constant cannot compute with float; ...` 位於該運算子、`str(x)` 的 `str`，或 f-string 裡的該值。

## 型別

這些檢查依讀取原始碼的順序，穿插在名稱的檢查之間。`<type>` 是 `int`、`uint`、`byte`、`rune`、`float`、`bool`、
`str`、`object`、`struct`、`enum`，或它們的 list，例如 `list[int]`；其他檔案的 `struct` 與 `enum` 帶有模組的路徑，
例如 `a/b.P`。還沒有型別的空 list 是 `list[]`：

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
| `the number is too small for int`                      | 該數字      | 連同 `-` 小於最小的 `int`                    |
| `<type> cannot take <type>`                            | 型別的名稱  | 轉換 `str`，或帶有值的型別                   |
| `<type> cannot take float; round it down ...`          | 型別的名稱  | 把 `float` 轉換成整數型別                    |
| `<type> cannot take bool; choose the value with an if` | 型別的名稱  | 把 `bool` 轉換成數字的型別                   |
| `there is no bool(x); compare instead, as in x != 0`   | 該 `bool`   | `bool` 之後有 `(`                            |
| `this function returns nothing`                        | 該 `return` | 它有值，函式卻沒有結果                       |
| `this return has no value`                             | 該 `return` | 函式有結果                                   |
| `match cannot take float; ...`                         | 該 `match`  | 它的值是 `float`                             |
| `match cannot take <type>; ...`                        | 該 `match`  | 它的值是 `struct`、`object` 或 list          |
| `<type> has no items; only a list does`                | 該 `[`      | 索引在其他型別之後                           |
| `a for goes through a list or a str, not <type>`       | 該運算式    | `in` 之後是其他型別                          |
| `the type of [] is not known`                          | 該 `[`      | 沒有東西決定空 list 的型別                   |
| `<type> has no function <name>`                        | 函式的名稱  | 位於變數或它的一部分之後                     |
| `<name> changes only the list of a variable`           | 函式的名稱  | 位於其他值的項目之後                         |
| `the result of <name> is not used`                     | 函式的名稱  | 有結果的呼叫單獨成為述句                     |
| `a &mut parameter takes only a variable, ...`          | 該引數      | 它不是變數，也不是變數的欄位或項目           |
| `<name> is already given to a &mut ...`                | 該引數      | 它之前的引數有同一個變數                     |

- 對 `&mut` 參數而言，同一個變數的兩個部分也是同一個變數，因此 `swap(p.x, p.y)` 與 `swap(n, n)` 一樣被拒絕。
- 有些位置需要特定的型別：條件（也包括 `assert` 的條件），以及 `and`、`or` 與 `not` 的每一側是 `bool`；引數是其參數的型別；指派是其變數的型別；
  寫出型別的宣告是該型別；`return` 是函式結果的型別；索引是 `int`；list 的項目是它之前的項目的型別。
- 各運算子接受的型別見[運算子](language.zh-TW.md#運算子)。`for` 的 `..` 與 `..=` 和運算子一樣被拒絕。旁邊是 `bool` 時，位元運算子的訊息會說出 Zerg 的寫法：
  `&` 是 `'and'`，`|` 是 `'or'`，`~` 是 `'not'`，位移與 `^` 則三者都列出。先檢查有沒有 `bool`，
  再檢查有沒有 `float`（`%` 也是），最後才是兩側的其他問題。
- 數字在型別確定後立刻檢查，因此 `256 + b` 要讀完 `b` 才檢查。對 `int` 而言，
  緊接在數字之前的 `-` 與數字一起檢查，除非數字之後是 `**`。
- 數字從 `1.7976931348623158e308` 起放不進 `float`，十六進位數字則是放不進 `uint` 時。小於 `2.5e-324` 則太小。
- 運算式的位置是略過所有 `(` 之後的第一個 token，因此 `(1) + 2` 位於 `1`。`-` 與 `not` 的型別錯誤位於它的運算元。

一個述句中的檢查順序：

| 對象               | 檢查的順序                                                                            |
| ------------------ | ------------------------------------------------------------------------------------- |
| `and`、`or`        | 每一側，檢查完才讀取下一側                                                            |
| 其他運算子         | 讀完兩側之後，檢查兩側                                                                |
| 呼叫               | 名稱、引數的數量，再由左到右檢查每個引數                                              |
| `&mut` 參數的引數  | 是否為變數，或它的欄位或項目，之後的順序見下方                                        |
| 呼叫 list 的函式   | 變數、每個索引、該 list 是否有這個函式、變數是否為 `mut`，之後與呼叫相同              |
| 轉型               | 引數的數量、引數，再檢查引數的型別                                                    |
| 單獨成為述句的呼叫 | 整個呼叫，再檢查它沒有結果                                                            |
| list               | 每個項目與它的型別，檢查完才讀取下一個                                                |
| list comprehension | `in` 之後的 list、它的型別、名稱、`for` 之前的項目，再檢查條件                        |
| 索引               | 它之前的值、該值是否為 list，再檢查索引                                               |
| 宣告               | 寫出的型別、值、值的型別，再檢查名稱                                                  |
| 指派               | 變數、它是否為 `mut`、每個欄位與索引、值，再檢查型別                                  |
| `return`           | 有沒有值是否與函式有沒有結果相符、值、值的型別，再檢查 `if` 之後的條件                |
| `if`、`for`        | 條件，再檢查區塊                                                                      |
| `assert`           | 條件，再檢查它的型別                                                                  |
| `for x in xs`      | list、它的型別、名稱，再檢查區塊                                                      |
| `for i in a..b`    | 兩端、它們是否為同一種整數型別、名稱，再檢查區塊                                      |
| `match`            | 比對的值，再依序檢查每種情況：能否執行到、它的值、條件與述句，最後檢查是否涵蓋 `enum` |

`&mut` 參數的引數是變數，或它的欄位或項目時，依序檢查：該變數是否為 `mut`、之前的 `&mut` 引數是否有同一個變數、
每個欄位與索引，再檢查型別。其他引數先以運算式檢查，再被拒絕。
