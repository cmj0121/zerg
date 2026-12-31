---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# 沒有 sugar 的 Zerg

[English](desugar.md) | 繁體中文

本文譯自 [desugar.md](desugar.md)；兩者不一致時，以英文版為準。

`zerg desugar` 把每個檔案改寫成沒有 [sugar](language.zh-TW.md#sugar) 的程式，讓任何人都能看到 sugar 代表的程式碼。
程式的行為與改寫前相同。

```sh
zerg desugar main.zg lexer.zg
```

它就地修改檔案，而且沒有任何選項能關閉某一條規則。

## 規則

語言的每種 sugar 都有一條規則；有 sugar 沒有規則時，`make desugar` 會失敗：

| Sugar           | 改寫成                                        |
| --------------- | --------------------------------------------- |
| `return x if c` | [包住 `return` 的 `if`](#return-x-if-c)       |
| `return if c`   | [同上，但沒有值](#return-x-if-c)              |
| `match`         | [每種情況是前一種的 `else` 中的 `if`](#match) |
| `elif b {}`     | [`else` 中的 `if`](#elif)                     |
| `f"a {x}"`      | [以 `+` 連接文字與每個值的 `str`](#fx)        |
| `for i in a..b` | [計數的 `for`](#for-i-in-ab)                  |
| 情況中的 `a..b` | [兩個比較](#match)                            |

[比對 `enum` 的 `match`](language.zh-TW.md#比對-enum) 不是 sugar，所以維持原樣，只改寫情況裡面的內容。

### return x if c

`return x if c` 改寫成：

```zerg
if c {
    return x
}
```

`return` 後面的註解移到 `if` 的上一行。

### elif

`if a {} elif b {} else {}` 改寫成：

```zerg
if a {
} else {
    if b {
    } else {
    }
}
```

### match

```zerg
match next() {
    TAB => return "tab"
    10 | 13 => return "line"
    0..32 if strict => return "control"
    _ => return "other"
}
```

改寫成：

```zerg
value := next()
if value == TAB {
    return "tab"
} else {
    if value == 10 or value == 13 {
        return "line"
    } else {
        if value >= 0 and value < 32 and strict {
            return "control"
        } else {
            return "other"
        }
    }
}
```

- 比對的值只求一次，存入新的變數。值只是一個名稱，而且沒有情況的 `if` 呼叫函式時，條件直接使用該名稱，
  因為兩種情況之間沒有東西會改變它。
- 沒有情況比較這個值時就丟棄它，如 `_ := next()`。
- 最後的 `_` 是 `else`。`bool` 的兩個值都有情況時，最後一種情況也是 `else`，因為這種 `match` 可能結束每條路徑。
- 只有 `_` 的 `match` 改寫成該情況的述句。它們宣告變數，而且 `match` 不是區塊的最後一個述句時，
  放進 `if true {}`。
- 情況上方的註解，以及情況的區塊的 `}` 後面的註解，移到它的 `if` 上方。

### f"{x}"

| f-string               | 改寫成                      |
| ---------------------- | --------------------------- |
| `f"line {n + 1}"`      | `"line " + str(n + 1)`      |
| `f"{{{n}}}"`           | `"{" + str(n) + "}"`        |
| `f"{n}"`               | `str(n)`                    |
| `s + f"{n}!"`          | `s + (str(n) + "!")`        |
| `f"{n}!" + s == other` | `str(n) + "!" + s == other` |

旁邊的運算子只會取得其中一部分時，加上 `( )`。

### for i in a..b

`for i in a..b { f(i) }` 改寫成：

```zerg
bounds := [a, b]
mut next := bounds[0]
for next < bounds[1] {
    i := next
    next = next + 1
    f(i)
}
```

`for i in 0..=9 { f(i) }` 改寫成：

```zerg
mut next := 0
mut more := next <= 9
for more {
    i := next
    more = next < 9
    if more {
        next = next + 1
    }
    f(i)
}
```

- `a` 與 `b` 依序各求一次。list 讓兩者的型別相同，與範圍一樣。直接寫出的兩個數字、兩個 rune 或兩個 byte 不需要 list。
- 下一個數字在迴圈的述句之前求出，所以 `continue` 不會跳過它。使用 `..=` 時，還有下一個數字才求，所以不會溢位。

## 新的名稱

新的變數名為 `value`、`bounds`、`next` 或 `more`，之後是 `value2`、`value3`，依此類推。它的名稱不會是檔案已使用的名稱，
也不會是旁邊的測試檔案使用的名稱；改寫測試檔案時，則不會是旁邊的模組使用的名稱。

## zerg desugar 做什麼

1. 讀取每個檔案並檢查語法。違反語法的檔案會被拒絕，與 [`zerg fmt`](format.zh-TW.md) 相同，而且不修改任何檔案。
   它不檢查其他事項，所以只有 `zerg` 能建出的程式才保證意義不變。
2. 以 `zerg fmt` 的[風格](format.zh-TW.md)寫出每個檔案，並保留所有註解。再執行一次，內容不變；執行 `zerg fmt` 也不變。
3. 只在內容改變時寫入檔案，而且如 `io.write_file` 一樣，不是整個寫入，就是完全不寫。

`match` 的每種情況與每個 `elif` 都比前一個深一層，而程式最多 [100 層](errors.zh-TW.md#parser)。
會超過的檔案以 `E114` 拒絕，指出檔案中的位置，而且不修改任何檔案。

結束代碼與 `zerg fmt` 相同。
