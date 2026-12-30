---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# 警告

[English](lint.md) | 繁體中文

本文譯自 [lint.md](lint.md)；兩者不一致時，以英文版為準。

`zerg lint` 指出 `zerg build` 接受，但容易讀錯或寫得太長的程式碼。`zerg build` 不顯示任何警告。

```sh
zerg lint main.zg
```

它讀取 `main.zg` 與它以 `pkg:` import 的每個檔案，但不警告標準函式庫中的任何程式碼。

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

1. 它先檢查整個程式。有錯誤時，顯示的訊息與 exit code 都和 `zerg build` 相同，而且沒有警告。
2. 它找出每個檔案的每則警告，不會在第一則停下。一個檔案排在它 import 的所有檔案之後，同一個檔案的警告依原始碼的順序。
3. 它把警告寫到 stderr，每則的格式都與[拒絕](errors.zh-TW.md#所有拒絕的約定)相同。最後一行是總結：幾則警告、在幾個檔案，
   以及每個代碼各有幾則，例如 `3 warnings in 2 files: L201 2, L301 1`。

| Exit code | 意思                                                        |
| --------- | ----------------------------------------------------------- |
| 0         | 沒有警告，也沒有輸出                                        |
| 1         | 至少有一則警告，或程式被拒絕                                |
| 2 與 3    | 與 [`zerg build`](architecture.zh-TW.md#呼叫-c-編譯器) 相同 |

沒有任何方法能關閉警告：沒有設定檔、沒有選項，也沒有註解可以做到。請照 `help` 的寫法修改程式碼。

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

| 代碼   | 規則                 | 訊息                              |
| ------ | -------------------- | --------------------------------- |
| `L301` | `/` 的兩邊不都是整數 | `/ of two integers gives a float` |

### L301

`/` 一定得到 `float`，兩個整數也一樣，而許多語言在這時會捨去小數。所以程式碼要寫明是哪一種：

| 寫法                  | 得到什麼                                   |
| --------------------- | ------------------------------------------ |
| `a // b`              | 整數，[向下取整](language.zh-TW.md#運算子) |
| `float(a) / float(b)` | 與 `a / b` 相同的 `float`                  |

兩個整數之間的每個 `/` 都有一則警告，不論是哪種整數型別，兩個數字之間也一樣，例如 `1 / 2`。`/` 的一邊是 `float` 時，
另一邊也是 `float`，所以沒有警告。
