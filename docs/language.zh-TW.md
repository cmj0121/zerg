---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# Zerg 語言

[English](language.md) | 繁體中文

本文譯自 [language.md](language.md)；兩者不一致時，以英文版為準。

Zerg 程式的意義。語法在 [`GRAMMAR`](../GRAMMAR)，編譯器拒絕的內容在 [errors.zh-TW.md](errors.zh-TW.md)。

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

## 有 mod.zg 的資料夾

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

## Shadow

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

- `make install` 把標準函式庫放在 `lib/zerg/std`。`zerg` 尋找它的方式與 [runtime](architecture.zh-TW.md#呼叫-c-編譯器) 相同：從自己的資料夾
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
