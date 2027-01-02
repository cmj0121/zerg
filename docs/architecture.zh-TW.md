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

`zerg0` 只讀取 `zerg.zg` 用到的語法形式；`zerg.zg` 開始使用新的形式、builtin，或在 C 中意義不同的跳脫字元時，它才隨之增加。
以下在 `GRAMMAR` 中，但 `zerg0` 沒有：

- 寫在同一行的 `{}`、`not not a`、`/`、`**`、一元 `-` 與位元運算子
- 十六進位數字、FLOAT、RUNE 與 BYTE
- 帶有 `as` 或 `pub`、或引入其他資料夾檔案的 `import`，以及有兩個 `.` 的名稱
- [`struct`](language.zh-TW.md#struct) 與 `object{}`，以及 [`enum`](language.zh-TW.md#enum)；
  它讀得懂任何值之後的 `.`，但沒有任何型別有欄位
- 比對的不是一個名稱的 [`match`](language.zh-TW.md#match)，以及帶有 `if` 或範圍的情況
- `str` 以外的 [`print`](language.zh-TW.md#print)、[`assert`](language.zh-TW.md#assert)、
  [範圍](language.zh-TW.md#ab)、[shadow](language.zh-TW.md#shadow)，以及[寫出型別的宣告](language.zh-TW.md#變數的型別)
- [`break` 與 `continue`](language.zh-TW.md#break-與-continue)、[`list`](language.zh-TW.md#list)（讀取原始碼所需的幾種
  `list[byte]` 寫法除外）、[`&mut` 參數](language.zh-TW.md#mut-參數)、[`for x in xs`](language.zh-TW.md#for-x-in-xs)，以及
  [list comprehension](language.zh-TW.md#list-comprehension)

其餘的 [sugar](language.zh-TW.md#sugar) 它都讀得懂，因為 `zerg.zg` 在更容易讀的地方都會使用；它把每一種變成等價的寫法：

| Sugar           | 位置        | 變成                                                        |
| --------------- | ----------- | ----------------------------------------------------------- |
| `return x if c` | `parser.go` | 裡面有這個 `return` 的 `if`                                 |
| `match`、`elif` | `parser.go` | 一個 `if` 在另一個裡面                                      |
| `f"a {x}"`      | `lexer.go`  | `("a " + str(x) + "")` 的 token，其中 `x` 是 `str` 或 `int` |

`lexer.go`、`parser.go` 與 `emit.go` 三個檔案合計最多 920 行。

`zerg0` 不做任何檢查，因此錯誤的程式它也會建置：所有錯誤都由 `zerg` 找出。它只在 C 取決於型別時才求出型別。

### zerg.zg 有錯誤時

錯誤會產生 `cc` 拒絕的 C，或是一個可能當掉、指責正確的一行，或永遠不結束的 `zerg1`。`make build` 會在一分鐘後停止它。

`make build` 的任一步失敗時，`scripts/why.sh` 會以最後一個能建置的 commit 建出 `zerg1`，最多往回 10 個 commit，
並讓它讀取目前的 `src/compiler`。它的訊息出現在最後，接在 `zerg1 of <commit>, the last commit that builds, says:`
之後，應以它為準。

C 的每一行都帶有 `#line`，因此 `cc` 的錯誤也會指出 `src/compiler` 的檔案與行。`make` 會設定 `ZERG_DEBUG_CC`，
因此 `zerg1` 會顯示 [`cc` 的訊息](#c-編譯器失敗時)。

## 第一個 zerg

`zerg` 能做到自身原始碼所需的事，其他的很少。它不建樹，逐一把 `GRAMMAR` 的語法形式轉成 C：token 是原始碼中的一個位置，
因為 `zerg0` 無法讀取由它們組成的 list。它拒絕所有[有錯誤](errors.zh-TW.md)的程式。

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
| `emit.zg`     | 函式、`struct` 與 `enum` 的 C                              |
| `lint.zg`     | `zerg lint`，找出程式的每則[警告](lint.zh-TW.md)           |
| `format.zg`   | `zerg fmt`，把檔案寫成[唯一的風格](format.zh-TW.md)        |
| `desugar.zg`  | `zerg desugar`，把檔案改寫成[沒有 sugar](desugar.zh-TW.md) |
| `zerg.zg`     | `main`：命令列、工作的順序，以及呼叫 C 編譯器              |

`explain/` 放著[拒絕](errors.zh-TW.md#代碼)與[警告](lint.zh-TW.md#代碼)的每個代碼的說明，由 `zerg explain` 印出。

## zerg 如何找到第一個錯誤

`zerg` 讀取每個檔案三次：先是 recognizer，`GRAMMAR` 的每條規則各有一個 `read_` 函式；接著是檢查；最後是 C 產生器。
token 在規則需要時才做 lex，因此壞 token 只在被讀到時才會被拒絕。檢查與 C 產生器以同樣的 `read_` 函式找出述句、區塊或
運算式在哪裡結束，所以語法錯誤只會來自 recognizer。C 產生器不拒絕任何程式。

- 每個 `src` 都以模組的路徑與 `:` 開頭，例如 `a/b:`；主檔案只有 `:`。因此只憑一個位置，訊息就知道是哪個檔案。
- 原始碼先讀成 `list[byte]`，是 UTF-8 時轉成 `str`。不是時，每個錯誤的位元組換成控制字元 SUB（26），因此所有位置都不變。
  原本的位元組寫在最後一個換行之後，例如 `:12=255:`，而且只記錄第一個有錯誤的行：沒有訊息會提到更後面的行。
  因此以換行結尾的 `src` 就是 UTF-8，而且沒有紀錄。
- `source.read` 最先把每個 `\r\n` 換成 `\n`，因此兩種換行的檔案得到相同的 `src` 與相同的 C。
- `( )` 或 `[ ]` 內的換行不結束述句，而只憑一個位置無法知道它是否在其中。因此 `source.read` 把這種換行換成 `\r`：
  lexer 把它當成空格略過，但它仍算一行。沒有 token 含有 `\r`，所以原始碼自己的第一個後面不是 `\n` 的 `\r` 會記錄成 `:12=13:`，並被拒絕。
  括號沒有關閉時，它之後的換行保持不變，並記錄成 `:open=12:`：parser 會停在第一個換行。
- `load` 讓每個檔案各出現一次，全部放在一個 `str` 中，每個都寫在自己的大小之後，並排在它引入的檔案之後。
  `loading` 是正在等待 `src` 的檔案，循環由此找出。
- `number`、`signed` 與 `whole` 是還沒有型別的運算式的型別，說明它能成為什麼：任何數字型別、只有 `int` 或 `float`，
  或只有整數。`settle` 讓它取得旁邊的型別，或是 `int`，並檢查每個數字。
  `list[number]` 是由它們組成的 list，`list[]` 是沒有項目的 list，`settle` 也會讓它們取得型別。C 產生器在 C 取決於型別的地方留下空格，
  由 `typed` 填入。
- `expr_type` 從原始碼求出型別，不保存任何東西。C 產生器不詢問它：產生器寫出的每一步都帶著型別，
  因此沒有運算式會求兩次型別。
- token 每次被讀到時都重新做 lex，因此 lexer 與 `read_` 函式先看它的第一個位元組。只有一個值、沒有運算子的運算式
  會略過每一層運算子，否則每一層都會再讀它一次。
- 整數以十進位數字計算，因為 `zerg.zg` 只有 `int`，放不下每個 `uint`。

### 已宣告的名稱

它們是一個 `str`，每一項在兩個 `:` 之間，並在 `=` 之後帶有型別：

| 項目                            | 意義                                                              |
| ------------------------------- | ----------------------------------------------------------------- |
| `f:=int(str,)`                  | `fn f(a: str) -> int`                                             |
| `g:=(str mut,)`                 | `fn g(a: &mut str)`                                               |
| `a:=str`、`a:=str mut`          | 變數，以及可以改變的變數，`&mut` 參數也是                         |
| `return:=int`                   | 在變數之中，是所在函式的結果                                      |
| `for:=57 <C>`                   | 在變數之中，是位於 57 的迴圈，以及釋放迴圈外變數的 C              |
| `import b:=a/b`                 | 這個檔案的模組 `b`                                                |
| `a/b.f:=int(str,)`              | `a/b.zg` 的 `pub` 函式                                            |
| `module a.b:=a/b`               | `a/mod.zg` 公開的模組 `b`                                         |
| `@io.f:=int(str,)`              | 標準函式庫的函式，因此 `io` 與 `pkg:io` 不會混淆                  |
| `at C:=12`                      | 這個檔案的常數，名稱位於 12                                       |
| `const C:=int 9`                | 它的值，由 `work_out` 加入；`const a/b.C:=int 9` 則屬於 `a/b.zg`  |
| `private a/b.g`                 | 沒有 `pub` 的；也有 `private module a.c` 與 `private const a/b.D` |
| `struct a/b.P:=size int 4 pub,` | `struct` 的欄位，各自帶有型別、行號，以及是否為 `pub`             |
| `enum a/b.S:=Empty,Rect,`       | `enum` 的變體                                                     |
| `a/b.S.Rect:=a/b.S(int,int,)5`  | 一種變體，如同回傳該 `enum` 的函式                                |
| `type a/b.P:=3`                 | `struct` 或 `enum` 的行號                                         |
| `boxed a/b.S:=`                 | 包含自己的 `enum`，不只透過 list                                  |

- 型別是 `int` 等、`object`，或 `struct` 與 `enum`：它的模組的路徑、一個 `.` 與它的名稱，例如 `a/b.P`，在主檔案中則是 `.P`。
  因此兩個檔案中同名的型別是兩種型別，也不會與其他型別混淆。訊息顯示同一個檔案的型別時不含路徑。
- 每個檔案都知道在它之前的檔案的所有 `struct` 與 `enum`，包括沒有 `pub` 的：函式可能會給出它的值。
- Zerg 的名稱不含 `:`、`=`、空格、`/`、`.` 或 `@`，也不會是關鍵字，因此不會把一項誤認為另一項。
- 最新的變數排在最前面，因此找到的一定是它。區塊以值的形式取得外層的變數，所以它自己的變數會隨它結束。
- 查一個名稱時先查變數，是變數就不讀函式：沒有變數與函式、常數、`struct`、`enum` 或模組同名。正確的呼叫只找一次
  它的函式那一項，並從那裡讀出參數與結果；C 產生器也是。
- 除了 builtin，每個名稱也帶有宣告它的行號，例如 `a:=int mut @57 3` 的 3，供拒絕的 `why` 使用。變數的行號之前是名稱的
  位置，這裡是 57：下一個變數的行號從那裡接著數，定義的行號則從前一個定義接著數，所以不會從檔案開頭數起。
- 常數的值是十進位整數、原始碼中的 `float`、`true` 或 `false`，或 `str` 在 C 中的文字，其中的 `:` 一律寫成跳脫字元。

## 兩者寫出的 C

`zerg` 的 C，以及 `zerg0` 為 `zerg.zg` 寫出的 C，都遵循 [C 契約](c-contract.zh-TW.md)。

- 在 `zerg` 的 C 中，程式的每個檔案都有[自己的 C 檔](#每個檔案各有一個目的檔)；`zerg0` 則把整個程式寫成一個 C 檔。
  每個 C 檔都 include `zerg.h`。
- [每個名稱](c-contract.zh-TW.md#名稱)都列在契約中。函式的名稱只取決於
  它的模組：`a/b` 的 `f` 是 `m1a1b_f`，`a/mod.zg` 的是 `m1a_f`，`io` 的是 `std2io_f`，在 `zerg0` 的 C 中則是 `m2io_f`。
  路徑的每一段都不以數字開頭，因此兩個函式不會得到同一個名稱。
- shadow 其他變數的變數是 `v57_v`，數字是它的名稱的位移：兩者可能同時存在於 C 的一個區塊。
- [`&mut` 參數](language.zh-TW.md#mut-參數)是指向呼叫者變數的指標 `*v_a`，每次使用都是 `(*v_a)`。所有引數的步驟都完成後，
  呼叫才取得位址：欄位或項目的位址與指派的找法相同，所在的 list 只有一個 owner。值屬於呼叫者，因此函式不釋放它；
  指派則會釋放舊的值，與變數相同。
- 常數在 C 中沒有名稱：每個使用處都是帶著它的值的一步。
- 運算式的每一步都放進自己的 C 變數，並帶有型別，因為 C 不規定引數的求值順序。在 `zerg` 中，變數以 token 的位移命名，
  因此不需要計數器。
- `and` 與 `or` 變成 `if`，所以右側只在需要時才執行。
- `struct` 是 C 的 struct，由變數完整存放，因此 C 會複製它。每個 `struct` 有四個函式：`keep_` 為其中的每個 `str` 增加
  一個擁有者，`drop_` 減少一個，`text_` 給出它的 `str(x)`，`same_` 判斷兩個值是否相等。`same_` 與 `zg_same` 一樣接手兩邊的值，
  因此遇到不同的欄位之後，仍會比較其餘的欄位。[它們的 list](#list-的項目)所需的 C 會呼叫這些函式。
- `enum` 也是 C 的 struct，並有同樣的四個函式。`v_case` 是變體的位置，`v_held` 是 union，每種帶值的變體在其中有一個 struct。
  情況取出的值是一個變數，並且是另一個擁有者。
- [包含自己](language.zh-TW.md#包含自己的型別)的 `enum` 無法由變數完整存放。它的 `type_` 是指向 `box_` 的指標，
  `box_` 以 `zg_box` 開頭，並和 `str` 一樣帶有擁有者計數。它的內容永遠不變，因此 `keep_` 只增加一個擁有者。
  型別的每個循環都經過這種 `enum`，或經過本來就是指標的 list，因此 `struct` 與其他 `enum` 由變數完整存放。
- `elif` 變成 `else` 區塊，裡面有一個 `if`，與巢狀寫法的結構相同：條件的每一步在這個 `if` 之前，因此只在前面的條件
  都不成立時才執行。C 的 `else if` 沒有放這些步驟的地方。
- `match` 變成只執行一次的 `for (;;)`，其中每種情況是一個以 `break` 結尾的 `if`，因此情況再多，C 也不會更深。
  比對的值是迴圈之前的一步，它的 `str` 在情況的述句之前釋放。
- `break` 與 `continue` 變成 `goto`，因為 C 的 `break` 只會離開 `match` 的 `for (;;)`。它們會先釋放迴圈內的變數。
  沒有 `goto` 會跳到的標籤不會寫出。
- `for x in xs` 的 list 是迴圈之前的一步，迴圈再依序取出每個位置的項目。這一步是 list 的一個擁有者，因此在迴圈中改變
  `xs`，會先複製出[自己的 list](#值的擁有者)；沒有改變就不複製。迴圈之後，以及其中的 `return` 之前，釋放這個 list。
- `for c in s` 同樣把 `str` 當作迴圈之前的一步。`zg_next_rune` 讀取某個 byte 位置上的字元，再把位置移到它之後，
  因此迴圈的時間與 `s` 的長度成正比。
- `for i in a..b` 把兩端當作迴圈之前的步驟，並用一個 C 變數計數，程式中沒有名稱會與它相同。`..=` 還有第二個變數記錄是否還有
  下一輪，因此不會數到最大值之後。
- list comprehension 是同樣的迴圈，但屬於運算式的一步。它加到一個新的 list，這個 list 的步驟在迴圈之前。檢查時先讀
  `in` 之後的 list，再讀項目，因為項目需要該名稱的型別。
- list 的每個項目是一步，list 本身再一步，並接手所有的項目。改變項目時，路徑上的每個索引各向 `zg_change` 取得一次位置，再存入新的值。
  `append`、`insert`、`pop` 與 `remove` 是呼叫 runtime，並給它 list 的位置與項目的位置。
- `list[byte]` 的 `str(x)` 是 `zg_bytes_to_str`。其他 list 的文字是項目型別的
  [`text_list_`](#list-的項目)，在另一個值裡面的 `list[byte]` 也是。
- `_ := v` 是 `v` 的那一步，之後立刻釋放它。`_` 只接受值，永遠不會給出值：它是關鍵字，
  因此[不宣告任何東西](language.zh-TW.md#不需要的值)，也不會出現在已宣告的名稱之中。
- `print` 是以 `str(x)` 那一步呼叫 `zg_print`。
- `assert` 的條件為 false 時呼叫 `zg_fail_assert`，訊息由 `zerg` 寫成 literal。條件是比較時，每一邊是多一個
  owner 的一步，因此它的文字可以接進訊息；條件成立時再釋放這些步。
- C 的 `main` 依序呼叫 `zg_start`、程式的 `main` 與 `zg_end`。

## runtime

`src/runtime` 包含 `str`、`list`、有檢查的整數型別、`float`、它們的轉型與 builtin。它會編譯進每個執行檔。

- `str` 是 UTF-8。只有來自程式外部的位元組、`slice` 與 `list[byte]` 需要檢查，而且 `slice` 只看兩端：
  其他動作都是從既有的 `str` 產生新的 `str`。
- 不論 `T` 是什麼，list 在 C 中都是同一個型別。它指向一個 `zg_items`，其中有項目的大小，以及如何保留與釋放項目。
  runtime 自己沒有任何 `zg_items`：它們在[程式的 C](#list-的項目) 中。
- runtime 只用整數找出 `float` 的各位數字，也不呼叫 `pow`，因此每個系統的結果都相同。

### 值的擁有者

語言規定[值何時複製、何時釋放](language.zh-TW.md#值的複製)。為了少複製，複本共用它們帶有的內容，並計算內容的擁有者：

- `str` 帶有擁有者計數，字面值永遠不會被釋放。所有權只有一條規則：產生 `str` 的每一步擁有它，使用它的那一步則接手它。
  變數在取得另一個值時、所在區塊結束時，以及離開該區塊的 `return`、`break` 或
  `continue` 之前釋放它的 `str`。`struct` 與 `enum` 中的每個 `str` 與每個 list
  也遵循同一條規則。
- `len(s)` 與 `byte_at(s, i)` 只是讀取，因此 `str` 是變數或變數的欄位時，`zerg` 不增加擁有者，而是呼叫不接手任何值的
  `zg_len` 與 `zg_byte_at`。另一個參數把 `s` 或包含它的 `struct` 交給 `&mut` 參數時，例如 `byte_at(s, f(s))`，
  仍遵循上面的規則，因為要讀的是改變之前的 `str`。其他的 `str`，例如 list 的項目或函式的結果，也遵循這條規則。
- list 也有擁有者計數，並遵循同一條規則，因此複製只是多一個擁有者。還有其他擁有者時，改變之前會先複製出自己的 list，
  因此改變不會出現在其他複製裡。list 放滿時，空間加倍。
- 包含自己的 `enum`，它的 `box_` 也有計數。`box_` 的內容永遠不變，因此從不複製。
- Runtime exception 會呼叫 `exit`，不會減少任何擁有者，記憶體由系統收回。
- list 與 `box_` 都以 `zg_box` 開頭。它的最後一個擁有者離開時，它會放進等待釋放的串列，由 `zg_drop_box`
  [逐一清空](#box-的釋放)。
  裡面的 list 與 `box_` 也在同一個串列中等待，因此再深的值也不會讓呼叫更深。

### 以 Zerg 寫成的 runtime

`zerg.c` 是 C。數字的每個運算子與數字之間的每個轉換都以 Zerg 寫成，`str` 的建立、保留、釋放、串接、`slice` 與搜尋也是，
包含自己的 `enum` 的建立、保留與釋放也是。每個程式都與這些檔案一起建置，如同在自己的檔案之後多幾個檔案：

| 檔案          | 作用                              | 它的函式                                   | 由誰編譯          |
| ------------- | --------------------------------- | ------------------------------------------ | ----------------- |
| `int.zg`      | `+`、`-`、`*`、`//`、`%` 與 `**`  | `zg_add` 到 `zg_mod`、`zg_pow` 與 `zg_neg` | `zerg0` 與 `zerg` |
| `bits.zg`     | `&`、`\|`、`^`、`~`、`<<` 與 `>>` | `zg_and` 到 `zg_shr`                       | 只有 `zerg`       |
| `unsigned.zg` | 以上用於 `uint`、`byte` 與 `rune` | `zg_add_unsigned` 到 `zg_shr_unsigned`     | 只有 `zerg`       |
| `float.zg`    | `float` 的運算子                  | `zg_add_float` 到 `zg_neg_float`           | 只有 `zerg`       |
| `str.zg`      | `str`，從取得記憶體到釋放         | `zg_new_str` 到 `zg_find`、`f_slice`       | `zerg0` 與 `zerg` |
| `box.zg`      | `zg_box`，以及等待釋放的每一個    | `zg_box_of`、`zg_keep_box`、`zg_drop_box`  | `zerg0` 與 `zerg` |

- 名稱以 `zg_` 開頭的函式，以及以 `f_` 開頭的 builtin，在 C 中名稱相同，由 `zerg.h` 宣告。
  這些檔案看不到程式的任何東西，程式也不能引入它們。
- 這些檔案中的運算子會呼叫它所在的函式，因此改為呼叫 primitive。primitive 列在 `scope.zg` 的 `RUNTIME`，
  所以只有[函式庫](#函式庫)與 runtime 可以呼叫：

| Primitive                                              | 作用                              | 在 `zerg` 的 C 中    |
| ------------------------------------------------------ | --------------------------------- | -------------------- |
| `zg_unchecked_add`、`_sub`、`_mul`、`_div` 與 `_mod`   | C 的 `+`、`-`、`*`、`/` 與 `%`    | 該運算子             |
| `zg_unchecked_and`、`_or`、`_xor`、`_shl` 與 `_shr`    | C 的 `&`、`\|`、`^`、`<<` 與 `>>` | 該運算子             |
| `zg_unchecked_add_uint` 到 `zg_unchecked_shr_uint`     | `uint` 的相同運算                 | 該運算子             |
| `zg_unchecked_add_float`、`_sub`、`_mul` 與 `_div`     | `float` 的 `+`、`-`、`*` 與 `/`   | 該運算子             |
| `zg_unchecked_neg_float(x)`                            | `-x`                              | `-`                  |
| `zg_unchecked_int_to_float` 到 `_float_to_int`         | [轉換數字](#float)                | cast                 |
| `zg_raise(why, values, at)`                            | 以[該錯誤](#錯誤的位置)結束程式   | `zerg.c` 的函式      |
| `zg_raise_error(why)`                                  | 以沒有位置的錯誤結束程式          | `zerg.c` 的函式      |
| `zg_offset(a, n)`                                      | `a` 之後 `n` 個位元組的位址       | `+`                  |
| `zg_load_int`、`_address` 與 `_byte`，參數為 `(a)`     | 位址 `a` 的值                     | `*`                  |
| `zg_store_int`、`_address` 與 `_byte`，參數為 `(a, v)` | 把 `v` 寫入該處                   | `*` 與 `=`           |
| `zg_same_bytes(a, b, n)`                               | 兩處的 `n` 個位元組是否相同       | `zerg.c` 的 `memcmp` |
| `zg_find_byte(a, c, from, to)`                         | `c` 在 `a` 之後的何處，或 -1      | `zerg.c` 的 `memchr` |
| `zg_copy_bytes(to, from, n)`                           | 複製 `n` 個位元組                 | `zerg.c` 的 `memcpy` |
| `zg_allocate(n)`                                       | `n` 個新的位元組的位址            | `zerg.c` 的 `malloc` |
| `zg_free(a)`                                           | 歸還 `a` 處的記憶體               | `zerg.c` 的 `free`   |
| `zg_state()`                                           | [狀態](#runtime-的狀態)的位址     | `&zg_globals`        |
| `zg_empty_box(a)`                                      | 釋放 `a` 處的 box 帶有的值        | `zerg.c` 的函式      |

- 結果不是 `int` 時，C 的運算子沒有定義，因此這些檔案會先檢查。兩個 `uint` 的結果則會捨去超過 64 位元的部分。
  位移量一律是 `int`，`uint` 也是。
- `unsigned.zg` 把 `byte` 與 `rune` 當成 `uint` 計算。它的函式先接受該型別的最大值，訊息也由它得知是哪個型別。
  整數型別之間的轉換也在這裡。
- `zerg` 不要求 `cc` 最佳化，因此它為這些檔案寫出的 C 中，primitive、比較、`and`、`or` 與 `not`
  由常數與沒有擁有者的變數算出的值，以及對 `zg_` 函式的呼叫，都寫成一個運算式，而不是[每步一個變數](#兩者寫出的-c)。
  這樣運算子就和以 C 寫成的一樣快。這些檔案的運算式不能改變它自己也讀取的變數或記憶體。
- `zerg0` 把 `src/bootstrap/primitive.h` 放進它的 C。`int.zg`、`str.zg` 與 `box.zg` 的 primitive 中，在 `zerg` 的 C
  裡是運算式的，在這裡都是函式。`make primitives` 證明兩個 compiler 給它們相同的意義。
- `src/compiler` 沒有位元的運算子，也不計算 `uint` 與 `float`，因此 `zerg0` 不需要 `bits.zg`、`unsigned.zg` 與
  `float.zg`，也不需要它們的 primitive。
- `zerg.c` 會呼叫 `str.zg` 與 `box.zg`，因此必須與這些檔案的 C 一起才能 link。`zerg` 把它們放在每個程式的 C 之後。
  程式交給 builtin `cc` 的 C 也必須包含它們。

### float

`float.zg` 有 `float` 的運算子，以及整數轉成 `float` 的轉換：

```zerg
product := zg_unchecked_mul_float(a, b)
return zg_unchecked_add_float(product, c)
```

- **一個運算，捨入一次。** 有些 compiler 會把 C 的同一個運算式中的 `*` 與 `+` 合成一個運算，只捨入一次而得到不同的結果。
  因此在 `zerg` 的 C 中，一個 `float` 運算子交給另一個的值一定先放進一個 C 的變數，
  即使 runtime 的檔案把兩者寫在同一行。比較不會捨入，因此可以留在運算式中。
- 轉換的 primitive 是 `zg_unchecked_int_to_float`、`_uint_to_float`、`_int_to_uint`、`_uint_to_int` 與 `_float_to_int`。
  前兩個給出最接近的 `float`。
- 值不是 `int` 時，C 沒有定義 `_float_to_int` 的結果，因此程式碼會先檢查。從 `-2 ** 63` 到 `2 ** 63`，不包含後者，
  才是 `int`。兩個界限都是 `float`，因此檢查是精確的。
- 與 NaN 的比較除了 `!=` 以外都是 `false`。因此 `x < LEAST or x >= LIMIT` 找不出 NaN，程式碼還要再問 `x != x`。

### runtime 的記憶體

以 Zerg 寫成的 runtime 以型別 `address` 讀寫記憶體，沒有第二種方式：

```zerg
length := zg_load_int(zg_offset(s, LENGTH))
```

- `address` 在 C 中是 `void *`。它沒有擁有者，因此不會自動保留或釋放該處的內容，`str.zg` 自己呼叫它的
  `zg_keep` 與 `zg_drop`。
  只有[函式庫](#函式庫)與 runtime 有這個型別，它沒有 `str(a)`，也沒有 list。
- 參數是 `str` 時，compiler 會釋放它，因此構成 `str` 的函式接受的是它的位址。`zerg.h` 把該參數宣告為 `void *`，
  呼叫時直接傳入 `zg_str *`。
- 記憶體中的 `int` 有 8 個位元組。`zg_load_byte` 回傳 0 到 255 的 `int`，`zg_store_byte` 也接受這樣的值。
- 記憶體中的位址在 C 中是 `const char *`，與 `zg_str` 的 `data` 相同，因為 C 只能以寫入時的型別讀取一個值。
- 沒有記憶體時，`zg_allocate` 自己以 `out of memory` 結束程式，因此它給出的一定是位址。訊息是字面值，不需要記憶體。
- `zg_find` 為 `strings.find` 搜尋 `str`。`zg_find_byte` 給出 `part` 可能開始的下一個位置，`zg_same_bytes`
  再比較那裡的位元組。兩者只在位元組很多時才快，因此 `zg_find` 先自己看下一個位元組，以及 `part` 結束處的位元組。
- `zg_find_byte` 從位移 `from` 找到 `to` 之前。它給出的也是位移，因此沒有位址代表不存在的位元組。
- 最後一個擁有者離開時，`zg_drop` 釋放 `str`。`zg_new_str` 讓沒有釋放的值多一個，釋放時再減一個。以 `-DZG_COUNT`
  建置的程式，例如測試，結束時還有沒釋放的值就以 exit code 4 結束。
- 沒有東西會檢查位址，因此程式碼要先檢查索引。這些檔案使用的 `zg_str`、`zg_text` 與
  `zg_box` 各部分的位置，由 `zerg.c` 在編譯時證明。

### runtime 的狀態

Zerg 沒有可以修改的全域變數，因此 runtime 在兩次呼叫之間要記住的內容也放在記憶體中：

```zerg
released := zg_load_int(zg_offset(zg_state(), LIVE)) == 0
```

- `zg_state()` 是 `zg_globals` 的位址，它是程式中唯一的 `zg_states`。`zerg.h` 的這個 `struct` 為每件要記住的事準備一個部分：
  `live` 是沒有釋放的值的數量，`waiting` 與 `waits` 用於 [box 的釋放](#box-的釋放)。
- 新的部分加在 `zg_states` 的最後。程式碼以常數與 `zg_offset` 找到它，與 `zg_str` 的各部分相同，
  並由 `zerg.c` 證明它的位置。

### box 的釋放

`box.zg` 計算 `zg_box` 的擁有者，並在最後一個離開時釋放它。值再深，呼叫也不會更深：

```zerg
for zg_load_int(zg_offset(zg_state(), WAITS)) > 0 {
    first := zg_load_address(zg_offset(zg_state(), WAITING))
    zg_store_address(zg_offset(zg_state(), WAITING), zg_load_address(zg_offset(first, NEXT)))
    zg_empty_box(first)
    zg_free(first)
    # 接著 live 與 waits 各減 1
}
```

- 狀態的 `waiting` 是第一個等待釋放的 box，`zg_box` 的 `next` 是它的下一個，`waits` 是等待的數量。
  沒有擁有者的 box 放在最前面。
- `zg_empty_box(a)` 呼叫該 box 的 `empty`：`enum` 的 `empty_`，或釋放 list 項目的函式。它會放掉裡面的 box，
  這些 box 此時只是等待，由上面已經在執行的迴圈處理。
- box 清空並歸還記憶體之後，才從 `waits` 減去。因此 `zg_drop_box` 看到 `waits` 大於 0，就知道迴圈正在執行；
  只有看到 0 的那一次才開始迴圈。
- `zg_box_of(from, size)` 複製整個 `box_`，其中的 `zg_box` 已由產生的 C 填好：一個擁有者、沒有下一個，以及它的 `empty_`。
  C 不能把函式轉成 `address`，因此沒有函式會經過 Zerg。

### list 的項目

runtime 只搬動項目的位元組，從不知道項目是什麼型別。取決於型別的部分由 `zerg` 寫出，內建型別也與 `struct` 相同：

| 在 C 中         | 代表                                                                        |
| --------------- | --------------------------------------------------------------------------- |
| `items_<t>`     | list 的 `zg_items`：項目的大小，以及它的 `item_keep_<t>` 與 `item_drop_<t>` |
| `same_list_<t>` | 兩個 list 的 `==`，到第一個不同的項目為止                                   |
| `text_list_<t>` | list 的文字                                                                 |

- `<t>` 是項目的型別：`int`、`f_Point`，`list[list[int]]` 則是 `list_int`。每種 list 的保留與釋放都相同，因此 list 的
  list 使用 `items_list`。沒有擁有者的內建型別，沒有 `item_keep_` 與 `item_drop_`。
- 每個 C 檔只有它的函式用到的那些，而且都是 `static`，因此從不比較的 list 不會帶來 `==`。`zerg build -c` 的單一檔案中，
  每個只出現一次。
- 產生 C 的部分在這些名稱之前都寫一個 tab。函式的 C 中沒有其他的 tab，因為字面值把它寫成 `\t`。因此 `list_names`
  能找到檔案用到的名稱，再找到這些名稱自己的 C 所用到的。
- `text_list_<t>` 以 `str.zg` 的 `zg_add_text` 把每段文字加到 `zg_text`，空間滿了就加倍，因此時間只與長度成正比；
  最後由 `zg_end_text` 產生 `str`。
- `zg_read_bytes` 在 runtime 中建立 `list[byte]`，因此兩個 compiler 都先給它 `&items_byte`。這是 `zerg0` 唯一的
  `items_`，寫在 `primitive.h`。

### 錯誤的位置

會引發例外的運算[顯示它的位置](language.zh-TW.md#runtime-exception)。位置是它的最後一個參數 `at`，沒有第二種傳遞方式：

```c
int64_t t12 = zg_add(t8, t14, "main.zg:4:9\000a + b");
```

- `at` 是一個 C 的 literal：位置、一個 0 位元組，以及該處的程式碼。它由 `zerg` 寫好，因此沒有出錯的運算只多傳一個
  pointer，出錯時才組出訊息。
- 在 C 中它是 `const char *at`，交給 `zerg.c` 的 `raise_at`；在 Zerg 中它是 `at: place`，交給 `zg_raise`。只有[函式庫](#函式庫)
  與 runtime 有 `place` 這個型別，而且只能把它傳下去。
- 永遠不會引發例外的運算沒有它：`&`、`|`、`^`、`~`、`/`，以及 `float` 的 `+`、`-`、`*` 與 `**`。
- `why` 是原因，`values` 是當時的值；沒有值可以顯示時是空的 `str`。
- `emit.zg` 的 `place_text` 產生這個 literal。它從上一個述句開始數行，並縮短太長的程式碼，因此很長的一串運算子不會讓 C
  以平方成長。
- 位置是 C 的一部分，因此檔案多一行時，在它之後的運算子會重新編譯。
- `zerg0` 只寫行號與運算子，例如 `"zerg.zg:4\000+"`，因為只有 `zerg1` 會顯示它。

## 函式庫

`src/std` 是[標準函式庫](language.zh-TW.md#標準函式庫)，和其他模組一樣編譯進程式。

- 它的檔案可以呼叫其他檔案不能呼叫的 runtime 函式，名稱與在 C 中相同。在一般程式中，`zg_read_file` 沒有宣告。
  以 Zerg 寫成的 runtime 也會呼叫的列在 `scope.zg` 的 `RUNTIME`，其他的，例如 `zg_read_file`，列在 `LIBRARY`。
  因此 runtime 的檔案可以定義 `LIBRARY` 中的函式，例如 `str.zg` 定義 `zg_find`。
- 新增這種函式時，要加入 `zerg.c` 或以 Zerg 寫成的 runtime 檔案，`zerg.h`、`LIBRARY` 或 `RUNTIME`，
  以及 `scripts/contract` 認得的名稱；
  `int.zg`、`str.zg` 或 `box.zg` 呼叫它，或它所在的模組由 `zerg.zg` 引入時（例如 `io`），也要加入 `zerg0` 的 builtin。
- `src/compiler` 只用 `strings.find` 搜尋 `str`，透過 `bytes.after_part`、`bytes.replace` 與 `bytes.up_to`。
  所有名稱是同一個 `str`，因此這個搜尋與 lexer 占了 `zerg` 大部分的時間。
- 新的型別要加入 `scope.zg` 的 `TYPES`；`make print` 遇到它沒有準備值的型別就會失敗。

## 呼叫 C 編譯器

兩者都呼叫在 `PATH` 中找到的 `cc`。命令列是 `zerg [build] <file.zg> -o <out>`；`zerg0 -v` 會記錄每個步驟。
檔案之前的 `--no-cache`（也可放在 `run` 與 `test` 之後）讓建置不使用[快取](#快取)。
`zerg build --lint <file.zg> -o <out>` 只建出[沒有警告](lint.zh-TW.md#zerg-build---lint)的程式。
`zerg build -c <file.zg> -o <out.c>` 不呼叫 `cc`，只把[整個程式寫成一個 C 檔案](#zerg-build--c)。
`zerg run <file.zg> [<argument>...]` 只為這一次執行建出程式，並[執行它](#zerg-run)。
`zerg test [<file.zg>]` 建出並執行[測試](#zerg-test)。
`zerg explain <code>` 不呼叫 `cc`，只從 `../lib/zerg/explain`，再找 `../src/compiler/explain`，印出代碼的[說明](errors.zh-TW.md#代碼)。
`zerg lint <file.zg>` 不建出任何東西，只顯示程式的每則[警告](lint.zh-TW.md)。
`zerg fmt [--check] <file.zg>...` 不建出任何東西，只[排版](format.zh-TW.md)這些檔案；加上 `--check` 時，
只列出它會修改的檔案。
`zerg desugar <file.zg>...` 不建出任何東西，只把這些檔案改寫成[沒有 sugar](desugar.zh-TW.md)。

| 尋找的東西 | `zerg`                               | `zerg0`                    |
| ---------- | ------------------------------------ | -------------------------- |
| runtime    | `../lib/zerg`，再找 `../src/runtime` | 目前資料夾的 `src/runtime` |
| 標準函式庫 | `../lib/zerg/std`，再找 `../src/std` | 目前資料夾的 `src/std`     |

`zerg` 從自己的資料夾（解開連結之後）找起，因此可以在任何資料夾執行。它不記住任何路徑，因此每次建出的 `zerg` 都相同；
它也絕不在目前資料夾尋找，因為任何人都可能在那裡放一份 runtime。POSIX 無法得知執行中的是哪個程式，所以 builtin
`program_folder` 依照啟動 `zerg` 時所用的名稱，沒有 `/` 的名稱則在 `PATH` 中尋找。

找不到 runtime 時，`zerg` 不呼叫 `cc`。沒有標準函式庫時，它只拒絕引入標準函式庫的程式，訊息是
`no standard library: ...`。`make install PREFIX=<folder>` 把 `zerg` 與這兩者安裝到 `~/.local` 以外的地方。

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

### 每個檔案各有一個目的檔

`zerg main.zg -o main` 把程式的每個 `.zg`（包括標準函式庫的檔案）編譯成各自的目的檔，最後是
[runtime](#以-zerg-寫成的-runtime) 的檔案，再與 `zerg.c` 一起 link。

- 每個檔案的 C 以排在它之前的檔案所提供的內容開頭：它們的型別，以及 `pub` 函式的 signature。因此函式內部的變更
  只會改變自己檔案的 C。
- 不是 `pub` 的型別也在其中，因為函式可能給出這種型別的值。常數在使用處就是它的值，因此沒有 signature。
- [測試檔](#zerg-test)的 C 還有其模組中不是 `pub` 的 signature。
- C 的 `main` 在程式的最後一個檔案中，也就是主檔案或測試檔。
- builtin `cc` 與 `run_c` 以一個 `str` 接收所有 C 檔，兩個之間以一個零位元組分隔。`cc` 為每個 C 檔執行一次，
  最後再執行一次來 link。第一個失敗的 `cc` 就是最後執行的一個。
- 目的檔放在 `out` 旁的資料夾中，建置結束時一併刪除。

### 快取

`zerg` 保留每個 `.zg` 的目的檔，因此下一次建置只為 C 有改變的檔案執行 `cc`，再執行一次來 link。它仍然讀取並檢查每個
檔案，因此錯誤絕不會在快取中。`zerg run` 與 `zerg test` 也使用快取。

檔案放在 `~/.cache/zerg/<資料夾名稱>-<路徑的 hash>/`，資料夾是主檔案所在的資料夾，`zerg test` 則是目前資料夾。
每一項是兩個檔案：

| 檔案       | 內容                                                |
| ---------- | --------------------------------------------------- |
| `<hash>.c` | 一行記錄環境的 hash 與 `.o` 的 hash，接著是完整的 C |
| `<hash>.o` | 目的檔                                              |

- 只有 C 逐位元組相同時才使用快取。檔案的 C 包含它自己的程式與排在它之前的檔案的 signature，因此 `pub` 函式的 signature
  改變時，這些檔案都會重新編譯。`int.zg`、`bits.zg`、`unsigned.zg`、`float.zg`、`str.zg` 或 `box.zg`
  改變時，只有它自己會重新編譯。
- 環境是 `zerg` 本身、`zerg.h`、flag、`cc` 的路徑、大小、時間與 `--version`，以及會改變 `cc` 輸出的環境變數，
  例如 `CPATH`。
- 損壞的項目不會被使用，`cc` 會重新寫出它。檔案先以另一個名稱寫入，建置也會先複製要使用的檔案，因此同時執行的兩個建置
  不會互相影響。
- 無法讀取或寫入的快取不改變任何結果：`cc` 照常執行，`zerg` 也不會顯示訊息。
- `~/.cache/zerg` 之下所有檔案合計最多 256 MiB。新檔案會使它超過時，先刪除最久沒有被使用的檔案，直到空出四分之一。
  同時執行的建置可能暫時超過，直到最後一個結束。
- `--no-cache` 完全不讀寫快取；`ZERG_DEBUG_CC` 不是空的時候也一樣，否則會漏掉 `cc` 的訊息。`make` 會設定它，
  因此儲存庫的檢查不會動到使用者的快取。

這由 builtin `cc` 與 `run_c` 完成，條件是 `code` 以一個零位元組、程式的資料夾與另一個零位元組開頭。其他的 `code` 都不使用
快取，因此呼叫 `cc` 的程式沒有快取。

### zerg build -c

`zerg build -c main.zg -o main.c` 寫出一個 C 檔案，不再需要 Zerg 的任何東西。在任何有 C compiler 的機器上，
`cc -std=c17 main.c -o main` 都能建出與 `zerg main.zg -o main` 相同的程式。

- 檔案的內容是 `zerg.c`（其中的 `#include` 換成 `zerg.h` 的內容），接著是程式的 C。runtime 在前，
  因為由它告訴系統的 header 需要哪些名稱。
- 程式的檔案一個接著一個，每個都在它引入的檔案之後，最後是 runtime 的檔案。
- 它遵循 [C 契約](c-contract.zh-TW.md)。
- `zerg` 不執行 `cc`，因此不需要 `cc`。
- `out` 以 `.c` 結尾，因此絕不會是 Zerg 的原始碼。已經存在的 `.c` 會被取代。
- 程式被拒絕時，訊息與結束碼都和 `zerg build` 相同。它不寫出任何東西，並讓 `out` 保持原樣。

### zerg run

`zerg run main.zg a b` 建出 `main.zg`，並以 `a` 與 `b` 為參數執行。結果與先 `zerg main.zg -o main` 再 `./main a b` 相同，
但沒有 `main` 需要管理：

- 檔名後面的一切都逐位元組交給程式，`-o` 與空的參數也是。`zerg` 不讀取它們。因此只有在檔名之前的 `--no-cache` 才是
  `zerg` 的選項。
- 程式在目前的資料夾執行，使用 `zerg` 的 stdin、stdout 與 stderr。
- `zerg` 以程式的結束碼結束；程式被 signal 終止時，與 shell 相同，是 128 加上 signal 的編號。
- 建置失敗時不執行任何東西，訊息與結束碼都和 `zerg build` 相同。

這由 builtin `run_c` 完成。它讓 `cc` 把程式寫到 `TMPDIR`（沒有設定時是 `/tmp`）中的新資料夾，並在程式結束時刪除兩者。
程式的 `program_folder()` 就是這個資料夾；程式在裡面留下自己的檔案時，資料夾會保留。

Ctrl-C 也會送到程式，由程式決定如何處理。`zerg` 等 `cc` 或程式結束，再刪除自己建立的東西。它會把 `SIGTERM` 與 `SIGHUP`
轉給程式。只有以 `SIGKILL` 終止 `zerg` 時，資料夾才會留下。

### zerg test

| 指令               | 執行的[測試](language.zh-TW.md#模組的測試)      |
| ------------------ | ----------------------------------------------- |
| `zerg test`        | 目前的資料夾與之下所有資料夾中的每個 `_test.zg` |
| `zerg test a/b.zg` | `a/b_test.zg` 的測試                            |

- 檔案依路徑的位元組排序執行，同一個檔案的測試依原始碼的順序執行，因此在每個系統上都相同。略過以 `.` 開頭的一切，
  也不進入 symbolic link。
- `pkg:` 從目前的資料夾算起。`main` 不會執行，import 也不會執行任何測試。
- 失敗的測試會顯示它印出的所有文字，以及終止它的 signal。通過的測試印出的文字不顯示。
- 無法 build 的檔案算一個失敗，顯示 `FAIL`、它的路徑與原因。其他檔案仍會執行。
- 全部通過時 `zerg` 以 0 結束；有失敗，或沒有任何測試時，以 1 結束。

`zerg` 拒絕程式時就會結束，因此每個檔案都需要一個 process：builtin `test_file` 找出這些檔案，並為每一個在新的 process
繼續執行。該 process 以模組、測試檔案與它們引入的一切建出程式，並與 `zerg run` 相同，以 `run_c` 執行它。
該程式的 C `main` 為每個測試呼叫 `zg_test`：它在另一個 process 執行測試、印出結果的那一行，並留下一個位元組供 `zerg` 計數。
測試印出的文字存放在沒有名稱的檔案中，因此不會留下任何東西，按下 Ctrl-C 後也是。

測試檔案的 `src` 以它的模組與一個 `!` 開頭，例如 `a/b!:`。`check` 會先取得 `a/b.zg` 的名稱，每個都帶有
`3 of a/b.zg` 這樣的行號。import 無法寫出的檔案，例如 `my-app/main.zg`，不是 package 的模組：它的 `src` 以 `?` 與它的路徑開頭，
例如 `?my-app/main:`，它在 C 中的名稱則與主檔案相同。

### C 編譯器失敗時

`zerg` 在呼叫 `cc` 之前就會拒絕錯誤的程式，因此 `cc` 拒絕的 C 是 `zerg` 的 bug。此時它會說
`internal error: the C compiler failed on generated code`，請使用者回報 bug，並以 3 結束。

`cc` 的訊息談的是使用者從未寫過的 C，因此 `zerg` 全部隱藏。`ZERG_DEBUG_CC=1 zerg main.zg -o main` 會顯示它們；
任何非空的值都有效，`make` 也會設定它。讀取它的是 builtin `cc`，因此它對每個呼叫 `cc` 的程式都有效，由 script 執行時也是。

| 發生的事                                                 | `zerg` 的結束碼 |
| -------------------------------------------------------- | --------------- |
| `cc` 以錯誤結束，不論來自編譯器或 linker                 | 3               |
| `cc` 被 signal 終止                                      | 3               |
| `PATH` 中沒有 `cc`，或它像找不到指令的 shell 以 127 結束 | 1               |
| 無法寫入 `out`，由 `zerg` 在 `cc` 之前或之後發現         | 2               |

`cc` 拒絕該 C、磁碟已滿，或它本身的安裝損壞時，結束碼都相同。因此 `zerg` 一律視為 internal error；
`ZERG_DEBUG_CC` 可以分辨它們。`make failures` 以替身 `cc` 檢查這張表。
