---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# Zerg 語言

[English](language.md) | 繁體中文

本文譯自 [language.md](language.md)；兩者不一致時，以英文版為準。

Zerg 程式的意義。語法在 [`GRAMMAR`](../GRAMMAR)，編譯器拒絕的內容在 [errors.zh-TW.md](errors.zh-TW.md)。

## 型別

| 型別      | 內容                                        |
| --------- | ------------------------------------------- |
| `int`     | 64 位元有號整數                             |
| `uint`    | 64 位元無號整數                             |
| `byte`    | 8 位元無號整數，例如 `b'a'`                 |
| `rune`    | 32 位元無號整數，代表一個字元，例如 `'a'`   |
| `float`   | IEEE-754 的 binary64                        |
| `bool`    | `true` 或 `false`                           |
| `str`     | 永不改變的 UTF-8 文字；見 [str](#str)       |
| `object`  | 沒有內容：唯一的值是 `object{}`             |
| `list[T]` | 任意數量、型別為 `T` 的值；見 [list](#list) |

程式可以用 [`struct`](#struct) 與 [`enum`](#enum) 加入自己的型別。只有轉型 `T(x)` 會改變型別。數字取得旁邊的值或所在位置的型別；沒有東西決定型別時是 `int`：

```zerg
fn half(b: byte) -> float {
    n := 1              # int
    c := b + 1          # 1 是 byte
    x := 1.5            # FLOAT 一律是 float
    return x + 7        # 7 是 float
}
```

- 只由數字組成的運算式，與單一數字一樣取得型別。其中有 `//`、`%` 或位元運算子時不會是 `float`，因此 `x` 是 `float` 時
  要寫 `x + float(7 // 2)`。含有一元 `-` 時只能是 `int` 或 `float`。
- 十六進位數字與其他數字相同：`0xFFFFFFFFFFFFFFFF` 放不進 `int`，不會變成 `-1`。
- 緊接在數字之前的 `-` 是數字的一部分，因此 `-9223372036854775808` 是最小的 `int`，十六進位、`const` 與 `match` 中也一樣。
  `**` 先於 `-`：`-9223372036854775808 ** 2` 中的數字放不進 `int`。
- 十進位數字會成為最接近的 `float`。

### 運算子

除了位移與 `float` 的 `**`，兩側的型別必須相同：

| 運算子               | 接受                                  | 結果                             |
| -------------------- | ------------------------------------- | -------------------------------- |
| `+`                  | 整數型別、`float`、`str`              | 相同的型別                       |
| `-`、`*`             | 整數型別、`float`                     | 相同的型別                       |
| `/`                  | 整數型別、`float`                     | `float`                          |
| `//`                 | 整數型別、`float`                     | 相同的型別；`float` 則得到 `int` |
| `%`                  | 整數型別                              | 相同的型別                       |
| `**`                 | 整數型別，或一個 `float` 與一個 `int` | 左側的型別                       |
| 一元 `-`             | `int`、`float`                        | 相同的型別                       |
| `&`、`\|`、`^`、`~`  | 整數型別                              | 相同的型別                       |
| `<<`、`>>`           | 一個整數，位移量是 `int`              | 左側的型別                       |
| `<`、`<=`、`>`、`>=` | 整數型別、`float`                     | `bool`                           |
| `==`、`!=`           | 所有型別                              | `bool`                           |
| `and`、`or`、`not`   | `bool`                                | `bool`                           |

- 運算式的每一步由左到右執行。`and` 與 `or` 只在需要時才執行右側。
- **整數**：結果放不進它的型別時會引發例外，例如 `int overflow`。`a // b` 的取整方式讓 `a % b` 永遠不為負：
  `-7 // 2` 是 `-4`，`7 // -2` 是 `-3`。`b` 為 0 會引發 `division by zero`。`**` 的右側小於 0 會引發
  `negative exponent`；`0 ** 0` 是 1。
- **位移**：`a << n` 丟掉移出的位元，永遠不會溢位。`a >> n` 保留 `int` 的正負號。`n` 小於 0，
  或不小於該型別的位元數時，兩者都會引發 `shift count out of range`。
- **浮點數**：`/` 不會引發例外：`1.0 / 0` 與 `7 / 0` 是無限大，`0.0 / 0` 是 NaN。兩個整數的 `/` 就是各自 `float(x)` 的 `/`。
  `x ** n` 以乘法計算，因此每個系統的結果都相同；`n` 小於 0 時是 `1 / x ** -n`。
- **兩個 `float` 的 `//`** 是把 `a / b` 取整為 `int`：`b` 大於 0 時向下，小於 0 時向上。因此 `-3.7 // 1` 是 `-4`。
  它會引發 `division by zero`、`NaN is not an int` 或 `int overflow`。

### 轉型

- `int`、`uint`、`byte` 與 `rune` 接受任何整數，放不下時引發例外。`float` 接受任何整數或 `float`，得到最接近的值。
- 整數型別都不接受 `float`，因為如何取整是一種選擇：`x // 1` 是向下取整。
- 沒有 `bool(x)`：請改用比較，例如 `x != 0`。
- `str` 接受所有型別：

| `str(x)` 的 `x` | 結果                                                                         |
| --------------- | ---------------------------------------------------------------------------- |
| 整數            | 十進位的 `x`                                                                 |
| `rune`          | 該字元的 UTF-8；是 surrogate 或大於 0x10FFFF 時引發 `invalid rune`           |
| `float`         | 能讀回 `x` 的最少位數：`3.0`、`-0.0`、`1.5e-7`，或 `Inf`、`-Inf` 與 `NaN`    |
| `bool`          | `true` 或 `false`                                                            |
| `str`           | `x`                                                                          |
| `struct`        | [它的欄位](#struct-的文字)，例如 `(x: 1, y: 2)`；`object{}` 則是 `()`        |
| `enum`          | [它的變體](#enum-的文字)，例如 `Rect(2, 3)` 或 `Empty`                       |
| `list[byte]`    | 這些位元組代表的文字；不是 UTF-8 時引發例外                                  |
| 其他 list       | 每個項目的 `str(x)`，例如 `[1, 2]`；其中的 `str` 加上引號，例如 `["a", "b"]` |

`float` 從 `1e16` 起，以及小於 `0.0001` 時使用指數。`list[byte]` 在另一個值裡面時是數字，例如 `[[97, 98]]` 或
`(data: [97, 98])`，因此任何值都不會因為其中的位元組而引發例外。

### Runtime exception

引發例外時，程式在 stderr 說明原因並以 2 結束。程式目前還無法處理它。數字的運算子以一行說明：位置、原因、該處的程式碼，
以及當時的值。

```text
main.zg:4:9: int overflow: a + b: 9223372036854775807 + 1
main.zg:5:9: division by zero: a // b: 7 // 0
main.zg:6:9: shift count out of range: a << n: count 64
```

- 位置是這段程式碼開始的檔案、行與欄。檔案從主檔案的資料夾算起，因此不論在哪裡 build，訊息都相同。
- 程式碼與原始碼相同，寫成一行。超過 120 個位元組時，運算子兩邊較長的部分以 `...` 結尾。
- 值是兩邊的值，中間是運算子。`byte` 與 `rune` 在這裡是數字，`float` 是它的 `str(x)`。位移只顯示位移量；
  只有一邊的 `-` 顯示它的值，例如 `-(-9223372036854775808)`。

## 名稱

變數隨它的區塊結束，之後可以再次宣告同一個名稱。宣告的值先於它宣告的名稱。

定義、模組、變數與參數都不能使用 builtin 或型別的名稱，因此 `str(x)` 一定是轉型。欄位可以，例如 `s.len` 或 `s.str`：
它只寫在 `.` 之後。

關鍵字不能當成名稱。`impl` 與 `spec` 是保留給未來語法的關鍵字，因此程式還不能寫出它們。

### 變數的型別

`x := v` 宣告的變數，型別由值決定。`x: T = v` 宣告型別是 `T` 的變數，適用於所有型別：

```zerg
fn main() {
    n: uint = 1             # 1 是 uint
    mut total: float = 0    # 0 是 float
    total = total + 1.5
}
```

- 不會轉型：`v` 的型別必須是 `T`，其中的數字會成為 `T`，與其他地方相同。
- 其他規則都與 `:=` 相同：一定要有值，只有 `mut` 變數才能改變。

### 不需要的值

`_ := v` 執行 `v`，並丟掉它給的值。沒有使用呼叫的結果是錯誤，因此程式以這個寫法表示不需要結果：

```zerg
fn main() {
    mut xs := [1, 2, 3]
    _ := xs.pop()           # 只需要 xs 的改變
    _ := str(xs)            # 再寫一次，而且是另一種型別
}
```

- `_` 只接受值，永遠不會給出值。它是關鍵字，不是變數，因此把它當成值使用是錯誤，把函式、參數或其他東西取名為 `_` 也是。
  只是以它開頭的名稱，例如 `_x`，與其他名稱相同。
- 它沒有 `mut`、型別與 `=`：沒有東西可以改變。`v` 一定有值，因此沒有結果的呼叫是錯誤。
- 值會立刻釋放，不會等到區塊結束。

### Shadow

scope 內的名稱若永不改變，就可以再次宣告。新的變數會 shadow 舊的變數：

| scope 內的名稱               | 能否被 shadow                                |
| ---------------------------- | -------------------------------------------- |
| 沒有 `mut` 的變數，或參數    | 可以，在同一個區塊或內層區塊                 |
| `mut` 變數，或 `&mut` 參數   | 不行，在內層區塊也不行                       |
| 其他名稱，例如函式、`struct` | 不行，不論檔案在哪裡定義它，包括在該變數之後 |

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

- 新的變數可以是 `mut`，例如 `mut x := x`，這時它自己也受到保護。
- 迴圈的每一輪都重新從迴圈外的變數開始。
- `mut` 變數受到保護，因為迴圈中的 `i := i + 1` 多半是想寫 `i = i + 1`：這個迴圈將永遠不會結束。

### 常數

`const TAB := 9` 定義檔案的常數，加上 `pub` 後，其他檔案以 `lexer.TAB` 使用它。它的值由字面值、運算子、轉型 `T(x)`
與其他常數組成，在檔案中的順序沒有影響。

- `zerg` 會算出它，結果與程式執行時完全相同，因此 import 不執行任何東西。程式執行時會引發例外的，在這裡是編譯器的錯誤，
  即使沒有任何地方使用該常數。
- 常數可以是 `float`：一個數字、它前面的 `-`、另一個常數，或整數的 `float(x)`。`float` 的其他運算都不計算，
  因為 `zerg` 不會像 IEEE-754 那樣捨入。

## 行

述句在行尾結束。只有在 `( )`、`[ ]` 與建立 `struct` 的 `{ }` 之內，述句才會延續到下一行：

```zerg
fn area(
    width: int,
    height: int
) -> int {
    return width * height
}

fn main() {
    sizes := [
        area(1, 2),     # a comment

        area(3, 4)
    ]
    p := Point{
        x: 1,
        y: sizes[0]
    }
    same := (p.x == 1
        and p.y == 2)
}
```

- 一行以 `\n` 或 `\r\n` 結束，同一個檔案可以兩種都有。其他位置的 `\r` 是錯誤。
- 這些行之間可以有空白行與註解。
- 沒有其他方式能讓一行延續，所以很長的運算式要放進 `( )`，如 `same` 的值。
- 最後一個引數、參數、項目、型別或欄位之後沒有 `,`。
- 在 `struct` 的 `{ }` 之內，只能在 `{`、`,` 或值之後換行。比一行更長的值要有自己的 `( )` 或 `[ ]`。
- [f-string](#fx) 的 `{ }` 在同一行，因為字串只在一行上。

## str

`str` 一定是有效的 UTF-8，因此程式能把每個 `str` 都當成文字使用。其他的位元組是 `list[byte]`：

```zerg
import "io"

fn main() {
    text := io.read_file("a.txt")       # str
    data := io.read_bytes("a.png")      # list[byte]，檔案可以是任何內容
    name := str([b'a', b'b'])           # "ab"
}
```

會產生其他 `str` 的動作，當場引發例外：

| 動作                          | 例外                              | 何時                            |
| ----------------------------- | --------------------------------- | ------------------------------- |
| `io.read_file(path)`          | `<path>: is not UTF-8`            | 檔案不是 UTF-8                  |
| `arg(i)`                      | `an argument is not UTF-8`        | 該引數不是 UTF-8                |
| `slice(s, from, to)`          | `str slice inside a character`    | `from` 或 `to` 在一個字元的中間 |
| `str(b)`，`b` 是 `list[byte]` | `list[byte] is not UTF-8`         | 這些位元組不是 UTF-8            |
| `program_folder()`            | `the program folder is not UTF-8` | 資料夾的路徑不是 UTF-8          |

`len`、`byte_at` 與 `slice` 以位元組計算，不是以字元計算。

字串、rune 與 byte 有這些跳脫，沒有其他的：

| 跳脫       | 字元                                                |
| ---------- | --------------------------------------------------- |
| `\n`       | 換行，10                                            |
| `\r`       | carriage return，13，例如 `"a\r\n"`                 |
| `\t`       | tab，9                                              |
| `\0`       | 字元 0，後面是數字時也一樣：`"\01"` 是字元 0 與 `1` |
| `\"`、`\'` | 引號，各自只用在自己的引號之間                      |
| `\\`       | `\`                                                 |

## struct

`struct` 是程式自己的型別，由有名稱的欄位組成：

```zerg
struct Point {
    x: int
    y: int
}

struct Line {
    from: Point
    to: Point
}

fn main() {
    mut p := Point{x: 1, y: 2}
    line := Line{from: Point{x: 0, y: 0}, to: p}
    p.x = 5
    print p             # (x: 5, y: 2)
    print line.to.x     # 1
}
```

- 每個欄位各佔一行，可以是任何型別，包括另一個 `struct`、[list](#struct-裡的-list) 或 `enum`。
  檔案中定義的順序沒有影響。`struct` 只能透過 list 或 `enum` [包含自己](#包含自己的型別)。
- 建立值時，依定義的順序寫出每個欄位的名稱與值，寫在同一行或[分成多行](#行)。
- 只有 `mut` 變數的欄位可以修改，包括更內層的欄位，例如 `line.from.x = 1`。
- 它會連同所有欄位一起複製，[與所有值相同](#值的複製)。
- `Point(...)` 保留給建立 `Point` 的函式，Zerg 目前還沒有它。
- 只有 [`==` 與 `!=`](#比較兩個-struct) 接受 `struct`，其他運算子與 `match` 都不接受它，常數也不能是它。

### 可以建立值的位置

`Point{x: 1, y: 2}` 一定是一整個值，不會是運算式的一部分：

| 位置                        | 例子                                   | 可以嗎 |
| --------------------------- | -------------------------------------- | ------ |
| 宣告、賦值                  | `p := Point{x: 1, y: 2}`               | 可以   |
| 另一個值的欄位              | `Line{from: Point{x: 0, y: 0}, to: p}` | 可以   |
| `return`                    | `return Point{x: 1, y: 2}`             | 可以   |
| 參數                        | `move(Point{x: 1, y: 2})`              | 可以   |
| `print`                     | `print Point{x: 1, y: 2}`              | 可以   |
| list 在 `[ ]` 中的項目      | `[Point{x: 1, y: 2}, p]`               | 可以   |
| list 在 `for` 之前的項目    | `[Point{x: n, y: 0} for n in ns]`      | 可以   |
| 運算子的一側，或在 `( )` 中 | `(Point{x: 1, y: 2})`                  | 不行   |
| 索引                        | `xs[Point{x: 1, y: 2}]`                | 不行   |
| 條件，或 `match` 比對的值   | `if p == Point{x: 1, y: 2} {`          | 不行   |
| `for` 走訪的 list           | `for p in Path{points: ps} {`          | 不行   |
| 單獨一個述句                | `Point{x: 1, y: 2}`                    | 不行   |

不行的位置請先把它存成變數。因此條件或 `for` 走訪的 list 之後的 `{` 一定是區塊的開頭，`if a {}` 只有一種讀法。
在 `for p in [Point{x: 1, y: 2}] {` 中，區塊從 `]` 之後開始。

### 其他檔案的欄位

沒有寫 `pub` 的欄位是 private：只有定義該 `struct` 的檔案能使用它。

```zerg
# shape.zg
pub struct Point {
    pub x: int
    pub y: int
}

pub struct Counter {
    pub name: str
    count: int
}
```

- 其他檔案能讀取 `pub` 欄位，例如 `c.name`；變數是 `mut` 時也能修改它。
- 所有欄位都是 `pub` 時，其他檔案才能建立值，例如 `shape.Point{x: 1, y: 2}`。`Counter` 則要由 `shape.zg` 的函式取得。
- 複製與文字包含所有欄位，包括 private 的。

### 比較兩個 struct

`p` 的每個欄位都與 `q` 的相等時，`p == q` 是 `true`；`p != q` 則相反：

```zerg
fn main() {
    p := Point{x: 1, y: 2}
    origin := Point{x: 0, y: 0}
    if p != origin {
        print "moved"
    }
}
```

- 兩側是同一個型別。欄位相同的兩個型別仍不能互相比較。
- 每個欄位以自己型別的 `==` 比較：裡面的 `struct` 比較它的欄位，list 比較它的項目，NaN 則不等於自己。
- 其他檔案也能比較兩個值，而且每個欄位都算在內，包括 private 的。
- `<`、`<=`、`>` 與 `>=` 不接受 `struct`。

### struct 的文字

`str(x)` 與 `print x` 顯示欄位的名稱與值，不顯示型別的名稱：

- 裡面的 `str` 有引號，並使用[字串的跳脫](#str)，例如 `(name: "a \"b\"")`。
  裡面的 `list[byte]` 是數字，例如 `(data: [97, 98])`。其他欄位與 `str(x)` 的結果相同。
- 裡面的 `struct` 有自己的 `( )`，例如 `(from: (x: 0, y: 0), to: (x: 1, y: 2))`。

### object

`object` 是沒有欄位的型別，`object{}` 是它唯一的值，所以兩個 `object` 永遠相等。它不能存放其他型別的值。
程式自己的 `struct` 也可以沒有欄位，例如 `struct Empty {}`。

## list

`list[T]` 依序存放任意數量、同一種型別 `T` 的值：

```zerg
fn first(xs: list[int]) -> int {
    return xs[0]
}

fn main() {
    mut xs := [1, 2, 3]
    ys := xs                    # 複製
    xs[0] = 9
    print xs                    # [9, 2, 3]
    print first(ys)             # 1
    print len(xs)               # 3
    names: list[str] = []       # 空的 list
    mut grid := [[1, 2], [3]]   # list[list[int]]
    grid[0][1] = 5
}
```

- `T` 可以是任何型別，包括 `struct`、`enum` 與另一個 list。`zerg` 建置程式時就已知道型別。
- 所有項目的型別相同。只由數字組成的 list 與單一數字一樣取得型別，因此 `[1, 2]` 在 `list[byte]` 旁邊時是
  `list[byte]`，沒有東西決定型別時是 `list[int]`。
- `[]` 的型別由所在位置決定：寫出型別的宣告、指派、引數、`return`，或旁邊的值。因此 `xs := []` 是錯誤，
  請寫 `xs: list[int] = []`。
- `xs[i]` 是位於 `i` 的項目，`i` 是從 0 起算的 `int`。`i` 小於 0 或不小於長度時，引發 `list index out of range`。
- 只有 `mut` 變數的項目能改變，更內層的項目也一樣。先求索引，再求值，最後才改變項目。
- 它會連同所有項目一起複製，[與所有值相同](#值的複製)。
- `==` 與 `!=` 先比較長度，再比較每個項目。其他運算子與 `match` 都不接受 list，常數也不能是 list。

### 增加與移除項目

```zerg
fn main() {
    mut xs: list[int] = []
    xs.append(1)            # [1]
    xs.append(3)            # [1, 3]
    xs.insert(1, 2)         # [1, 2, 3]
    last := xs.pop()        # 3，xs 剩下 [1, 2]
    head := xs.remove(0)    # 1，xs 剩下 [2]
    mut grid := [[1], [2]]
    grid[0].append(4)       # [[1, 4], [2]]
}
```

| 函式              | 作用                                                        | 引發                      |
| ----------------- | ----------------------------------------------------------- | ------------------------- |
| `xs.append(v)`    | 把 `v` 加到最後                                             |                           |
| `xs.insert(i, v)` | 把 `v` 加到位於 `i` 的項目之前；`i` 是 `len(xs)` 時加到最後 | `list index out of range` |
| `xs.pop()`        | 移除並給出最後一項                                          | `pop from an empty list`  |
| `xs.remove(i)`    | 移除並給出位於 `i` 的項目                                   | `list index out of range` |

- 它們只改變 `mut` 變數的 list，或它裡面的 list。先求索引，再求引數，最後才改變 list。
  引數可以直接建立 `struct`，例如 `ps.append(Point{x: 1, y: 2})`。
- 放進去的是 `v` 的[複本](#值的複製)。list 沒有其他複本時，`append` 與 `pop` 的時間不隨長度增加。
- `pop` 與 `remove` 的結果必須使用，與所有函式一樣。

### for x in xs

`for x in xs` 從第一項到最後一項，為每個項目執行一次區塊：

```zerg
fn sum(xs: list[int]) -> int {
    mut total := 0
    for x in xs {
        total = total + x
    }
    return total
}
```

- `xs` 可以是任何結果為 list 的運算式，只在第一輪之前求一次。list 是空的時，區塊不會執行。
- `x` 是項目的複製，它與它的欄位、項目都永遠不會改變，並隨區塊結束。
- 迴圈走訪的是第一輪之前的 list：在區塊中改變 `xs`，不影響走訪的內容。

`for c in s` 以同樣的方式取得 `str` 的每個字元，型別是 `rune`：

```zerg
fn count(s: str, want: rune) -> int {
    mut n := 0
    for c in s {
        if c == want {
            n = n + 1
        }
    }
    return n
}
```

- `c` 是一個 Unicode code point，從第一個到最後一個。`str` 是空的時，區塊不會執行。
- 看起來是一個字，可能由多個 code point 組成，例如部分 emoji，這時會分成多輪。
- 要逐 byte 取得 `str` 的內容，用 `byte_at`。

### list comprehension

`[v for x in xs if c]` 產生新的 list：`xs` 中每個讓 `c` 為真的項目，各有一個 `v`：

```zerg
fn main() {
    mut xs := [1, 2, 3, 4]
    xs = [x * 2 for x in xs]        # [2, 4, 6, 8]
    xs = [x for x in xs if x > 2]   # [4, 6, 8]
    names := [str(x) for x in xs]   # list[str]
}
```

- 結果與用 `for x in xs` 把每個 `v` 加到空的 list 相同。因此 `xs` 只求一次，`x` 是複製，永遠不會改變。
  `xs` 也可以是 `str`，例如 `[c for c in "a中"]` 是 `list[rune]`。
- `if c` 可以省略。先求 `c`，為真時才求 `v`。
- `x` 只能在 `v` 與 `c` 中使用，並隨 `]` 結束。
- 項目的型別是 `v` 的型別；`v` 只由數字組成時，由 list 所在的位置決定。
- 只有一個 `for`，以及最多一個 `if`。`v` 也可以是 list comprehension，用來產生 list 的 list。
- `v` 可以[建立 `struct`](#可以建立值的位置)，例如 `[Point{x: n, y: 0} for n in ns]`，但 `xs` 與 `c` 不行。

### struct 裡的 list

欄位可以是 list，項目可以是 `struct`，也可以一層包著一層：

```zerg
struct Item {
    name: str
    count: int
}

struct Cart {
    owner: str
    items: list[Item]
}

fn main() {
    mut c := Cart{owner: "ann", items: []}
    c.items.append(Item{name: "tea", count: 1})
    old := c                    # 複製
    c.items[0].count = 2
    print c                     # (owner: "ann", items: [(name: "tea", count: 2)])
    print old.items[0].count    # 1
}
```

- 每個 `.` 與每個 `[ ]` 都遵循各自的規則：只有 `mut` 變數能改變、欄位只有宣告該 `struct` 的檔案能使用、索引超出範圍會引發例外。
  賦值時先求左側的索引，再求值。
- `struct` 可以有自己型別的 list，例如 [`Tree`](#包含自己的型別) 可以有型別是 `list[Tree]` 的欄位。
- `==` 與 `!=` 比較 `list[Point]` 的項目時，與比較兩個 `Point` 相同；list 是欄位時也一樣。

### 任何值的一部分

`.x` 與 `[i]` 可以接在任何值之後，例如函式呼叫的結果，不只是變數：

```zerg
fn cart() -> Cart {
    return Cart{owner: "ann", items: [item("tea"), item("rice")]}
}

fn item(name: str) -> Item {
    return Item{name: name, count: 1}
}

fn main() {
    print cart().owner              # ann
    print cart().items[1].name      # rice
    mut c := cart()
    print (c).owner                 # ann
    print c.items.pop().name        # rice
    print f"{cart().items[0].name}"  # tea
}
```

- 結果與先給這個值一個名稱相同，例如先寫 `c := cart()`，再寫 `c.owner`。
- 只有變數可以修改。所以 `cart().owner = "bob"` 是語法錯誤，`cart().items.pop()` 也是錯誤。
- 只有 `struct` 有欄位：`1.x` 與 `"a".x` 都是錯誤。

## enum

`enum` 是程式自己的型別。它的值是其中一種變體（variant），並帶有該變體的值：

```zerg
enum Shape {
    Empty
    Circle(int)
    Rect(int, int)
}

fn area(s: Shape) -> int {
    match s {
        Shape.Empty => return 0
        Shape.Circle(r) => return 3 * r * r
        Shape.Rect(w, h) => return w * h
    }
}

fn main() {
    print area(Shape.Rect(2, 3))    # 6
    print Shape.Circle(1)           # Circle(1)
}
```

- 每種變體各佔一行，可以不帶值，或帶有任何型別的值，包括 `struct`、list 或另一個 `enum`。至少要有一種變體。
  `enum` 可以[包含自己](#包含自己的型別)。
- 變體一律寫出型別的名稱，例如 `Shape.Empty`，因此兩個型別可以有同名的變體。
- 建立值時，依定義的順序寫出該變體的每個值。它與其他運算式相同，因此可以寫 `s == Shape.Empty`。`( )` 中可以直接建立
  `struct`，例如 `Shape.Dot(Point{x: 1, y: 2})`。
- 它會連同帶有的所有內容一起複製，[與所有值相同](#值的複製)。只有 [`match`](#比對-enum) 能取出它帶有的值。
  常數不能是 `enum`。
- 兩側是同一種變體，且每個值以自己型別的 `==` 比較都相等時，`a == b` 是 `true`。兩側必須是同一個型別，
  `<`、`<=`、`>` 與 `>=` 不接受 `enum`。

### 比對 enum

這種 [`match`](#match) 不是 sugar：沒有其他寫法能分辨值是哪一種變體，並取出它帶有的值。

- 一種情況是一種變體，並為它的每個值取一個名稱，例如 `Shape.Rect(w, h)`；不需要的值寫 `_`。
- 每個名稱都是沒有 `mut` 的新變數，用於該情況的條件與述句，可以 [shadow](#shadow) 其他變數。
- 有 `|` 的情況不能取出值，例如 `Shape.Circle(_) | Shape.Empty`。
- 每種變體都要有情況，或寫 `_`。帶有 `if` 的情況不一定會執行，所以不算。因此之後加入新的變體時，
  每個還不認得它的 `match` 都是錯誤。

### enum 的文字

`str(x)` 與 `print x` 顯示變體的名稱與它的值，例如 `Rect(2, 3)`，不顯示型別的名稱。不帶值的變體只有名稱。
裡面的 `str` 有引號，`list[byte]` 是數字，[與 `struct` 相同](#struct-的文字)。

### 包含自己的型別

型別可以透過 `enum` 的變體或 list 包含自己，中間也可以經過其他型別。因此樹狀的資料不需要指標：

```zerg
enum Expr {
    Num(int)
    Add(Expr, Expr)
}

fn value(e: Expr) -> int {
    match e {
        Expr.Num(n) => return n
        Expr.Add(a, b) => return value(a) + value(b)
    }
}

fn main() {
    print value(Expr.Add(Expr.Num(1), Expr.Num(2)))    # 3
}
```

```zerg
struct Node {
    name: str
    kids: list[Node]
}

fn main() {
    mut n := Node{name: "a", kids: []}
    n.kids.append(Node{name: "b", kids: []})
    old := n
    n.kids[0].kids.append(n)    # n 的複製
    print len(n.kids[0].kids)   # 1
    print len(old.kids[0].kids) # 0
}
```

- 每個型別都必須有能建立的值：`struct` 需要每個欄位的值，`enum` 需要其中一種變體的值，list 可以是空的，所以不需要任何值。
  因此 `struct` 有自己型別的欄位是錯誤，每種變體都包含自己的 `enum` 也是，除非是透過 list。
- 它與其他值一樣會[複製](#值的複製)。不論樹有多大，花的時間都相同。
- 值不可能包含自己：它在它帶有的所有值之後才建立，而放進 list 的是複製，`n.kids.append(n)` 也一樣。
  因此不會有循環，每個值都[會釋放](#值何時釋放)。
- 值可以有任何深度：建立、複製、比對與釋放都不需要更多 stack。`==`、`!=`、`str(x)` 與 `print x` 則像呼叫自己的函式一樣
  逐層處理，因此值太深而超出 stack 時，程式會中止。

## 值的複製

每個變數、欄位與項目都有自己的值。值放到另一個位置時會複製，連同它帶有的所有內容，不論是什麼型別。
因此修改其中一個，另一個永遠不變：

| 值放到哪裡                                              | 是複本嗎？               |
| ------------------------------------------------------- | ------------------------ |
| 變數，以 `:=` 或 `=`                                    | 是                       |
| 參數，或 `return` 的結果                                | 是                       |
| `struct` 的欄位、list 的項目，或 `enum` 帶有的值        | 是                       |
| `for x in xs` 的 `x`，或 [`match`](#比對-enum) 中的名稱 | 是                       |
| [`&mut` 參數](#mut-參數)                                | 不是，它就是呼叫者的變數 |

賦值、傳入參數與 `return` 都會複製：

```zerg
fn grow(xs: list[int]) -> list[int] {
    mut ys := xs
    ys.append(3)
    return ys
}

fn main() {
    mut a := [1, 2]
    b := a
    a[0] = 9
    print b             # [1, 2]
    print grow(a)       # [9, 2, 3]
    print a             # [9, 2]
}
```

`struct`、list 與 `enum` 帶有的，是建立時所給的值的複本。`append` 與 `insert` 也一樣：

```zerg
struct Cart {
    items: list[int]
}

enum Order {
    Open(list[int])
    Closed
}

fn main() {
    mut xs := [1]
    cart := Cart{items: xs}
    all := [xs, xs]
    order := Order.Open(xs)
    xs.append(2)
    print cart          # (items: [1])
    print all           # [[1], [1]]
    print order         # Open([1])
}
```

迴圈與 `match` 取出的也是複本。因此修改 list 或 `enum`，不影響取出的值：

```zerg
enum Order {
    Open(list[int])
    Closed
}

fn main() {
    mut grid := [[1], [2]]
    for row in grid {
        mut r := row
        r.append(0)
        grid[1] = r
        print row       # [1], [2]
    }
    print grid          # [[1], [2, 0]]

    mut order := Order.Open([1])
    match order {
        Order.Open(items) => {
            order = Order.Closed
            print items # [1]
        }
        Order.Closed => print "closed"
    }
    print order         # Closed
}
```

只有 `&mut` 參數不是複本：

```zerg
fn add(xs: &mut list[int], x: int) -> list[int] {
    xs.append(x)
    return xs           # 複本，與其他結果相同
}

fn main() {
    mut a := [1]
    b := add(a, 2)
    a.append(3)
    print a             # [1, 2, 3]
    print b             # [1, 2]
}
```

複製很大的值也很便宜：在其中一個改變之前，[編譯器讓複本共用內容](architecture.zh-TW.md#值的擁有者)。
對程式來說，差別只在花費的時間與記憶體。

### 值何時釋放

程式從不自己釋放值。釋放發生在固定的位置：

| 值                                       | 何時釋放                                   |
| ---------------------------------------- | ------------------------------------------ |
| 變數或參數的值                           | 所在的區塊結束時；在迴圈中，是每一輪結束時 |
| 被 `=` 取代的值                          | 在該 `=`，求出新的值之後                   |
| 沒有名稱的值，例如 `len(f(x))` 的 `f(x)` | 使用完之後                                 |
| `_ := v` 的值                            | [立刻](#不需要的值)                        |
| `for x in xs` 走訪的 list                | 迴圈結束時                                 |
| `&mut` 參數的值                          | 函式不釋放它：它是呼叫者的變數             |

- `return`、`break` 與 `continue` 會釋放它離開的每個區塊的變數，提早離開時也一樣。`return` 的結果會先求出來。
  `main` 中的 `return` 也是如此，之後程式才結束。
- 釋放一個值，會釋放它帶有的所有內容，但不影響它的其他複本。
- [Runtime exception](#runtime-exception)、失敗的 `assert` 與 `fail` 會立刻結束程式，不會先釋放任何值。
  之後由系統收回它所有的記憶體。
- 釋放值時不會執行程式的任何程式碼，因此只反映在程式使用的記憶體上。

## 模組

| 路徑                       | 來源                                   |
| -------------------------- | -------------------------------------- |
| 以 `pkg:` 開頭             | 目前的 package：主檔案資料夾之下的檔案 |
| 不是上者，且第一段含有 `.` | 遠端 repo，`zerg` 目前還無法讀取       |
| 其他                       | [標準函式庫](#標準函式庫)              |

`import "pkg:a/b"` 的模組名稱是 `b`，`import "pkg:a/b" as c` 的是 `c`。模組是檔案 `a/b.zg`；
[資料夾](#有-modzg-的資料夾) `a/b` 有 `mod.zg` 時，則是 `a/b/mod.zg`。

- 模組只提供 `pub` 的函式、常數，以及 `struct` 與 `enum` 型別給其他檔案。
- 其他檔案能把 `pub struct` 當成型別使用，例如 `fn area(p: shape.Point) -> int`，也能使用
  [它的 `pub` 欄位](#其他檔案的欄位)。
- `pub enum` 的變體隨它一起公開：其他檔案能建立與比對它們，例如 `shape.Shape.Rect(2, 3)`。
- 只有寫了 import 的檔案能使用該模組：除了 `pub import`，import 不會傳遞。
- 路徑的大小寫必須完全相同，在 macOS 與 Linux 都一樣。import 不能形成循環。
- 被引入的檔案可以有 `main`，但不會執行。

### 有 mod.zg 的資料夾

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

- 模組的路徑就是資料夾的路徑，而且只有這一種寫法。沒有路徑以 `mod` 結尾。
- 資料夾是封閉的：外面的檔案只能引入資料夾本身。在它之下任何一層的檔案都算在裡面，互相引入的方式與一般資料夾相同。
  裡面的資料夾可以有自己的 `mod.zg`，這時它對其餘的檔案也是封閉的。
- 主檔案的資料夾就是 package，因此那裡的 `mod.zg` 不封閉任何東西，也沒有檔案能引入它。
- `pub import` 還會以模組自己的名稱公開它，因此不接受 `as`。`mod.zg` 能引入的模組都能公開，包括資料夾外的。
- 模組與 `mod.zg` 的定義共用名稱，與任何檔案相同。

## &mut 參數

函式透過型別前有 `&mut` 的參數，修改呼叫者的變數：

```zerg
fn add_one(x: &mut int) {
    x = x + 1
}

fn add_two(x: &mut int) {
    add_one(x)
    add_one(x)
}

fn main() {
    mut n := 1
    add_two(n)
    print n             # 3
}
```

- `&mut` 屬於參數，不是型別的一部分：`x` 是 `int`。每一種型別的參數都能有它，其他東西都不能有：變數、結果、欄位與項目都不行。
- 引數是能寫在 `=` 左邊的東西：`mut` 變數，或它的欄位或項目，例如 `add_one(p.x)`、`add_one(xs[0])` 與
  `add_one(p.items[0].x)`。只有那個部分會改變。呼叫時不加標示。
- 在函式內，`x` 遵循 `mut` 變數的規則：可以指派、修改它的欄位與項目、用 `append` 等函式改變它、再傳給另一個 `&mut` 參數，
  新的變數也不能 shadow 它。
- `y := x` 仍是[複本](#值的複製)，因此改變 `y` 永遠不會影響呼叫者。
- 所有引數都求值之後，函式才取得該變數。因此對 `f(x: &mut int, y: int)` 而言，`f(n, n)` 的 `y` 是呼叫之前 `n` 的複本。
  `n + g(n)` 會先讀取左邊的 `n`，`g` 才改變它。
- 先執行 `&mut` 參數的引數中的 index，再執行其他引數，最後才找出每個項目：index 超出範圍會 raise
  `list index out of range`。
- 同一次呼叫不能把同一個變數傳給兩個 `&mut` 參數，也不能傳它的兩個部分：`swap(p.x, p.y)` 與 `swap(xs[i], xs[j])`
  都是錯誤，不論 `i` 與 `j` 是什麼。

## return

`return x` 以結果 `x` 結束函式。在沒有結果的函式中，`return` 單獨出現，讓函式提早結束：

```zerg
fn greet(name: str) {
    if name == "" {
        return              # 什麼都不印
    }
    print "Hello, " + name
}
```

- 有結果的函式在每個 `return` 都要給出結果，因此在那裡單獨寫 `return` 是錯誤。沒有結果的函式沒有值可給，
  因此寫 `return x` 是錯誤。
- 沒有結果的函式也會在它的 `}` 結束，因此那裡不需要 `return`。在 `main` 中，`return` 結束程式，exit code 是 0。
- 區塊中寫在 `return` 之後的內容都不會執行，因此在那裡寫述句是錯誤。

## break 與 continue

`break` 結束它外面最內層的迴圈。`continue` 開始該迴圈的下一輪，並重新檢查條件：

```zerg
fn main() {
    mut i := 0
    for i < 10 {
        i = i + 1
        if i == 3 {
            continue        # 沒有 3
        }
        if i == 6 {
            break           # 迴圈在 6 結束
        }
        print i             # 1、2、4、5
    }
}
```

- 在 `for x in xs` 中，下一輪是下一個項目；最後一項之後沒有下一個，迴圈就結束。
- 兩者都是述句，只能寫在 `for` 裡。在 `match` 的情況中，它們作用於 `match` 外面的迴圈。
- 區塊中寫在它們之後的內容都不會執行，因此在那裡寫述句是錯誤。

## print

`print x` 是述句，把 `x` 的文字與換行寫到 stdout：

```zerg
fn main() {
    print "Hello, Zerg!"
    print 7 / 2             # 3.5
    print ""                # an empty line
}
```

- 它接受一個任何型別的值，寫出 `str(x)` 的結果。程式自己的函式不能接受任何型別。
- 文字在下一個述句執行之前就已寫出，因此不論程式如何結束，都不會遺失。寫入失敗時會引發例外，
  例如 `stdout: No space left on device`。

## assert

`assert c` 是述句。`bool` 的 `c` 為 true 時，程式繼續執行；為 false 時，程式在 stderr 說明位置與原因，並以 2
結束，與 [runtime exception](#runtime-exception) 相同：

```zerg
fn add(a: int, b: int) -> int {
    return a + b
}

fn main() {
    assert add(1, 2) == 3   # goes on
    assert add(1, 2) == 4   # exits 2
}
```

```text
math.zg:7:5: assert failed: add(1, 2) == 4
  left:  3
  right: 4
```

- 訊息開頭是 `assert` 所在的檔案、行與欄。檔案從主檔案的資料夾算起，例如 `math.zg` 或 `a/b.zg`，因此不論在哪裡
  build 都相同。
- 接著是原始碼中的條件。條件是比較時，訊息也顯示兩邊的值。每一邊只執行一次，在比較之前。
- 一邊顯示 `str(x)` 的結果，但 `str` 加上引號，並使用字串的 escape，例如 `"a\n"`；`list[byte]` 則顯示它的數字，
  與在其他值之中相同。
- 其他條件，包括比較外面有 `not`、`and`、`or` 或 `( )` 的條件，只顯示原始碼。
- 它不接受自訂訊息。每次 build 都會執行它，無法關閉。

## 模組的測試

名稱以 `_test.zg` 結尾的檔案存放旁邊那個模組的測試，由 `zerg test` 執行：

```zerg
# text.zg
fn first(line: str) -> str {
    return slice(line, 0, 1)
}

# text_test.zg
fn test_first() {
    assert first("ab") == "a"
}

fn test_space() {
    assert first(" ab") == "a"
}
```

```text
$ zerg test
ok    text_test.zg  test_first
FAIL  text_test.zg  test_space
text_test.zg:6:5: assert failed: first(" ab") == "a"
  left:  " "
  right: "a"

1 passed, 1 failed
```

- `text_test.zg` 是模組 `text` 的一部分：它能使用 `text.zg` 的每個名稱，包括沒有 `pub` 的；兩者的定義不能同名。
  它的 import 是自己的。旁邊沒有 `text.zg` 時是錯誤。
- 名稱以 `test` 或 `Test` 開頭的函式是測試，不接受參數，也不回傳。其他函式只是測試的輔助。
- 測試執行到結束就是通過；`assert` 為 false、引發 exception，或被 signal 終止時是失敗。每個測試在自己的 process
  執行，因此其他測試仍會執行。
- 沒有檔案能引入 `_test.zg`；除非直接指定它，`zerg build` 也不會讀取它。

執行哪些檔案與執行的順序，見 [zerg test](architecture.zh-TW.md#zerg-test)。

## Sugar

Sugar 是 Zerg 既有寫法的簡短形式：

| Sugar           | 等同於                  |
| --------------- | ----------------------- |
| `return x if c` | `if c { return x }`     |
| `return if c`   | `if c { return }`       |
| `match`         | 一層包一層的 `if`       |
| `elif b {}`     | `else { if b {} }`      |
| `f"a {x}"`      | `"a " + str(x)`         |
| `for i in a..b` | 計數的 `for`            |
| 情況中的 `a..b` | `_ if x >= a and x < b` |

### return x if c

`return x if c` 先求 `c`，成立時才求 `x`。`c` 不成立時函式會繼續執行，因此它永遠不會結束一條路徑。
這個 `if` 屬於 `return`：不能接在其他述句之後，也沒有 `else`。

在沒有結果的函式中，`return if c` 也一樣：只在 `c` 成立時結束函式。

### elif

`elif` 為 `if` 再加一個條件，在前面的條件都不成立時使用：

```zerg
if n < 0 {
    print "below"
} elif n == 0 {         # } else { if n == 0 {
    print "zero"
} else {
    print "above"
}                       # } }
```

- 條件依序求值，直到第一個成立的為止。只執行它的區塊，之後的條件都不會求值。
- 一個 `if` 可以有任意個 `elif`，最後至多一個 `else`。沒有 `else` 時，可能什麼都不做。
- 有 `else` 而且每個區塊都結束路徑時，整串才結束一條路徑，與有 `else` 的 `if` 相同。
- 每個 `elif` 與它前面的 `}` 在同一行，並比前一個 `if` 或 `elif` 深一[層](errors.zh-TW.md#parser)，因此一串最多約
  100 個條件。
- 沒有 `else if`。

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

- 比對的值只求一次。只執行第一個符合的情況；都不符合時什麼都不做。
- 一種情況是一個或多個以 `|` 分開的值，或代表所有值的 `_`，之後可以有 `if`。`=>` 之後是一個述句或一個區塊。
- 比對的值可以是 `float`、`object`、`struct` 與 list 以外的任何型別。情況可以是整數、字串、rune、byte、`true`、`false`、[範圍](#ab)，
  或常數的名稱，如 `TAB` 或 `lexer.TAB`。名稱永遠不會宣告變數。[`enum`](#比對-enum) 有自己的情況寫法。
- 永遠不會執行的情況是錯誤：已有不帶 `if` 的情況的值，寫法不同也一樣，例如 `10` 與 `0xA`；以及不帶 `if` 的 `_`
  之後的任何情況。
- 有不帶 `if` 的 `_`，或 `true` 與 `false`、或每種變體都有不帶 `if` 的情況時，才涵蓋所有的值。
  只有這時 `match` 才可能結束每條路徑。

### f"{x}"

f-string 是帶有值的文字，寫出來就像它的結果：

| f-string               | 等同於                      |
| ---------------------- | --------------------------- |
| `f"{word} is not mut"` | `str(word) + " is not mut"` |
| `f"line {n + 1}"`      | `"line " + str(n + 1)`      |
| `f"{{{n}}}"`           | `"{" + str(n) + "}"`        |

- 每個 `{}` 裡是一個任何型別的運算式。`{{` 是字元 `{`，`}}` 是 `}`。
- `{}` 裡不能有字串、另一個 f-string 或註解：請先把文字存成變數。rune 與 byte 可以使用。
  因此不必讀取運算式就能找到 token 的結尾。
- 常數可以是 f-string。`import` 與 `match` 的情況不接受 f-string。

### a..b

`a..b` 是從 `a` 到 `b` 的整數，不含 `b`；`a..=b` 則包含 `b`：

```zerg
fn size(first: byte) -> int {
    match first {
        0..=127 => return 1             # _ if first >= 0 and first <= 127 => return 1
        194..=223 => return 2
        _ => return 0
    }
}

fn main() {
    for i in 0..3 {                     # mut next := 0，然後 for next < 3 {
        print i                         # 0, 1, 2
    }
    for b in b'a'..=b'c' {
        print b                         # 97, 98, 99
    }
}
```

- 範圍只能寫在 `for` 述句的 `in` 之後，以及 `match` 的情況中。它不是值，因此不能存成變數。
- `a` 與 `b` 的型別相同，是 `int`、`uint`、`byte` 或 `rune`。和運算子的兩側一樣，數字會採用另一端的型別。
- 在 `for` 中，`a` 與 `b` 是任何運算式，第一輪之前依序各求一次。`i` 永遠不會改變，和 [`for x in xs`](#for-x-in-xs)
  的 `x` 一樣。範圍裡沒有整數時，區塊不會執行。
- `a..=b` 可以到該型別的最大值，不會 overflow。
- 在情況中，`a` 與 `b` 必須直接寫出，如 `1`、`-1`、`0xFF`、`'a'` 或 `b'a'`，不能是常數。沒有整數的範圍是錯誤。
  範圍可以和其他值並列，如 `1 | 5..9`。
- 範圍和它所代表的條件一樣，不算涵蓋任何值。因此必須涵蓋所有值的 `match` 仍要寫 `_`，之後的情況也可以有範圍中的值。

### 新的 sugar

符合以下所有條件才加入新的 sugar，加入它的變更也要把它列進上表：

1. 它等同於 Zerg 既有的一種較長的寫法。
2. 它的行為與該寫法完全相同：以相同的順序執行相同的部分。
3. 真實的程式一再寫出較長的寫法。

## Builtin

builtin 是 `zerg` 的原始碼需要、而 Zerg 無法表達的功能：

| Builtin                                         | 作用                                                             |
| ----------------------------------------------- | ---------------------------------------------------------------- |
| `arg(i: int) -> str`                            | 程式的一個引數，從 0 起算；數量不足時為空                        |
| `program_folder() -> str`                       | 程式所在的資料夾，以 `/` 結尾；找不到時為空                      |
| `file_exists(folder: str, path: str) -> bool`   | `folder` 之下的檔案，大小寫須完全相同；`folder` 可以是空的       |
| `len(s: str) -> int`                            | 位元組數                                                         |
| `len(xs: list[T]) -> int`                       | 項目的數量，適用於任何型別的 list                                |
| `byte_at(s: str, i: int) -> int`                | 一個位元組                                                       |
| `slice(s: str, from: int, to: int) -> str`      | 從 `from` 到 `to`（不含 `to`）的位元組                           |
| `cc(code: str, runtime: str, out: str) -> int`  | 編譯 C；回傳 `cc` 的結束碼，沒有 `cc` 為 127，沒有 runtime 為 -1 |
| `run_c(code: str, runtime: str, i: int) -> int` | 編譯 C、執行它，並以相同的結果結束                               |
| `test_file(path: str) -> str`                   | 對每個測試檔案各繼續執行一次，每次都在自己的 process             |
| `fail(why: str)`                                | 在 stderr 說明原因並以 1 結束                                    |
| `internal_error(why: str)`                      | 在 stderr 印出 `internal error:` 與原因，並以 3 結束             |

C 無法編譯時，`run_c` 不執行任何東西，並回傳與 `cc` 相同的值。程式收到的是從第 `i` 個開始的參數。
其餘規則見 [zerg run](architecture.zh-TW.md#zerg-run)。

`test_file` 回傳位於 `path` 的檔案；`path` 是空的時，則是 [zerg test](architecture.zh-TW.md#zerg-test) 找到的每一個。
程式本身不會繼續執行：它等待、計算測試的數量，然後結束。

## 標準函式庫

`import "io"` 引入標準函式庫的模組，標準函式庫以 Zerg 寫成：

| 模組 | 函式                                  | 作用                                                     |
| ---- | ------------------------------------- | -------------------------------------------------------- |
| `io` | `read_file(path: str) -> str`         | 整個檔案；無法讀取或不是 UTF-8 時引發 runtime exception  |
| `io` | `read_bytes(path: str) -> list[byte]` | 整個檔案，內容完全不變；無法讀取時引發 runtime exception |
| `io` | `write_file(path: str, s: str)`       | 把整個檔案換成 `s`；無法寫入時引發 runtime exception     |

| 模組      | 函式                                        | 作用                                              |
| --------- | ------------------------------------------- | ------------------------------------------------- |
| `strings` | `find(s: str, part: str, from: int) -> int` | 從 `from` 起第一個 `part` 開始的位置，沒有時為 -1 |

```zerg
import "io"

fn size(path: str) -> int {
    return len(io.read_file(path))
}
```

`io.write_file` 換掉整個檔案，否則什麼都不改變：

- 它先寫到檔案旁邊的新資料夾 `.zerg-XXXXXX`，再把寫好的檔案 rename 成目標檔案，因此其他程式不會看到只有一部分的檔案。
  只有終止程式的 signal 會留下該資料夾。
- 連結會保留，寫入的是它指向的檔案。
- 既有的檔案保留它的擁有者、群組與權限；無法保留時引發例外。新檔案的權限由 umask 決定。
- 目標是資料夾或裝置，或使用者不能寫入該檔案或它所在的資料夾時，會引發例外。
- 對系統來說這是一個新檔案：其他 hard link 仍是舊的內容，ACL 不會保留。

`strings.find` 與 `slice` 一樣以位元組計算：

```zerg
import "strings"

fn main() {
    print strings.find("a:b:c", ":", 0)      # 1
    print strings.find("a:b:c", ":", 2)      # 3
    print strings.find("a:b:c", "x", 0)      # -1
}
```

空的 `part` 在 `from` 找到。`from` 小於 0 或大於 `len(s)` 時，引發 `str index out of range`。
