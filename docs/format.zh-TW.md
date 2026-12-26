---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# Zerg 的風格

[English](format.md) | 繁體中文

本文譯自 [format.md](format.md)；兩者不一致時，以英文版為準。

`zerg fmt` 把每個檔案寫成 Zerg 唯一的風格，所以沒有人需要選擇或爭論風格。沒有任何選項或註解能改變它。

```sh
zerg fmt main.zg lexer.zg
zerg fmt --check main.zg lexer.zg    # 不修改，只說出來
```

## 風格

| 項目             | 風格                                                           |
| ---------------- | -------------------------------------------------------------- |
| 縮排             | 外面每有一層區塊就一個 tab                                     |
| 空格             | 運算子兩側各一個，`,` 與 `:` 後面一個；`( )` 與 `[ ]` 內側沒有 |
| 空的區塊         | `{}`                                                           |
| 函式之間         | 剛好一行空白                                                   |
| 區塊內的空白行   | 保留，連續多行縮成一行；區塊開頭與結尾的刪除                   |
| 獨佔一行的註解   | 與所在區塊的縮排相同                                           |
| 程式碼後面的註解 | 前面兩個空格，不與其他行對齊                                   |
| 檔案結尾         | 剛好一個換行                                                   |

這裡以四個空格顯示一個 tab：

```zerg
import "io"

const LIMIT := 9

# Prints the first numbers.
fn main() {
    mut i := 0
    for i < LIMIT {
        print -i * 2  # a value of any type
    }
    p := Point{x: 1, y: f(2)}
    if p.x == 1 {}
}
```

### 空格

同一行的兩個 token 之間有一個空格，但以下沒有：

- `(`、`[` 與 `.` 之後，以及 `)`、`]`、`,`、`:` 與 `.` 之前；
- 只有一邊的 `-` 或 `~` 之後：也就是它前面不是名稱、值、`)`、`]` 或 `}`；
- 名稱後面的 `(` 之前，也就是呼叫；以及名稱、值、`)`、`]` 或 `list` 後面的 `[` 之前；
- 建立 struct 時 `{` 與 `}` 的兩側，如 `Point{x: 1}`，以及 `{}` 的中間。

區塊的 `{` 前面有一個空格。`{` 在以下情況是區塊：緊接在 case 的 `=>` 之後；或者不在 `( )`、`[ ]` 與同一行其他 `{`
之內，而且所在的述句或定義以 `fn`、`pub`、`struct`、`enum`、`if`、`for`、`match` 或 `}` 開頭。其他的 `{` 都是建立
struct。

### 行

- 每一行保留它的 token：述句只在一行上，所以 `zerg fmt` 從不拆行。它只合併沒有內容的區塊，讓它在開啟它的那一行寫成
  `{}`。
- 檔案開頭的空白行，以及連續多行的空白行，都會刪除。
- 函式前後各有一行空白，除非它在檔案的開頭或結尾。緊接在函式上方的註解屬於該函式，所以空白行放在註解上方。
- 註解刪除行尾的空白；其餘文字不變。

### import

import 分成三組，依序排列，兩組之間有一行空白，組內沒有空白行：

```zerg
import "strings"

import "github.com/cmj0121/zloc/text"

import "pkg:lexer"
import "pkg:parser"
```

- 三組是[模組的來源](language.zh-TW.md#模組)：標準函式庫、遠端 repository 與 `pkg:`。`pub import` 放在它的路徑
  所屬的那一組。
- 組內的 import 依路徑逐 byte 排序。
- 緊接在 import 上方的註解跟著它移動，它後方的註解也一樣。兩個 import 之間的註解，都跟著後面那個 import。
- 檔案開頭的註解，例如 license，留在原位。

import 不執行任何程式碼，所以它們的順序不改變程式的行為。

## zerg fmt 做什麼

1. 讀取每個檔案並檢查語法。違反語法的檔案會像 `zerg` 一樣被拒絕，並顯示[原始碼的那一行](errors.zh-TW.md)，而且
   不修改任何檔案。型別錯誤不是語法錯誤，所以這種檔案也會排版。
2. 排版每個檔案。前後的 token 與註解相同，只有空區塊內的換行與 import 的順序除外；不相同時是 internal error。
3. 只有內容改變時才寫入檔案，像 `io.write_file` 一樣整個寫入或完全不變。

對已排版的檔案再排版，不會有任何改變。結束碼與 `zerg` 相同：1 是檔案被拒絕，2 是檔案無法讀寫，3 是 internal error。

## zerg fmt --check

`zerg fmt --check` 不修改任何檔案：它只說出 `zerg fmt` 會修改哪些檔案。CI 用它檢查 `src/compiler`。

```sh
zerg fmt --check src/compiler/*.zg
```

所有檔案都已排版時，它沒有輸出，並以 exit 0 結束。否則它逐行印出沒有排版的檔案，再在 stderr 寫出排版它們的指令，並以
exit 1 結束：

```text
src/compiler/a.zg
run zerg fmt src/compiler/a.zg to format them
```

違反語法的檔案會像 `zerg fmt` 一樣被拒絕。

`zerg fmt` 不拆長行，也不刪除多餘的 `( )`，因為那會改變 token。
