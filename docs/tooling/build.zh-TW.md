# Zerg Build

`zerg build`——C 編譯器在編譯程式降轉出的 C 時，被告知了什麼。屬於[語言參考](../language.zh-TW.md)的一部分。亦有
[English](build.md) 版本。

```sh
zerg build main.zg              # 一個程式，未最佳化：cc 以它的預設等級編譯這份 C
zerg build --release main.zg    # 同一個程式，C 以 -O2 編譯
zerg build -g main.zg           # 加上除錯資訊，讓除錯器停在 .zg 的某一行
zerg build db.zg -l sqlite3     # 連結一個外部 binding 呼叫的 C 函式庫
```

`-l`、`-L`、`--framework` 與入口旁的 vendored `.c` 是連結輸入，只有 `--emit bin` 接受它們：
[連結 C 函式庫](../runtime/ffi.zh-TW.md#連結-c-函式庫)說明每一項交給連結的形式，以及為什麼由建置、而非 binding
模組，來指名函式庫。

## 最佳化

預設 build 不傳任何最佳化旗標，所以 cc 以它自己的預設 `-O0` 編譯。每個 gate 跑的就是這種 build，每個停止點也是在
這種 build 中定位的；沒有 `--release` 的 build 一如既往。

`--release` 在每一個編譯 C 的呼叫上加上 **`-O2`**：程式的各個單元與 runtime 的單元都是。它不改動其他旗標。
`-fno-omit-frame-pointer` 在兩種 build 中都開著，因為 runtime 停止時沿著 frame pointer 往回走，找出所在的 `.zg`
敘述，而 `-O2` 否則可以自由地省略它們。`--release` 與 `-g` 可以並用：一個帶除錯資訊的最佳化程式。

其他都不調整。release build 不要求 `-march=native`、`-ffast-math` 或連結時最佳化：第一個把二進位檔綁在建置它的
機器上，第二個改變浮點數算出的結果。

### 向量化

Zerg **沒有向量型別，也沒有 intrinsic**：迴圈由 cc 在 `-O2` 向量化，與用 C 寫的同一個迴圈一樣。這成立是因為計數
迴圈降轉成的正是 C 會寫出的迴圈——[它證明的索引檢查](../code/collections.zh-TW.md#迴圈證明的檢查)已經去掉，剩下的
是對 list 自身 buffer 的算術。對兩個 `list[float]` 的 dot product 以 `--release` 建置，跑得和在旁邊編譯的同一個
C 函式一樣快；`make vectorize` 守住這個比值。

迴圈算的是什麼，決定了 cc 能對它做什麼，Zerg 與 C 皆然：

- **浮點數的總和依序相加。** `s = s + xs[i] * ys[i]` 可以一次乘好幾個元素，但每個乘積是一個接一個加到 `s`
  上：IEEE-754 加法沒有結合律，重新排序會改變答案。沒有 `-ffast-math` 的 C 也受同樣的順序約束，而 release
  build 不傳這個旗標。
- **受檢查的 `+` 或 `*` 是每個元素一個分支。** `int` 算術會引發 `OverflowError`，一個可能停在任何元素的迴圈
  不會被向量化。環繞的 `+%` 與 `*%` 算出 C 無號算術算出的值，它們的迴圈與 C 的降轉方式相同。

需要更多的 kernel——重新結合的總和、明確的 lane、特定目標的指令——用 C 寫，透過
[binding](../runtime/ffi.zh-TW.md#buffer) 呼叫，binding 把 list 自身的儲存空間借給 C；放在進入點旁的 vendored
`.c` 由同一個 cc 以同樣的旗標編譯。可攜的向量型別不在語言之中：加入它是另一個型別系統的決定，而它會降轉成 GCC
與 Clang 共有的向量擴充，而不是一個函式庫。

## 建置快取

編譯出的目的檔快取在 `ZERG_CACHE` 底下，每個都以其 C、編譯它的編譯器、以及編譯它所用的每個旗標的摘要命名。
`-O2` 是其中一個旗標，所以 release 目的檔與未最佳化的目的檔名稱不同：兩種 build 都不會讀回另一種產生的目的檔，在兩
者之間切換時，已為所要求的 build 快取的東西一個也不重新編譯。預設 build 的旗標與以往相同，所以它已快取的目的檔名
稱不變。
