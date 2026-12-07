# Zerg 標準函式庫（Standard Library）

[English](stdlib.md) | 繁體中文

隨附的**標準函式庫套件**——以 `import "<name>"` 取得（絕非 ambient；唯一例外是 `print` 關鍵字）。Zerg 是
**zero external dependency，like Go**：每個套件都是站在自帶 runtime 上的**純 Zerg**——邏輯在語言裡，只有不可再壓縮的
syscall／硬體 leaf 在 C runtime（見 [`src/runtime`](../../src/runtime/README.md) 與 [zero-dependency 原則](ffi.zh-TW.md)）。
這裡沒有任何一個綁第三方庫。

編譯器直接提供、**免** import 的函式，見 [內建函式（Built-in Functions）](builtins.zh-TW.md)。

**一個 module 的 suite 就放在它旁邊**——`src/stdlib/strings_test.zg` 緊鄰 `strings.zg`——那正是
[模組、套件與程式](package.zh-TW.md) 所描述的白箱擺法，也讓每一對自成一個 package。`zerg test src/stdlib` 會跑
全部，`zerg test src/stdlib/strings.zg` 跑其中一個。

## 模組註解裡可執行的範例

`pub` 函式的註解可以帶範例：在它的 `##` 註解裡寫成一組 fenced block——運算式放 ` ```zerg `，它印出什麼放
` ```output `。`make stdlib-test` 會**編譯並執行**每一組，再把實際輸出與寫下的輸出 diff，所以範例是一個被檢查的
主張，而不是一段寫下來的話；而 `zerg doc` 會把同一段註解讀回來——`zerg doc strings` 印出一個模組的完整文件，
`zerg doc strings.split` 印出單一宣告。

