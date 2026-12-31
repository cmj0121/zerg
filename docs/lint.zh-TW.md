---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# 警告

[English](lint.md) | 繁體中文

本文譯自 [lint.md](lint.md)；兩者不一致時，以英文版為準。

`zerg lint` 指出 `zerg build` 接受，但容易讀錯或寫得太長的程式碼。除非加上
[`--lint`](#zerg-build---lint)，`zerg build` 不顯示任何警告。

```sh
zerg lint main.zg
```

它讀取 `main.zg` 與它以 `pkg:` import 的每個檔案，但不警告標準函式庫中的任何程式碼。它也讀取每個檔案旁邊的
[測試](language.zh-TW.md#模組的測試)，只用來找出[測試呼叫了哪些函式](#l202)。

```text
demo.zg:4:15: / of two integers gives a float [L301]
  |
4 |     avg := total / count
  |                  ^
  why: total and count are int, and / always gives a float
  help: write total // count for an int, or float(total) / float(count) for a float
1 warning in 1 file: L301 1
```

## zerg lint 做什麼

1. 它先檢查整個程式。有錯誤時，顯示的訊息與 exit code 都和 `zerg build` 相同，而且沒有警告。接著它檢查每個檔案旁邊的
   `_test.zg`，其中的錯誤顯示得與 `zerg test` 相同。
2. 它找出每個檔案的每則警告，不會在第一則停下。一個檔案排在它 import 的所有檔案之後，同一個檔案的警告依原始碼的順序。
3. 它把警告寫到 stderr，每則的格式都與[拒絕](errors.zh-TW.md#所有拒絕的約定)相同。最後一行是總結：幾則警告、在幾個檔案，
   以及每個代碼各有幾則，例如 `3 warnings in 2 files: L201 2, L301 1`。

| Exit code | 意思                                                        |
| --------- | ----------------------------------------------------------- |
| 0         | 沒有警告，也沒有輸出                                        |
| 1         | 至少有一則警告，或程式被拒絕                                |
| 2 與 3    | 與 [`zerg build`](architecture.zh-TW.md#呼叫-c-編譯器) 相同 |

沒有任何方法能關閉警告：沒有設定檔、沒有選項，也沒有註解可以做到。請照 `help` 的寫法修改程式碼。

## zerg build --lint

`zerg build --lint main.zg -o main` 只在 `zerg lint main.zg` 沒有任何輸出時建出程式：

| 程式     | `zerg build --lint` 做什麼                                               |
| -------- | ------------------------------------------------------------------------ |
| 沒有警告 | 建出與沒有 `--lint` 時相同的程式，並以 0 結束                            |
| 有警告   | 輸出與 `zerg lint` 相同，以 1 結束，不建出任何東西，並讓 `main` 保持原樣 |
| 有錯誤   | 訊息與 exit code 都和沒有 `--lint` 時相同，而且沒有警告                  |

- 它和 `zerg lint` 一樣讀取每個檔案旁邊的測試，並拒絕其中的錯誤。單獨的 `zerg build` 不會這樣做。
- [快取](architecture.zh-TW.md#快取)中已有整個程式時，它仍然會找出警告。
- `--lint` 寫在 `--no-cache` 之前。`zerg build -c`、`zerg run` 與 `zerg test` 不接受它。

## 代碼

代碼是 `L` 加三個數字。第一個數字的意思與[拒絕的代碼](errors.zh-TW.md#代碼)一致：

| 代碼   | 內容                         |
| ------ | ---------------------------- |
| `L1xx` | 有更短的標準寫法，例如 sugar |
| `L2xx` | 多餘或不精確的宣告           |
| `L3xx` | 型別容易誤解的運算           |
| `L4xx` | 分支與流程的寫法             |

- 一條規則有一個代碼。訊息的文字可以改，代碼不變。
- 代碼永遠不改作其他規則。不再使用的規則在下表中保留它的那一行，標為 `retired`。
- 警告沒有嚴重程度之分：任何一則都讓 `zerg lint` 以 1 結束。
- `zerg explain L301` 印出那條規則、一個違反它的程式，以及一個遵守它的程式。`make explain` 證明 `zerg lint` 以該代碼警告第一個，
  而對第二個沒有任何輸出。
- 代碼沒有規則時，`zerg explain` 印出 `no warning has the code <code>; the codes are in docs/lint.md`，並以 1 結束。

| 代碼   | 規則                                     | 訊息                                             |
| ------ | ---------------------------------------- | ------------------------------------------------ |
| `L201` | 每個變數都有程式碼讀取它                 | `<name> is never read`                           |
| `L202` | 每個沒有 `pub` 的函式都有程式碼呼叫它    | `<name> is never called`                         |
| `L203` | 每個 `mut` 變數都有程式碼改變它          | `<name> never changes`                           |
| `L301` | `/` 的兩邊不都是整數                     | `/ of two integers gives a float`                |
| `L401` | 只比較同一個名字的一串 `if` 寫成 `match` | `each condition compares <name> with a constant` |
| `L402` | `match` 至少有一個情況寫了值             | `no case of this match has a value`              |

### L201

沒有任何程式碼讀取的變數，不是多餘的程式碼，就是寫錯了名稱。警告指向宣告中的名稱：

```text
demo.zg:2:5: count is never read [L201]
  |
2 |     count := load()
  |     ^^^^^
  why: nothing reads count after line 2 declares it
  help: write _ := load() to run load and drop its result
```

| 變數                         | 寫法                                       |
| ---------------------------- | ------------------------------------------ |
| 它的值呼叫了函式             | [`_ := f()`](language.zh-TW.md#不需要的值) |
| 它的值沒有呼叫函式           | 不寫：刪除宣告                             |
| `match` 從 `enum` 取出的變數 | 改用 `_`，例如 `Shape.Rect(w, _)`          |

之後對這個變數的每次修改也要刪除；修改時有呼叫函式的，例如 `x = f()`、`p.x = f()`、`xs[0] = f()` 或 `xs.append(f())`，
改成 `_ := f()`，`help` 會指出它，例如 `also remove each change of p, but write _ := f() on line 7`。

| 程式碼                                                 | 讀取了 `x` 或 `xs` 嗎 |
| ------------------------------------------------------ | --------------------- |
| `x` 出現在運算式、條件、`f"{x}"`、`assert` 或 `return` | 是                    |
| `f(x)`，當成函式的引數                                 | 是                    |
| `x = x + 1`                                            | 是，在 `=` 的右邊     |
| `x = 1`、`x.y = 1` 或 `xs[0] = 1`                      | 否                    |
| 單獨一行的 `xs.append(1)`                              | 否                    |

- 每個變數分開計算，[shadow](language.zh-TW.md#shadow) 同名的變數時也一樣。
- 參數沒有警告，`for x in xs` 的 `x` 也沒有，在 list 裡也一樣：`for` 一定要為它命名。

### L202

沒有 `pub`、也沒有任何程式碼呼叫的函式，永遠不會執行。警告指向它的名稱：

```text
demo.zg:5:4: old_total is never called [L202]
  |
5 | fn old_total(n: int) -> int {
  |    ^^^^^^^^^
  why: old_total has no pub, and nothing in demo.zg or demo_test.zg calls it
  help: delete old_total
```

請刪除整個函式。

| 函式                                               | 有警告嗎                 |
| -------------------------------------------------- | ------------------------ |
| 同一個檔案的其他函式呼叫它，寫在它的宣告之前也一樣 | 沒有                     |
| 只有檔案旁邊的 `_test.zg` 呼叫它                   | 沒有                     |
| 只有它自己呼叫自己                                 | 有                       |
| 沒有任何程式碼呼叫它                               | 有                       |
| 它是 `pub`                                         | 沒有：其他程式可能會用它 |
| 它是 `main`                                        | 沒有                     |

- `_test.zg` 只用來判斷函式有沒有被呼叫，本身不會有警告。
- 只有一個沒用到的函式呼叫它時，刪除那個函式之後才會有警告。

### L203

`mut` 表示變數會改變，所以從未改變的變數不寫 `mut`。警告指向宣告中的名稱：

```text
demo.zg:2:9: limit never changes [L203]
  |
2 |     mut limit := 10
  |         ^^^^^
  why: limit is declared with mut, and nothing changes it after line 2
  help: write limit := 10
```

只拿掉 `mut`，其他部分不變：`mut x: int = 1` 改成 `x: int = 1`。

| 程式碼                                                               | 改變了變數嗎                |
| -------------------------------------------------------------------- | --------------------------- |
| `x = 1`                                                              | 是                          |
| `p.x = 1`、`xs[0] = 1` 或 `line.from.x = 1`                          | 是，`p`、`xs` 與 `line`     |
| `xs.append(1)`，以及 `insert`、`pop` 與 `remove`，或 `c.items.pop()` | 是，`xs` 與 `c`             |
| `add_one(x)` 或 `add_one(p.x)`，傳給 `&mut` 參數                     | 是，不論 `add_one` 做了什麼 |
| `f(x)`，傳給其他參數                                                 | 否，函式收到的是複本        |
| `y := x`，之後改變 `y`                                               | 否                          |

- 有一處改變就夠了，在任何區塊裡都算，永遠不會執行的那一行也算。
- 沒有任何程式碼讀取的變數，只有 [`L201`](#l201)。
- [`&mut` 參數](language.zh-TW.md#mut-參數)本身沒有警告。

### L301

`/` 一定得到 `float`，兩個整數也一樣，而許多語言在這時會捨去小數。所以程式碼要寫明是哪一種：

| 寫法                  | 得到什麼                                   |
| --------------------- | ------------------------------------------ |
| `a // b`              | 整數，[向下取整](language.zh-TW.md#運算子) |
| `float(a) / float(b)` | 與 `a / b` 相同的 `float`                  |

兩個整數之間的每個 `/` 都有一則警告，不論是哪種整數型別，兩個數字之間也一樣，例如 `1 / 2`。`/` 的一邊是 `float` 時，
另一邊也是 `float`，所以沒有警告。

### L401

有 `elif` 的 `if`，如果每個條件都只拿同一個名字和常數比較，就應該寫成 `match`。警告指向 `if`，`help` 是改寫後完整的
[`match`](language.zh-TW.md#match)：

```text
demo.zg:3:5: each condition compares kind with a constant [L401]
  |
3 |     if kind == "add" {
  |     ^^
  why: match tells apart the cases of one value, and this chain only does that
  help: write it as
    match kind {
        "add" => print a + b
        "sub" => print a - b
        _ => print "unknown"
    }
```

| 這串 `if` 與 `elif`                                                | 有警告嗎                     |
| ------------------------------------------------------------------ | ---------------------------- |
| 每個條件都是 `n ==` 常數                                           | 有                           |
| 條件用 `or` 連接這樣的比較，例如 `n == 1 or n == 2`                | 有，寫成 `1 \| 2 =>`         |
| 有其他條件，或比較不同的名字                                       | 沒有                         |
| `n` 的型別是 `match` 不接受的：`float`、`object`、`struct` 或 list | 沒有                         |
| `n` 是 `enum`，例如 `e == Shape.A`                                 | 沒有                         |
| 同一個常數出現兩次，寫法不同也算，例如 `10` 與 `0xA`               | 沒有：在 `match` 中是 `E408` |

- 單獨一個 `if` 沒有警告，有 `else` 也一樣。
- `else` 變成 `_`。沒有 `else` 時不寫 `_`。
- 註解全部保留，條件裡的註解移到該情況的上一行。
- 同時比較 `true` 與 `false`、沒有 `else`，而且每條路徑都以 `return`、`break` 或 `continue` 結束時，沒有警告：改成 `match` 後
  已涵蓋所有值，後面的程式碼會是 `E406` 錯誤。

### L402

所有情況都是 `_ if` 的 `match`，最後有沒有 `_` 都一樣，應該寫成 `if`。警告指向 `match`，`help` 是改寫後完整的
[`if`](language.zh-TW.md#elif)：

```text
demo.zg:3:5: no case of this match has a value [L402]
  |
3 |     match n {
  |     ^^^^^
  why: each case has only a condition, and if and elif are for conditions
  help: write it as
    if n < 0 {
        print "below"
    } elif n < 10 {
        print "small"
    } else {
        print "large"
    }
```

| 這個 `match`                                              | 有警告嗎                        |
| --------------------------------------------------------- | ------------------------------- |
| 每個情況都是 `_ if`，最後可以再有一個 `_`                 | 有                              |
| 條件符合 [`L401`](#l401)，例如 `_ if n == 1`              | 有，寫成有這些值的 `match`      |
| 比對的值會呼叫函式，或可能讓程式停止，例如 `f()`、`xs[i]` | 有，在 `if` 之前先寫 `_ := f()` |
| 只有一個 `_`                                              | 沒有                            |
| 有情況寫了值                                              | 沒有                            |
| 比對的值是 `enum`                                         | 沒有                            |

- 最後的 `_` 變成 `else`。沒有 `_` 時不寫 `else`。
- 註解全部保留。情況上方的註解移到它的區塊裡，第一個情況上方的註解移到 `if` 的上方。
- `match` 是某個情況唯一的述句，而且 `if` 上方有 `_ := f()` 或註解時，`help` 會把它們一起包在區塊裡。
- 只有這個 `match` 的值讀取的變數，在值拿掉之後會有 [`L201`](#l201)。
- 每個 `elif` 都深[一層](errors.zh-TW.md#parser)。改寫成 `if` 後會超過 100 層的 `match` 沒有警告。
