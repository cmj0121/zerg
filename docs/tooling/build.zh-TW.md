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

## 建置快取

編譯出的目的檔快取在 `ZERG_CACHE` 底下，每個都以其 C、編譯它的編譯器、以及編譯它所用的每個旗標的摘要命名。
`-O2` 是其中一個旗標，所以 release 目的檔與未最佳化的目的檔名稱不同：兩種 build 都不會讀回另一種產生的目的檔，在兩
者之間切換時，已為所要求的 build 快取的東西一個也不重新編譯。預設 build 的旗標與以往相同，所以它已快取的目的檔名
稱不變。