`##` 那一行是**讀者**的文字，`#` 那一行是**維護者**的，逐行區分，這正是 `GRAMMAR` 畫的那條界線：`##` 是文件
註解，而 _any other `#` begins an ordinary line comment_。這裡每個模組都這樣寫——呼叫者需要知道的寫成 `##`，
程式碼為什麼長這樣則留在 `#`。`zerg doc` 印出 `##` 那幾行；`zerg doc --all` 兩者都印
（[文件工具](../tooling/doc.zh-TW.md#讀者的文字與維護者的)）。

````text
## ```zerg
## strings.index_of("日本語", "本")
## ```
## ```output
## 3
## ```
````

> **` ```output ` 的行尾不能是空白。** 本倉庫自己的 pre-commit hook 會裁掉行尾空白，而且就在**新增該範例的那一次
> commit** 裡裁掉——所以一個最後一個字元本來就該是空白的 output block，會被無聲改寫成範例根本不會產生的樣子，
> 範例從真變成假，且沒有留下任何痕跡。`trim_left` 就是發現這件事的案例。
>
> 解法是讓**運算式**本身以一個看得見的終止符收尾——`strings.trim_left("  hi  ") + "|"`，輸出就是 `hi  |`——
> 並在測試套件裡用同樣的形式斷言，讓兩邊一致。不要試著把該檔案排除在 hook 之外：檔案裡其他每一行都應該被裁，
> 而一個需要行尾空白的範例，讀者的眼睛同樣看不見它。

## 套件

| 套件                  | Import             | 提供                                   |
| --------------------- | ------------------ | -------------------------------------- |
| [`io`](#io)           | `import "io"`      | 標準串流輸出，以及整檔讀／寫           |
| [`fs`](#fs)           | `import "fs"`      | 檔案系統結構——存在與否、刪除           |
| [`os`](#os)           | `import "os"`      | 環境變數讀寫、程序結束、目標平台／架構 |
| [`strings`](#strings) | `import "strings"` | 內建 `str` 上的文字工具                |
| [`ascii`](#ascii)     | `import "ascii"`   | tokeniser 用的單位元組 ASCII 分類      |
| [`strconv`](#strconv) | `import "strconv"` | 任意 base 的數字文字轉換               |
| [`unicode`](#unicode) | `import "unicode"` | Unicode 字母、數字與空白的表           |
| [`regex`](#regex)     | `import "regex"`   | UTF-8 上的正規表示式，線性時間         |
| [`json`](#json)       | `import "json"`    | JSON 的讀與寫,只有一份跳脫實作         |
| [`log`](#log)         | `import "log"`     | 結構化 logging,寫成鏈式 builder        |
| [`time`](#time)       | `import "time"`    | 時鐘，以及以 channel 呈現的 timer      |
| [`math`](#math)       | `import "math"`    | 數值輔助與純 Zerg transcendentals      |
| [`rand`](#rand)       | `import "rand"`    | 確定性、非密碼學的產生器               |
| [`sort`](#sort)       | `import "sort"`    | 穩定排序，以及清單中最大的 k 個        |
| [`heap`](#heap)       | `import "heap"`    | binary heap，即優先佇列                |
| [`sha256`](#sha256)   | `import "sha256"`  | FIPS 180-4 摘要,用來命名與驗完整性     |
| [`codec`](#codec)     | `import "codec"`   | `#[derive(Encode, Decode)]` 的線上格式 |
| [`net`](#net)         | `import "net"`     | TCP 連線，即 `io` 的 Reader 與 Writer  |
| [`cli`](#cli)         | `import "cli"`     | 宣告式的命令列，以及它算繪的 help      |
| [`atomic`](#atomic)   | `import "atomic"`  | 安全的共享可變原語                     |
| [`ffi`](#ffi)         | `import "ffi"`     | 在 `unsafe` 分組裡綁定 C 函式庫的符號  |
| [`testing`](#testing) | `import "testing"` | `#[test]` 要而語言不給的東西           |

## `io`

讀寫外部世界。寫入回 `Result[nil]`（失敗是一個值）；整檔操作失敗 raise `IOError`，`guard { … }` 可降級成
`Result`。完整的 `Reader` / `Writer` 串流表面規範於 [Process 與 I/O](io.zh-TW.md)，但**尚未**實作——以下是已接線的
leaf。

| 函式                                      | 摘要                                       |
| ----------------------------------------- | ------------------------------------------ |
| `write(s: str) -> Result[nil]`            | 把 `s` 寫到 stdout，無結尾換行             |
| `println(s: str) -> Result[nil]`          | 把 `s` 寫到 stdout，含結尾換行             |
| `ewrite(s: str) -> Result[nil]`           | 把 `s` 寫到 stderr，無結尾換行             |
| `eprintln(s: str) -> Result[nil]`         | 把 `s` 寫到 stderr，含結尾換行             |
| `write_int(n: int) -> Result[nil]`        | 把 `n` 的十進位文字寫到 stdout             |
| `read_file(path: str) -> list[byte]`      | 讀整個檔案的位元組（raise `IOError`）      |
| `read_stdin() -> list[byte]`              | 讀取整個標準輸入（fd 0）至 EOF             |
| `write_file(path: str, data: list[byte])` | 建立/截斷並寫入整個檔案（raise `IOError`） |

## `fs`

檔案系統**結構**——檔案的*內容*用 `io.read_file` / `io.write_file`。

| 函式                                   | 摘要                                  |
| -------------------------------------- | ------------------------------------- |
| `exists(path: str) -> bool`            | `path` 是否存在檔案或目錄             |
| `remove(path: str)`                    | 刪除檔案（raise `IOError`；僅限檔案） |
| `map(path: str) -> Result[list[byte]]` | 以映射而非讀取取得檔案的位元組        |

`map` 回答一個普通的 `list[byte]`，它的 buffer 就是檔案自己的 page，因此大型輸入——模型權重、壓縮檔、資料庫——
從不複製進 heap。檔案不存在或無法讀取是 `IOError`。這些位元組屬於檔案：不可變 binding 會讀到別的程序做的改變，
`b := a` 共用它，slice 則是快照（[`mut` 是寫入權限](../core/memory.zh-TW.md#mut-是寫入權限不是穩定性保證)）。
經 `mut` binding 的寫入永遠不會回到檔案。持有期間被截短的檔案，會在下一次讀到結尾之後時 raise `IOError`，
`guard {}` 可以捕捉。無法映射的來源——pipe、特殊檔或空檔——改為讀取，回答型別相同。

## `os`

程序與平台資訊。`platform` / `arch` 在**編譯期**決定，因此指的是 binary 建置的目標。程式自己的引數由
`fn main(args: list[str])` 取得，不在這裡。`run` 啟動另一個程序並等它——argv 直接交給 OS，沒有 shell 也沒有
pipe，回來的是 exit status（死於信號時為 128+信號，無法執行時為 127）。`command` 是同一種啟動、但把子行程的三個
串流接上 **pipe**：它回答的是一個 `Proc` 而不是狀態碼，也就是 [Process 與 I/O](io.zh-TW.md) 那些命令字面量 desugar
成的東西。

| 函式                            | 摘要                                           |
| ------------------------------- | ---------------------------------------------- |
| `env(key: str) -> str?`         | 環境變數的值，未設為 `nil`                     |
| `set_env(key: str, value: str)` | 把 `key` 設為 `value`，取代原有的值            |
| `del_env(key: str) -> bool`     | 移除 `key`；回答它原本**在不在**               |
| `exit(code: int)`               | 以 `code` 結束程序（不返回）                   |
| `run(argv: list[str])`          | 跑 `argv[0]`（找 PATH）並等待，`-> int` 狀態碼 |
| `command(argv: list[str])`      | 帶三個 pipe 啟動它，`-> Proc`；不等待          |
| `platform() -> str`             | 目標 OS——`"linux"`、`"darwin"`、`"windows"`、… |
| `arch() -> str`                 | 目標 CPU——`"arm64"`、`"x86_64"`、…             |
| `isatty(fd: int) -> bool`       | 這個描述子是不是終端機（0 入、1 出、2 錯）     |

這三個環境函式就是
[`xxx` / `set_xxx` / `del_xxx`](../code/functions.zh-TW.md#命名一個屬性與它的兩種寫入) 三件套：`env` 讀、
`set_env` 寫、`del_env` 移除。**`del_env` 回答那個 key 原本在不在**，而這正是呼叫端無法自己查出來的一件事——先
`env` 再 `del_env` 是兩次詢問，中間有一個窗口，而 C 的 `unsetenv` 不論如何都回報成功。**`set_env` 在主機不接受的
名字上 raise `ValueError`**（空的、或含有 `=`）；`del_env` 則是 **total** 的，因為一個不可能存在的名字本來就沒被
設過，`false` 是真的答案而不是缺席的答案。

> **在啟動時設好環境，在任何 coroutine 被 spawn 之前。** 這不是慣例——這是這兩個函式**唯一**安全的用法，因為它們
> 改動的是 **C runtime 的狀態，而不是這個語言的**。POSIX 的 `environ` 上沒有鎖：`setenv` 可能重新配置整個陣列並
> 釋放舊的，而 `getenv` 交回的是指進去的指標，所以一次寫入與另一個 coroutine 的 `os.env` 相撞，就是 libc 內部的
> use-after-free。Zerg 會跑真正的 OS worker 執行緒（[Coroutine](../code/coroutine.zh-TW.md)），兩個 coroutine
> 常常就是兩條執行緒，因此「在我機器上會動」什麼也證明不了。
>
> 這讓它與 [`log`](#log) 記載的共享狀態危害**在類別上就不同**：logger 的那個 cell 是本專案自己的狀態，總有一天
> 一個 atomic 可以關掉那個競爭；而 `environ` 不是我們的，這裡做再多也無法讓它安全。沒有什麼修正可以等，只有一個
> 該呼叫它的時機。
>
> 編譯器**不會**強制它，而且也無法誠實地強制：workers 在 `main` 的第一行之前就存在了，所以一條以「到目前為止有沒有
> spawn 過」為準的規則，會在一個已經有十六條執行緒的程序裡回報安全，也會在每一個 `#[test]` 裡拒絕這個寫入（一個
> test 就是一個 coroutine）。

**`isatty` 只關於裝置，別無其他。** 用它來挑**算繪方式**——在終端機上加色、進 pipe 就不加——而永遠不要用它挑
**格式**；[`log`](#log) 走的正是這條線，也說明了為什麼。沒有開啟的描述子不是終端機，所以它回 `false` 而不是
raise；它是 total 的,這在「abort 等於為了跳脫碼而死」的路徑上很重要。

## `strings`

內建 `str` 上的文字工具。每個函式先把 str 解碼成位元組、在位元組層級運算、再重組回 `str`——無外部綁定。位元組層級
搜尋是 **UTF-8 正確**的（UTF-8 自我同步，合法的 needle 只會在 code-point 邊界匹配）；`index_of` 回傳**位元組**
offset，與 Go 的 `strings.Index` 一致。大小寫折疊**僅限 ASCII**——非 ASCII 位元組原樣通過。空的 `split` 分隔字串、
或負的 `repeat` 次數，會 raise `ValueError`。

| 函式                                   | 摘要                                                      |
| -------------------------------------- | --------------------------------------------------------- |
| `has_prefix(s: str, prefix: str)`      | `s` 是否以 `prefix` 開頭（`-> bool`）                     |
| `has_suffix(s: str, suffix: str)`      | `s` 是否以 `suffix` 結尾（`-> bool`）                     |
| `contains(s: str, sub: str) -> bool`   | `sub` 是否出現在 `s` 中                                   |
| `index_of(s: str, sub: str) -> int`    | 首個 `sub` 的位元組 offset，找不到回 `-1`                 |
| `split(s: str, sep: str) -> list[str]` | 各 `sep` 之間的片段（N 個 sep → N+1 片段）                |
| `join(parts: list[str], sep: str)`     | 以 `sep` 串接 `parts`（`-> str`）                         |
| `repeat(s: str, count: int) -> str`    | 把 `s` 串接 `count` 次                                    |
| `trim(s: str) -> str`                  | 去除前後的 ASCII 空白                                     |
| `to_upper(s: str) -> str`              | 把 ASCII 小寫字母折成大寫                                 |
| `to_lower(s: str) -> str`              | 把 ASCII 大寫字母折成小寫                                 |
| `count(s: str, sub: str) -> int`       | `sub` 的非重疊出現次數                                    |
| `replace(s: str, old: str, new: str)`  | 把每個 `old` 換成 `new`                                   |
| `trim_prefix(s: str, prefix: str)`     | 去掉一個前綴 `prefix`，否則原樣                           |
| `trim_suffix(s: str, suffix: str)`     | 去掉一個後綴 `suffix`，否則原樣                           |
| `fields(s: str) -> list[str]`          | 依空白區段切分，無空片段                                  |
| `last_index_of(s: str, sub: str)`      | **最後**一個 `sub` 的位元組 offset，否則 `-1`（`-> int`） |
| `trim_left(s: str) -> str`             | 只去除前導的 ASCII 空白                                   |
| `trim_right(s: str) -> str`            | 只去除尾端的 ASCII 空白                                   |
| `equal_fold(a: str, b: str) -> bool`   | 忽略 ASCII 大小寫的相等，不另建字串                       |
| `pad_start(s, width: int, fill: str)`  | 左側補到至少 `width` 個位元組（`-> str`）                 |
| `pad_end(s, width: int, fill: str)`    | 右側補到至少 `width` 個位元組（`-> str`）                 |

`count` 與 `replace` 對空的 needle raise `ValueError`，與 `split` 一致。`pad_start` / `pad_end` 對不是恰好一個
位元組的 `fill` raise `ValueError`——多位元組的填充字元無法落在位元組寬度上而不把一個 code point 切成兩半——而
`s` 已達該寬度時原樣回傳。`fill` 在**檢查寬度之前**先被驗證，所以即使這次呼叫根本不會補任何東西，壞的 `fill`
一樣被拒。

空的 needle 是**找得到**而不是找不到，位置在各函式搜尋的那一端：`index_of` 答 `0`、`contains` 答 `true`、
`last_index_of` 答字串的位元組長度——最後一個空 needle 就在最末一個位元組之後。拒絕它的是 `split`、`count`
與 `replace` 三個，理由是零寬度的匹配永遠不會讓它們前進。

## `ascii`

單位元組 **ASCII** 分類——tokenise ASCII 原始碼的誠實工具（此處 byte ≥ 128 一律不算字母／數字／空白）。述詞集
對應 C 的 `<ctype.h>`；`fold_upper` / `fold_lower` 是 `strings` 大小寫折疊的單位元組版本；`digit_val` / `hex_val`
把數字位元組映成其值（否則 `-1`），供手寫數字掃描。每個函式都是純值運算——不配置記憶體。

| 函式                          | 摘要                                               |
| ----------------------------- | -------------------------------------------------- |
| `is_digit(b: byte) -> bool`   | `b` 是否為 `'0'..'9'`                              |
| `is_alpha(b: byte) -> bool`   | `b` 是否為 `'A'..'Z'` 或 `'a'..'z'`                |
| `is_alnum(b: byte) -> bool`   | `b` 是否為字母或十進位數字                         |
| `is_hex_digit(b: byte)`       | `b` 是否為 `'0'..'9'` / `'a'..'f'` / `'A'..'F'`    |
| `is_upper(b: byte) -> bool`   | `b` 是否為 `'A'..'Z'`                              |
| `is_lower(b: byte) -> bool`   | `b` 是否為 `'a'..'z'`                              |
| `is_space(b: byte) -> bool`   | `b` 是否為 ASCII 空白（tab..CR、space）——C isspace |
| `fold_upper(b: byte) -> byte` | 把 ASCII 小寫字母折成大寫（否則原樣）              |
| `fold_lower(b: byte) -> byte` | 把 ASCII 大寫字母折成小寫（否則原樣）              |
| `digit_val(b: byte) -> int`   | 十進位數字的值 `0..9`，否則 `-1`                   |
| `hex_val(b: byte) -> int`     | 十六進位數字（不分大小寫）的值 `0..15`，否則 `-1`  |

## `strconv`

任意 **base** 2..36 的數字文字轉換（數字為 `'0'..'9'` 接 `'a'..'z'`，輸入不分大小寫）——這是內建轉換未涵蓋的
層：`int(s)` / `uint(s)` / `float(s)` 只解析十進位、`str(n)` 只輸出十進位。用來手動讀 `0x…` / `0b…` 字面量或
輸出 hex dump。base 非法、位數超出 base、或字串格式錯誤 raise `ValueError`；目標型別的 overflow 本階段**不**另行
診斷（請解析有界文字）。

| 函式                                    | 摘要                                    |
| --------------------------------------- | --------------------------------------- |
| `parse_int(s: str, base: int) -> int`   | `base` 的有號整數，可帶 `+`/`-`         |
| `parse_uint(s: str, base: int) -> uint` | `base` 的無號整數（可填滿最高位）       |
| `to_string(n: int, base: int) -> str`   | 以 `base` 輸出 `n`，小寫，INT_MIN-safe  |
| `parse_bool(s: str) -> bool`            | `"true"` / `"false"`，否則 `ValueError` |

## `unicode`

一個 code point 具有的 Unicode 屬性，給需要分類 ASCII 以外文字的呼叫端——`regex` 的 `\p{L}`、`\p{N}` 與 `\s`
就是從這裡回答的。這些表是生成的，不是手寫的：`scripts/gen-unicode.go` 從 Go 工具鏈自己的 `unicode` 套件讀出，
寫成 `src/stdlib/unicode.zg`，所以資料屬於 repository 本身，編譯出的程式以 Zerg 原始碼的形式帶著它，建置與執行時
都不抓取任何東西。`version()` 說出這些表生成自哪個 Unicode 版本（目前是 17.0.0）。

| 函式                              | 摘要                                                 |
| --------------------------------- | ---------------------------------------------------- |
| `is_letter(r: rune) -> bool`      | general category L —— Lu、Ll、Lt、Lm、Lo             |
| `is_number(r: rune) -> bool`      | general category N —— Nd、Nl、No（含 `٣`、`Ⅻ`、`½`） |
| `is_white_space(r: rune) -> bool` | White_Space 屬性（含 U+00A0、U+3000 等）             |
| `version() -> str`                | 這些表的 Unicode 版本                                |

用 `GOWORK=off go run scripts/gen-unicode.go > src/stdlib/unicode.zg` 重新生成這個模組；版本隨執行它的 Go 工具鏈
而變。

## `regex`

UTF-8 文字上的正規表示式，**線性時間**。pattern 編譯成 Pike VM 的程式（Thompson NFA，thread 依優先序保存），
所以一次搜尋的成本至多是文字長度乘以程式長度：`(a*)*b` 對一長串 `a` 是一次線性掃描，而不是 backtracking 引擎
那種指數級的走法。選出的 match 仍是 backtracking 引擎會選的那個——**leftmost-first**，與 Perl、Python、Go
相同——所以為它們寫的 pattern 在這裡意思不變。

它在 **code point** 上比對（`.` 是一個字元，不是一個 byte），回答的每個 offset 都是 str 裡的 **byte** offset，
與 `strings.index_of` 相同。它是為 BPE tokenizer 的 pre-tokenizer 寫的：merge 之前以 GPT-2 或 Llama 3 的
pattern 切分文字；兩者都照原樣編譯。

| 成員                                         | 摘要                                       |
| -------------------------------------------- | ------------------------------------------ |
| `compile(pattern: str) -> Regex`             | 編譯一次；拒絕時 raise 具名的 `ValueError` |
| `Regex.is_match(s: str) -> bool`             | pattern 是否在 `s` 的任何位置相符          |
| `Regex.find(s: str) -> Span?`                | 最左 match 的 byte 範圍，或 `nil`          |
| `Regex.find_all(s: str) -> list[str]`        | 每個不重疊 match 的文字                    |
| `Regex.find_all_spans(s: str) -> list[Span]` | 那些 match 各自的 byte 範圍                |
| `Span`、`.start`、`.end`                     | byte 範圍 `[start, end)`                   |

語法是 Perl 語法中線性引擎能回答的那部分：

| 形式                                     | 意義                                       |
| ---------------------------------------- | ------------------------------------------ |
| `.`                                      | `\n` 以外的任何字元                        |
| `[abc]` `[a-z]` `[^…]`                   | 字元類、範圍、否定的字元類                 |
| `\d` `\w` / `\D` `\W`                    | ASCII 數字、ASCII 單字字元，及其否定       |
| `\s` / `\S`                              | Unicode White_Space，及其否定              |
| `\p{L}` `\p{N}` `\pL` `\pN` / `\P{…}`    | Unicode general category L 或 N，及其否定  |
| `\n` `\r` `\t` `\f` `\v` `\xHH` `\x{H…}` | 控制字元、以十六進位寫的 code point        |
| `*` `+` `?` `{n}` `{n,}` `{n,m}`         | 重複，後面加 `?` 成為 lazy                 |
| `\|` `(…)` `(?:…)`                       | 選擇與分組——分組不擷取                     |
| `(?i)` `(?i:…)`                          | ASCII 大小寫摺疊，作用到分組結尾或分組之內 |
| `^` `$`                                  | 文字的開頭與結尾                           |
| `(?=X)` `(?!X)`                          | lookahead，其中 `X` 是一個字元或字元類     |

lookahead 限於**一個字元**，因為這讓它只是看一個位置——GPT-2 的 `\s+(?!\S)` 就是它存在的理由。引擎無法在線性
時間回答的——backreference、lookbehind、較長的 lookahead——在 `compile` 時以 `ValueError` **具名拒絕**，表中沒
列出的其他形式也一樣（`\b`、具名分組、`\p{Lu}` 及本模組沒有表的其他類別）。計次重複會展開成本體的副本，所以
次數超過 1000、或程式超過 100000 個指令，也會被拒絕——分組巢狀超過 20 層亦然，這是 coroutine 固定大小的
stack 讓 parser 能走到的深度。

`find_all` 依循 Go 的 `FindAll`：緊接在前一個 match 結尾處的空 match 會被略過，所以 `a*` 對 `"baaa"` 回答 `""`
與 `"aaa"`。每次搜尋對它讀過的文字是線性的；pattern 編譯一次，其 `Regex` 可重複用於任意次數的搜尋。

## `json`

JSON 的讀與寫。它**刻意只有一份實作**:language server 與 logger 都會寫 JSON,而兩份跳脫實作會漂移——會漂移的
那一份,正好是沒人在讀 transcript 的那一份。在它有第二個呼叫者之前,它住在 `src/compiler/lsp/json.zg`。

一個值是 `Val`,而 object 是 **`list[Field]`** 而不是 map。list 會保留欄位被放進去的順序,所以輸出的位元組只是
值的函數——這正是讓 transcript 可以 diff、讓 log 行可以 grep 的性質。`Val` 的 variant 從外面拿得到——enum 的 variant 本來就
拿得到——而這個模組仍然要求進去走 constructor、出來走 accessor,讓呼叫端寫的是它的意思,而不是一個得自己維持
正確的 tag。沒有 `fields()`:
`list[Field]` 不是 variant,所以呼叫端自己寫 `mut fs: list[json.Field] = []`。

| 函式                                                    | 摘要                                          |
| ------------------------------------------------------- | --------------------------------------------- |
| `encode(v: Val) -> str`                                 | 值寫成 JSON 文字——單行,欄位照原順序           |
| `decode(s: str) -> Val`                                 | JSON 文字讀成值;格式錯誤會 **raise**          |
| `get(v: Val, key: str) -> Val`                          | `key` 上的值,不存在則 `Null`                  |
| `walk(v, a, b) -> Val` / `walk3(v, a, b, c)`            | 一次走兩層或三層 key                          |
| `has(v: Val, key: str) -> bool`                         | 存在,而且不是 `null`                          |
| `as_str` / `as_int` / `as_float` / `as_list`            | 裡面的東西,否則 `""` / `0` / `0.0` / `[]`     |
| `is_null(v: Val) -> bool`                               | 這個值是 JSON `null`                          |
| `null()` / `of_str` / `of_float` / `of_list` / `of_obj` | 建一個 `Val`                                  |
| `put(fs, k, v)` / `put_str` / `put_int` / `put_float`   | 往 `list[Field]` 追加一個欄位;另有 `put_bool` |

**accessor 都是 TOTAL 的。** 跟數字要字串會得到 `""`,跟非 object 要 key 會得到 `Null`——這對「輸入來自另一個
程式」是刻意的:形狀不對的欄位應該得到預設值與一個回覆,而不是一個把整個 session 帶走的 abort。真正致命的缺欄位,
呼叫端自己問 `has`。有一個後果要知道:key 存在但值是 `null` 會被讀成**不存在**,因為 `has` 是寫在 `get` 上的。

**數字依寫法是 `Int` 或 `Float`。** 有小數或指數就是 `Float`——`decode("1.5")`、`decode("1e3")`——只有一串數字
則仍是 `Int`。`as_float` 把 `Int` 讀成同一個數,因為 JSON 的 `1` 與 `1.0` 是同一個值;`Float` 的 `as_int` 是預設值
`0`。超出 float 範圍的數字會 raise,而不是回答一個無限大。`encode` 用 15、16、17 位數中最少、且讀回仍是同一個
float 的寫法輸出 `Float`,整數值保留 `.0` 好讓它再 decode 回 `Float`,遇到 NaN 或無限大則 raise,因為 JSON
沒有對應的 token。

**`encode` 只跳脫 JSON 保留的東西。** 兩個分隔符、五個短跳脫,以及 `0x20` 以下的控制位元組寫成 `\u00XX`。
`0x20` 以上一律原樣通過,這正是 UTF-8 得以原封不動的原因:多位元組的碼點本來就是合法的 JSON 文字。所以先
`decode` 再 `encode` 不是逐位元組相同——`"\u00e9"` 會變回那個字元——而先 `encode` 再 `decode` 是穩定的。

## `sha256`

FIPS 180-4 規範的 SHA-256,以純 Zerg 寫成、只用 `uint` 與位元運算子——沒有 libcrypto,也沒有 runtime leaf。
`zerg build` 用它為每一個被快取的 object 命名。

| 函式                           | 摘要                         |
| ------------------------------ | ---------------------------- |
| `sum(data: list[byte])`        | 32 bytes 的摘要              |
| `hex(data: list[byte]) -> str` | 同一個摘要,64 個小寫十六進位 |

它**不是 constant-time**,也不宣稱是。用它來「以內容為某個東西命名」、察覺檔案變了、或當 cache key;不要用它
檢查密碼。`make sha256` 拿標準的 known-answer vectors 與系統工具(隨機輸入)來釘它——oracle 對它無效,因為兩個
編譯器跑的是同一份原始碼。

## `codec`

derive 出的 `Encode` 寫出、derive 出的 `Decode` 讀回的線上格式——位元組列見 [Derive 與預設行為](../core/derive.zh-TW.md)。
derive 其中任一個 spec 的檔案要 import 這個模組。`Encode` 是 `fn encode(mut &out: Encoder)`,`Decode` 是
`fn This.decode(mut &src: Decoder) -> Result[This]`。

| 成員                                   | 說明                                                 |
| -------------------------------------- | ---------------------------------------------------- |
| `Encoder()`、`.bytes`                  | 目前已寫出的位元組                                   |
| `Decoder(bytes)`、`.at`、`remaining()` | 位元組上的游標,以及還剩多少                          |
| `advance(n) -> Result[int]`            | 跳過 `n` 個位元組而不複製;回答它們開始的位置         |
| `count() -> Result[int]`               | `str` 或 `list` 的個數,對照剩餘位元組檢查            |
| `presence() -> Result[bool]`           | optional 的 `00`/`01` 位元組                         |
| `x.encode(out)`、`T.decode(src)`       | 一列,`int` `uint` `float` `bool` `byte` `str` 也一樣 |

每個 primitive 的列都是這裡的一個 `impl Encode` 與 `impl Decode`,所以 `int.decode(src)?` 讀出一個 `int`。
每次讀取都回傳 `Result`,所以過短或格式錯誤的輸入是一個值,絕不是 abort。

## `net`

TCP 連線，撥出的或接受的。位址是數字 IPv4 位址加一個 port，沒有主機名稱查詢。不論哪一端建立，`Conn` 都是
`io.Reader` 也是 `io.Writer`。`Conn` 或 `Listener` 的副本共用同一個 socket，只關一次——由 `release()` 或最後
持有者的 scope 退出，看哪個先到。

| 成員                                         | 說明                                              |
| -------------------------------------------- | ------------------------------------------------- |
| `dial(host: str, port: int) -> Result[Conn]` | 連到 `host:port`                                  |
| `Conn.read_bytes(n: uint)`                   | 至多 `n` 個位元組，等到至少一個抵達；空的就是 EOF |
| `Conn.write(bytes: list[byte])`              | 送出每一個位元組，回傳個數                        |
| `Conn.release()`                             | 對每個副本關閉；第二次呼叫什麼都不做              |
| `listen(host: str, port: int)`               | 綁定並監聽，回傳 `Result[Listener]`               |
| `Listener.port`                              | 綁定的 port——要求 0 時是 OS 挑的那個              |
| `Listener.accept() -> Result[Conn]`          | 撥到它的下一條連線                                |
| `Listener.release()`                         | 對每個副本停止監聽；已接受的連線不受影響          |

每個失敗都是 `Result` 裡的 `IOError`，絕不是 abort：連線被拒、host 不是數字 IPv4 位址、port 超出 0..65535 或已被
綁定、對端 reset，以及 `release()` 之後的讀、寫或 accept。訊息寫出操作與原因——`dial 127.0.0.1:1: connection refused`。
`read_bytes(0)` 是 `ValueError`，不碰 socket：它的空答案分不出是不是串流結束。

等待會 park coroutine：沒東西可讀的讀、socket 還收不下的寫、進行中的連線、沒人撥入的 accept，都把 worker 讓給
其他 coroutine，直到 socket 就緒；沒有 `spawn` 的程式就原地等待。park 在 socket 上的等待不算 deadlock
（[Coroutine 與 Channel](../code/coroutine.zh-TW.md)）。

## `log`

結構化 logging，寫成一條**鏈式 builder**：

```zerg
import "log"

fn main() {
    path := "lexer.zg"
    n := 42
    log.info().str("file", path).int("line", n).msg("compiling")
}
```

builder 是**這個語言**留下來的形狀——沒有 varargs、沒有 `any`、沒有 generic struct，每一件都在 `src/stdlib/log.zg`
裡交代過——它同時也是**延遲求值**的答案：等級關掉時 `log.debug()` 回傳一個**死的** entry，什麼都不格式化、什麼都不
配置，因為呼叫端交出的是有型別的值，而不是自己先組好的字串。還是要付的是**引數的求值**，那是 Zerg 在呼叫之前就會
做的事。這正是 `enabled` 必須公開的原因：

```zerg
import "log"

fn expensive() -> str {
    return "the whole state, rendered"
}

fn main() {
    if log.enabled(log.Level.DEBUG) {
        log.debug().str("dump", expensive()).msg("state")
    }
}
```

### 兩個介面

有一個**全域 logger**，用一個函式設定、不需要任何管線；也有一個**建構子**讓你自己持有並傳遞。它們不是兩份實作：
全域的那個**就是**一個 instance，放在這個模組自己的 cell 裡——所以每個欄位方法、每次等級判斷、每個 writer 都只存在一份。

| 函式                                   | 摘要                                          |
| -------------------------------------- | --------------------------------------------- |
| `new() -> Logger`                      | 依環境設定、寫到標準錯誤的 logger             |
| `install(lg: Logger)`                  | 換掉全域 logger——唯一的一次變更               |
| `parse_level(s: str) -> Level?`        | 依名字（`debug`）讀一個等級，不認得就是 `nil` |
| `enabled(lvl: Level) -> bool`          | 全域在 `lvl` 會不會寫                         |
| `at_level(lvl)`、`trace()` … `fatal()` | 在全域 logger 上開始一行——六個等級都有        |
| `to_stderr() -> Sink`                  | 預設目的地——每行一次 write 到 fd 2            |
| `to_chan(ch: chan[str]) -> Sink`       | 每一行寫完後當成值送進 channel                |
| `spec Sink { fn write(line: str) }`    | 一個目的地——`Stderr` 與 `Chan` 實作它         |

`Logger` 有 `level(l)`、`format(f)`、`colour(on)`、`to(sk)`、`with_str(k, v)`、`with_int(k, v)` 與
`enabled(l)`，每一個都回傳**複本**——交給元件的 logger 沒辦法反過來改呼叫者的——再加上 `at_level(l)` 與等級方法。
`Entry` 有 `str`、`int`、`bool`、`dur`、`err`，以及終結用的 `msg`。

**沒有 `Logger.debug()`，原因是一條語言規則。** `display` 與 `debug` 是每個值都有的兩種算繪
（見 [Formatting](format.zh-TW.md)），所以叫這兩個名字的方法必須回傳「這個值顯示成的 `str`」——`E3059` 會拒絕一個叫
`debug` 的等級方法。這條規則只管**方法**，所以上面那個自由函式 `log.debug()` 用的就是等級本來的名字、而且被接受；
在 instance 上第六個等級寫成 `lg.at_level(log.Level.DEBUG)`。它叫 `at_level` 而不是 `at`、`parse_level` 而不是
`parse`，是因為光一個 `at` 或 `parse` 說不出它在哪個等級、剖析什麼——這些名字是選的，不是被逼的。它們曾經是被逼
的：`pub` 名字過去是全程式唯一的，所以自由的 `pub at` 會撞上編譯器自己那個 module 私有的 `at`，而那已經不成立了
（#92）。

**只有一個會改狀態的函式，而且它收下一整個 logger。** `set_level` / `set_format` / `set_colour` / `set_sink`
這一家是被**刪掉**而不是改名的：模組本來就有四個純 builder，所以那些 setter 只是把同一件事再說一次，順便把共享狀態
改了四次——而一次就夠。

```zerg
import "log"

fn main() {
    log.install(log.new().level(log.Level.DEBUG).format(log.Format.JSON))
}
```

它叫 `install` 而不是 `level`，因為 `level` 已經表示*衍生一個在這個等級的 logger*，而同一個詞不能在 instance 上是純的、
在模組上卻有副作用。`enabled` 之所以兩邊都有，正是因為它兩邊的意思一樣。

**沒有 `current()`。** 從已安裝的 logger 衍生會讀起來像「執行中重新設定」，而這個 cell 還不適合那樣用
（見[設定是啟動時的動作](#設定是啟動時的動作)）。要還原預設就是 `log.install(log.new())`——cell 在宣告處就是用同一個
公開建構子初始化的，所以不需要把它讀回來，測試套件也正是靠這一點把自己隔離開。

**`log.Logger()` 造出的與 `log.new()` 完全相同。** 每個欄位都帶預設值（module 私有欄位必須帶，`E4045`），
所以 `Logger()` 不管模組願不願意都存在，而因為 `log` 沒有把它宣告成 `#[sealed]`
（[Decorator](../core/decorators.zh-TW.md)），struct 字面值在其型別可見的地方
都能寫。從外面建構時會略去私有欄位，所以由它們的宣告決定：預設值**就是**環境變數，由 `log` 自己的私有 const 讀取，
而 `new` 就是一行 `return Logger()`。不存在會默默忽略環境變數的第二個建構子，`scripts/log-check.sh` 也讓兩者的答案一致。

### 設定是啟動時的動作

全域 logger 住在標準函式庫唯一一個 module 層級的 `unsafe { … }` group 裡，完整的 pattern 就寫在 `log.zg` 那個 group
上方——這裡只是摘要。語言本身把關的是四條規則裡的第一條，而且只有那一條：group 之外的頂層 `mut` 是 `E3056`，
group 之內的 `pub` 是 `E4046`——那是同一條規則的兩個代碼。所以「用函式設定」不是建議做法，而是語言允許的唯一做法；
形狀的其餘部分由讀這個模組原始碼的 `scripts/log-check.sh` 把關。

它的代價，不打折地說：`Logger` 帶著一個 `list` 與一個 `Sink`，所以安裝一個是好幾次機器寫入而不是一次，而在 `install`
執行期間發生的讀取就是 data race。**規則是啟動時設定一次、由單一 coroutine 設定，然後只讀**——這是一條規則，不是保證。
需要在程式執行中改變的東西，答案是 `log.new()`：instance 是值，而交給元件的值不會跟任何人競爭。安裝兩次是合法的，
最後一次贏，而且沒有任何地方會說出來。

### 等級

`TRACE` `DEBUG` `INFO` `WARN` `ERROR` `FATAL` 與 `OFF`，是一個 **enum** 的 variant，而不是它們原本的 `int` 常數：
`E3038` 會擋下把 `int` 放進 `Level` 的位置、也會擋下把 `Level` 放進 `int` 的位置，`E3045` 擋下拿 variant 跟數字比較，
而每個算繪函式都是**窮盡的 `match`**，所以新增一個等級就不可能不替它排序、命名、上色——`E4019` 會指名被忘掉的那一條
arm。`int` 版本連 `log.new().level(99)` 都收，只印出空白，兩次都什麼也不說。

**`OFF` 根本不在那個順序裡。** 它是「什麼都不收」的門檻：設到它的 logger 什麼都不寫，包括寫*在* `OFF` 上的那一行。
順序本身是一個私有函式，而 enum 的宣告順序刻意**不是**契約——模組裡沒有任何地方讀 discriminant，所以把 variant
依字母排序不會改變任何程式過濾掉什麼。

**`ZERG_LOG_LEVEL` 決定等級，依名字。** 是 `ZERG_LOG_LEVEL=debug`，永遠不是 `=1`：數字會把模組拒絕查閱的
discriminant 釘死。不認得的名字就是 `INFO`，理由跟不認得的 `ZERG_LOG` 就是 `pretty` 一樣。`log.parse_level(s)`
是同一個讀取器，公開出來給有自己旗標的程式用。

`fatal` 寫完它那一行之後**以 1 結束程式**。它不是 panic——Zerg 用 `raise` 說那件事，而一個跟 error taxonomy 競爭的
logger 會讓程式有兩種互不相干的結束方式。而且**即使在那一行不會被寫出的等級**它也照樣結束：把 logger 調安靜改變的是
「回報了什麼」，永遠不是「做了什麼」。

### 一行就是一次 write

整行（含換行）交給單一一次 `__zrt_write`。這不是細節：`zrt_report` 曾經把 prefix 與訊息拆成兩次 write，而一支壓力測試
在 24000 行裡找到 **830 行**帶著另一種 kind 的訊息。`scripts/log-check.sh` 是靠**讀原始碼**釘住它的：剛好一個
`io.ewrite(line)`、沒有 `eprintln`（那是兩次 write）。它**不是**用壓力測試釘住的，而且說明了原因：同一支腳本曾把
`emit` 改成兩次 write，24 條 coroutine 寫 12000 行也撕不出來——coroutine 是協作式的，兩次相鄰的 write 之間沒有
停泊點。那支程式仍然會跑，只負責它能負責的宣稱：每一行都到了，而且是完整的。

不加引號就有歧義的值——空字串，或帶有空白、引號、反斜線、`=`、控制字元的——會走 `json.encode`，也就是這棵樹裡唯一的
跳脫實作。所以值裡的換行是被跳脫而不是被寫出來的，一筆記錄仍然是一行。

### 兩種格式，以及各由什麼決定

**預設是 `pretty`**，而除了 `Logger.format` 之外，只有 `ZERG_LOG=json` 會換掉它。這跟預設是 JSON 的 zerolog 不同，
理由是另一端坐著誰：一支沒被設定過的程式，就是有人正在跑的那一支。

```console
$ ./myprog
2026-08-15T10:22:31Z INF compiling  file=a.zg line=12

$ ZERG_LOG=json ./myprog
{"t":"2026-08-15T10:22:31Z","l":"info","msg":"compiling","file":"a.zg","line":12}
```

**顏色跟著 `isatty`，格式不跟。** 顏色是一種算繪——它關於裝置，而「這是不是一個裝置」正是
[`os.isatty`](#os) 回答的問題，所以在終端機上有顏色、進 pipe 就沒有。格式是一個關於「這輸出是給誰看的」的語意
選擇，而一支「輸出被重導時形狀就會變」的程式，它的 log 沒辦法用同一種方式讀第二次。`NO_COLOR` 會蓋過終端機，
而且是靠它的**存在**——任何值都算，包括空字串。`ZERG_LOG` 認不得的值一律當 `pretty`，而不是報錯：一個因為變數
拼錯就不肯啟動的 logger，會為了一件跟它無關的事把程式帶走。

只有**等級**會上色。那是讀的人在掃視的欄位，而替訊息或值上色會跟它們本身的內容打架。JSON 行則完全不上色——
在一個給機器 parse 的欄位裡放跳脫碼是損毀，不是裝飾。

JSON 行是透過 [`json`](#json) 組出來的，不是手工拼的。它固定的三個 key——`t`、`l`、`msg`——依這個順序排在最前面。

### 目的地

`Sink` 是一個 **spec**，一個目的地就是實作它的型別——這個模組出貨的兩個是 `Stderr` 與 `Chan`。它本來是一個 struct、
只有一個 `chan[str]?` 欄位被當成 mode 旗標用，而這一頁自己寫過原因：spec 不能當一個值的型別。現在可以了（0.4.0），
所以第三個目的地就是多一個 struct 加一個 `impl`，而 `emit` 是一次分派、裡面沒有任何問句。`to_chan` 是讓 logger 可測的
關鍵——`write(2)` 寫出去就讀不回來了，所以這個模組自己的 suite 是把那些位元組收下來斷言的。channel sink 需要事先有
足夠的容量，因為送進滿的 channel 會把送出的 coroutine 停住。

## `time`

時鐘、日曆與 timer。`now` 是日期；`monotonic` 只有作為**差值**（經過時間）才有意義，且永不倒退。**timer 就是一條
channel**——`after` 與 `ticker` 回傳 receive-only channel，所以對它們的一條 `select` arm 就是 timeout 或一次 tick，
不需要任何新語法（見 [Coroutines](../code/coroutine.zh-TW.md)）。duration 的單位是**奈秒**，與 `monotonic` 的讀數
同單位；`<= 0` 的 duration 會立刻觸發。

| 函式                       | 摘要                                           |
| -------------------------- | ---------------------------------------------- |
| `now() -> int`             | 牆鐘時間，Unix epoch 起算的整數秒              |
| `monotonic() -> int`       | 單調時鐘讀數（奈秒；請取差值）                 |
| `utc(t: int) -> Date`      | 把 Unix 秒數拆成 UTC 的日曆欄位                |
| `rfc3339(t: int) -> str`   | 同一個時刻，寫成 `2025-08-15T10:22:31Z`        |
| `duration(ns: int) -> str` | 人讀得懂的奈秒數——`1.5s`、`250ms`              |
| `after(d) -> <-chan[int]`  | `d` 奈秒過後送出一個值，僅一次                 |
| `ticker(d) -> <-chan[int]` | 每 `d` 奈秒送出一個值；channel 只裝**一** tick |

**`Date` 只有 UTC**，這是決定而不是缺口：本地時間需要時區資料庫，那是一個 host 上的檔案，而 zero-external-dependency
的 stdlib 不會去讀它。欄位是 `year`、`month`（1..12）、`day`（1..31）、`hour`、`minute`、`second`。轉換用的是
civil-from-days 演算法——精確、沒有月份表、沒有閏年分支——而且**1970 之前也對**，因為 Zerg 的除法朝負無窮取整
（`-1 / 86400` 是 `-1`，不是 `0`），取模的正負號跟著除數走。

`rfc3339` 只有秒的精度，因為 `now()` 就只有這麼多。年份落在 `0000`–`9999` 之外時，有幾位就印幾位、負數帶一個前導
`-`——那**已經不是 RFC 3339**，而之所以優於截斷，是因為差這麼遠的時鐘是一個「讀的人必須看得見」的 bug。

`duration` 會挑「還留得下整數部分」的最大單位（`s`、`ms`、`µs`、`ns`），再給最多三位小數、去掉尾端的零，而且是
**截斷不是四捨五入**——所以讀起來低於某個門檻的 duration，真的就低於它。最大單位是秒：沒有分鐘，因為 `1.5m` 會被
讀成 milli 什麼的。

送出的值是 **timer 觸發當下的 monotonic 讀數**，不是佔位符：一次 tick 可能比它觸發的時刻晚任意久才送達，而這個讀數
正是「在乎的接收者」用來判斷自己遲了多少的依據。接收者跟不上的 `ticker` 會**停在 send 上**、而不是把 tick 排隊起來，
所以慢的 consumer 是讓 ticker 變慢，而不是累積一個永遠追不完的 backlog。

**成本，以及唯一缺的那件事。** 每一個活著的 timer 都是**一條帶著自己 256KB stack 的 coroutine**，所以放在迴圈裡
的 `after` 會每一輪配置一個。而且**沒有 stop**：一次 sleep 無法取消，所以 `ticker` 的 coroutine 會活到程式結束
——請把它放在程式頂端，不要放在迴圈裡。

## `math`

primitive 上的數值輔助，加上**純 Zerg** transcendentals（數值演算法，絕非綁 libm）。domain 錯誤（如 `sqrt` 負數）
會 raise `ValueError`，`guard` 可降級。

| 函式                                  | 摘要                                       |
| ------------------------------------- | ------------------------------------------ |
| `abs(x: int) -> int`                  | 整數絕對值                                 |
| `fabs(x: float) -> float`             | 浮點絕對值                                 |
| `min(a: int, b: int) -> int`          | 兩整數的較小者                             |
| `max(a: int, b: int) -> int`          | 兩整數的較大者                             |
| `sqrt(x: float) -> float`             | 平方根（Newton's method）；負數 raise      |
| `pow(base: float, exp: int) -> float` | 整數指數（by squaring）                    |
| `trunc(x: float) -> int`              | 去掉小數部分，朝零                         |
| `floor(x: float) -> int`              | 不大於 `x` 的最大整數                      |
| `ceil(x: float) -> int`               | 不小於 `x` 的最小整數                      |
| `round(x: float) -> int`              | 最近整數，逢半朝遠離零                     |
| `pi() -> float`                       | π（以函式提供；grammar 無 value constant） |
| `e() -> float`                        | 尤拉數                                     |
| `inf() -> float`                      | 正無限大                                   |
| `nan() -> float`                      | quiet NaN，與自己不相等                    |
| `ldexp(m: float, e: int) -> float`    | `m * 2^e`，只捨入一次；溢位得 ±無限大      |
| `exp(x: float) -> float`              | `e^x`；溢位得 +無限大，下溢得 0            |
| `log(x: float) -> float`              | 自然對數；`log(0)` 是 -無限大              |
| `tanh(x: float) -> float`             | 雙曲正切，值域 `[-1, 1]`                   |
| `sin(x: float) -> float`              | 正弦，以弧度計                             |
| `cos(x: float) -> float`              | 餘弦，以弧度計                             |
| `erf(x: float) -> float`              | 誤差函數，值域 `[-1, 1]`                   |

**取整的那四個回答一個 `int`，而那正是它們存在的理由。** `float` 上的 `int(x)` 被拒絕——丟掉小數是一個決定，而
且有四個都說得通的答案（見[型別](../core/types.zh-TW.md)）——所以這四個就是做出那個決定的動詞。一個回傳
`float` 的動詞，會讓呼叫端手上仍握著那個它本來就是為了完成而呼叫動詞的轉換。一個 `int` 裝不下的量會 raise
`OverflowError`，和其他每一個會失敗的轉換一樣可以用 `guard` 降級。

**`ldexp` 從不 raise。** float 溢位是無限大、下溢是零（見[型別](../core/types.zh-TW.md)），所以太大的結果是
±無限大，太小的是帶 `m` 符號的零；±0、±無限大與 NaN 原樣通過。它只捨入一次，subnormal 結果也一樣，這正是
decode 緊縮 IEEE 格式所需要的。

**transcendentals 是純 Zerg，這是定案（[#510](https://github.com/cmj0121/zerg/issues/510)）。** libm 較快，
但綁定它會是 stdlib 第一個外部呼叫，而 Zerg 是 zero dependency（見 [FFI](ffi.zh-TW.md)）。所以
`exp`、`log`、`tanh`、`sin`、`cos` 與 `erf` 是以 Zerg 寫成的 fdlibm 演算法與係數，精度是以 **ulp**（最後一位
的單位）陳述的上限：

| 函式                              | 誤差上限   |
| --------------------------------- | ---------- |
| `exp`、`log`、`sin`、`cos`、`erf` | 小於 1 ulp |
| `tanh`                            | 小於 2 ulp |

`sin` 與 `cos` 以參數需要的 2/π 位元數，把參數對 π/2 精確地取餘，所以 `sin(1e300)` 和 `sin(1.0)` 守同一個
上限。特殊值依 IEEE 754：NaN 進就 NaN 出；`exp(-inf)` 是 0，`log(+inf)` 是 +無限大，`tanh` 與 `erf` 在
±無限大趨於 ±1，`sin` 與 `cos` 對無限大回 NaN。`exp`、`tanh`、`sin` 與 `erf` 保留零的符號，subnormal 參數
或結果都照算，絕不 flush 成零。`log` 負數會 raise `ValueError`，和 `sqrt` 一樣。

## `rand`

快速、確定性、**非密碼學**的產生器（xorshift64\*）。狀態是呼叫者持有的一個 `uint`；每次抽取都透過 `mut &`
就地推進——無隱藏 global。**不適用**金鑰或 token。

| 函式                                                     | 摘要                               |
| -------------------------------------------------------- | ---------------------------------- |
| `seed(n: uint) -> uint`                                  | 由種子建立產生器狀態               |
| `next(mut &g: uint) -> uint`                             | 就地推進 `g`，回傳下一個值         |
| `below(mut &g: uint, n: int) -> int`                     | 推進 `g`，回傳 `[0, n)` 的值       |
| `uniform(mut &g: uint) -> float`                         | 推進 `g`，回傳 `[0, 1)` 的 `float` |
| `categorical(mut &g: uint, weights: list[float]) -> int` | 推進 `g`，回傳依權重抽出的索引     |

```text
mut g := rand.seed(42)
x := rand.next(g)        # g 推進
d := rand.below(g, 6)    # g 推進；d 落在 [0, 6)
u := rand.uniform(g)     # g 推進；u 落在 [0, 1)
k := rand.categorical(g, [1.0, 0.0, 3.0])   # g 推進；k 是 0 或 2，2 的機率是 0 的三倍
```

`uniform` 取一次 `next` 的高 53 位元再乘以 2^-53，因此每個答案都可精確表示，且永遠不會是 `1.0`。
`categorical` 取一次 `uniform`，以 `weights[i] / sum(weights)` 的機率回答索引 `i`；
權重總和不必為一，權重為零的類別永遠不會被抽中。每個函式取用的抽取次數固定，所以程式的序列只由種子決定。
空清單、負的或 `NaN` 權重、總和為零或非有限值，都會 raise `ValueError`。

## `sort`

就地穩定排序，以及最大 k 個的部分選取。每個排序都是**穩定的**——比較相等的元素保持原有順序——並透過
`mut &` 接收清單，所以呼叫者的綁定必須是 `mut`。

| 函式                                                                    | 摘要                                 |
| ----------------------------------------------------------------------- | ------------------------------------ |
| `sort[T: Ord](mut &xs: list[T])`                                        | 依 `T` 的 `Ord` 遞增                 |
| `sort_by_key[T, K: Ord](mut &xs: list[T], key: fn(T) -> K)`             | 依 `key(x)` 遞增，每個元素只呼叫一次 |
| `sort_by[T](mut &xs: list[T], less: fn(T, T) -> bool)`                  | 依嚴格順序；`a > b` 即遞減           |
| `top_k[T: Ord](xs: list[T], k: int) -> list[int]`                       | 最大 k 個的索引，由大到小            |
| `top_k_by[T](xs: list[T], k: int, less: fn(T, T) -> bool) -> list[int]` | 在嚴格順序下的 `top_k`               |

```text
mut xs := [5, 1, 8, 3, 2]
sort.sort(xs)                                      # [1, 2, 3, 5, 8]
sort.sort_by_key(people, fn(p: Person) -> str { return p.name })   # 依名字，同名者保持原順序
best := sort.top_k_by(logits, 40, fn(a: float, b: float) -> bool { return a < b })
```

**`float` 沒有 `Ord`**，所以 float 清單（例如 logits）用 `sort_by` 排序、用 `top_k_by` 選取，
NaN 的位置由呼叫者寫的比較決定。
`less` 必須是嚴格順序：`less(a, a)` 為 false。

排序是在插入排序過的 run 上做 bottom-up merge sort：O(n log n)，每一輪 merge 複製一次清單，作為穩定 merge
所需的暫存空間。`top_k` 維護一個 k 個索引的 heap，因此是 O(n log k)；兩個相等的元素中索引較小者排名較高，
`k` 超過長度時回傳所有索引，負的 `k` 會 raise `ValueError`。

## `heap`

binary heap——即優先佇列。`Heap[T]` 把最小的元素放在頂端；`push`、`pop` 與 `peek` 各為 O(log n) 以內。

| 函式／方法                                 | 摘要                                 |
| ------------------------------------------ | ------------------------------------ |
| `new[T: Ord]() -> Heap[T]`                 | 依 `T` 的 `Ord` 排序的空 min-heap    |
| `by[T](less: fn(T, T) -> bool) -> Heap[T]` | 依嚴格順序排序的空 heap              |
| `Heap.push(x: T)`                          | 加入 `x`（`mut fn`）                 |
| `Heap.pop() -> T?`                         | 取出頂端並回傳；空的時候回傳 `nil`   |
| `Heap.peek() -> T?`                        | 頂端元素，不移除；空的時候回傳 `nil` |
| `Heap.len() -> int`                        | 元素個數                             |

```text
mut q: heap.Heap[Pair] = heap.new()                # Pair 依其 derive 的 Ord，最小者先出
q.push(Pair(rank: 3, left: "t", right: "h"))
top := q.pop() ?? fallback
mut m := heap.by(fn(a: float, b: float) -> bool { return a > b })   # max-heap
```

`new` 的型別取自 heap 落入的位置——有型別的綁定、`return`、引數——因為沒有引數提到 `T`。
在順序下相等的元素，`pop` 先回傳哪一個並未規定。清單不會縮短，所以被 pop 的槽位保留舊值，直到之後的 `push` 覆寫。

> 順序是 heap 的欄位而不是其 `impl` 上的 bound，因為 `impl[T: Ord] Heap[T]` 的 `mut fn` 在元素型別是具有
> `Ord` 的 struct 時會被拒絕（_E4010_），在 `int` 卻被接受——pair 的 heap 將無法 push。函式欄位沒有這個缺口，
> 而 float 的 heap 本來就需要它。

## `cli`

命令列是**宣告**出來的，不是手工 parse：一個 `Command` 宣告它的引數、子命令，以及各自要跑的函式，而那份宣告就是
命令列唯一的描述——parser 讀它、help 算繪器讀它、驗證器也讀它。`zerg` 自己的命令列就是用它宣告的
（見 [`src/compiler/cmd/root.zg`](../../src/compiler/cmd/root.zg)）。

| 函式                                                    | 摘要                                |
| ------------------------------------------------------- | ----------------------------------- |
| `command(name: str, about: str = "") -> Command`        | 一個命令，root 或子命令             |
| `argument(short, long, help, fallback) -> Argument`     | 帶值的選項                          |
| `flag(short, long, help) -> Argument`                   | 只有「在」與「不在」的選項          |
| `positional(name, help) -> Argument`                    | 位置引數                            |
| `Command.opt` / `.required` / `.flag` / `.pos`          | 就地宣告引數，不必先建一個          |
| `Command.add(a)` / `.sub(c)` / `.run(f)`                | 掛上引數、子命令、它的函式          |
| `Command.exclusive(xs)` / `.one_of(xs)`                 | 一組之中至多一個 / 恰好一個         |
| `Command.version` / `.usage` / `.epilog` / `.no_help`   | `--help` 與 `--version` 說什麼      |
| `Command.render() -> str`                               | help 文字，給想自己安排位置的程式   |
| `Command.exec(argv: list[str]) -> int`                  | parse、dispatch，並回答程序的狀態碼 |
| `Ctx.has` / `.get` / `.all` / `.int_of` / `.args`       | 讀出這次 parse 的結果               |
| `Ctx.path() -> str`                                     | 一路走到這裡的命令名，串起來        |
| `Argument.required` / `.repeated` / `.env` / `.section` | 收窄一個已宣告的引數                |

`one_of` 是一個名字、而不是 `exclusive` 上的一個旗標，因為「至多一個」與「恰好一個」是兩個約束，而
`.exclusive(xs, true)` 在呼叫處哪一個都沒說出來。

## `atomic`

跨 coroutine 安全共享可變狀態的方式（GRAMMAR group 10）：以 immutable 的 `:=` 綁定持有一個 `Atomic[int]` cell，
其內容透過 sequentially-consistent 運算變動。MVP：僅 `int`。

每個模組都能 import,這一個也是。它先後等過三種形式——generic struct、對它的應用做的 `impl`,以及 `Ref[T]`
——而三者都建好了。

> 它留在表中、而不是被移出出貨集合，是因為本編譯器解析標準函式庫的方式是**列出它的目錄**：一個被移出
> `src/stdlib/` 的模組同時也離開了 `zerg fmt --check` 與其餘的 self-source 集合，會在 generics 到來之前無人閱讀
> 地爛掉。而那樣留在 import 處的會是 _E5002 cannot resolve import `atomic`_——一句關於一個明明就在那裡的模組的話。

| 函式                                                           | 摘要                                |
| -------------------------------------------------------------- | ----------------------------------- |
| `atomic(v: int) -> Ref[int]`                                   | 建立持有 `v` 的共享 cell            |
| `load(a: Ref[int]) -> int`                                     | 讀取 cell                           |
| `store(a: Ref[int], v: int) -> int`                            | 寫入 `v` 並回傳                     |
| `swap(a: Ref[int], v: int) -> int`                             | 寫入 `v`，回傳先前值                |
| `fetch_add(a: Ref[int], n: int) -> int`                        | 加 `n`，回傳先前值                  |
| `compare_swap(a: Ref[int], expect: int, desired: int) -> bool` | CAS：等於 `expect` 才設為 `desired` |

## `ffi`

一個**程式**如何綁定它所連結的 C 函式庫中的符號——[外部函式介面](ffi.zh-TW.md)的 import 那條邊。它不宣告任何函式:
`ffi.symbol("name")` 只能寫成 module 層級 `unsafe { … }` 分組裡某個 binding 的整個值,而那個 binding 的 `fn` 型別
就是呼叫這個符號用的簽章;寫在其他任何地方都是 _E4123_。這個函式庫裡沒有任何模組 import 它——它們經由 runtime
抵達作業系統,也就是上面的零相依原則。

## `testing`

一個 `#[test]` 函式所需要、而**語言本身不給**的東西,供 `zerg test` 建置並執行——那個指令走到哪裡,見
[模組、套件與程式](package.zh-TW.md)。

**斷言不在這裡。** `assert cond` 是關鍵字（見 [Grammar](../surface/grammar.zh-TW.md) group 8）:訊息由編譯器寫,
而它說得出三件函式永遠說不出的事——主張寫在哪個檔案哪一行、主張本身的原始文字、以及比較拆開後每個運算元當時的
值。Zerg 沒有 `__FILE__`、也沒有呼叫端歸屬,而條件抵達輔助函式時已經是一個形狀被編譯掉的 `bool`;`assert_eq`
存在過就是為了買回其中兩個值,而現在它不必再存在。

失敗的主張 raise 的是 `AssertionError`,而且沒有別的東西會 raise 它——這正是 `zerg test` 能把它報成**失敗**、
而把其他抵達測試本體頂端的東西報成**崩潰**的原因。

| 函式                                    | 摘要                                         |
| --------------------------------------- | -------------------------------------------- |
| `assert_raises[T](r: Result[T]) -> Err` | 交回一次 `guard` 包住的呼叫所 raise 的 `Err` |

**模組其餘的部分屬於 runner，不屬於一個測試。** `Event`、`Outcome`、`context`、`finished` 與 `collect` 之所以是
`pub`，是因為 `zerg test` 產生的那個 driver 是一個**位於受測 package 內**的檔案，所以它像任何 importer 一樣構得到
它們。測試本體不會呼叫其中任何一個；它們列在這裡，是為了讓在模組裡遇上它們的讀者，不會誤以為那是給自己用的輔助
函式。

`assert_raises` 不是斷言,所以它仍是函式:它問的是一個**已經結束**的呼叫 raise 了什麼。它拿的是**呼叫當下寫的那個
`guard`**,並把錯誤交回來,所以種類是用語言自己的 `is` 去問,而不是傳進去——在 Zerg 裡型別不是值,
`assert_raises(f, ValueError)` 根本寫不出來:

```text
e := testing.assert_raises(guard { strings.split("a,b", "") })
assert e is ValueError
```

### 執行中的測試說了什麼

`Context` 是測試對 runner 說話的那條 channel,它上面的每個方法都是一則訊息、而不是一項主張。

| 方法                               | 摘要                                    |
| ---------------------------------- | --------------------------------------- |
| `name() -> str`                    | 這個測試自己的名字,報告就是這樣印它     |
| `log(msg: str)`                    | **只在**這個測試失敗時才顯示的一則註記  |
| `skip(reason: str) -> Result[nil]` | 這個測試在這裡不適用;它不是失敗         |
| `fatal(msg: str) -> Result[nil]`   | 現在就停,判定失敗——再走下去只會製造雜訊 |

```text
ctx.log("row 42")
assert row.id == 42
```

**鏈式脈絡沒了。** `ctx.str("file", p).int("row", i).assert(ok, "…")` 之所以存在,是因為一個只會說
`assertion failed` 的斷言需要一個地方掛上那些能讓它可讀的事實——而現在 `assert` 是關鍵字,它的終端根本寫不出來。
除了那些值以外,一條鏈真正的用途是一則**領域註記**:關於 fixture、而不是關於運算式的事。`log` 本來就是那個,而且
做得更好:只在失敗時顯示、掛在測試上而不是掛在單一斷言上,而且不需要終端就已經是完整的。
