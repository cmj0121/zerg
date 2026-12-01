# Zerg 外部函式介面（FFI）

Zerg package 如何與 **C ABI** 交界——這是唯一一處 Zerg 值變成 C 值、再變回來的邊界。因為 C 是 Zerg 的
**codegen target**（不只是逃生口），FFI 是原生概念：它直接建立在 [語言參考](../language.zh-TW.md) 的型別、記憶體、
錯誤與可見性模型，以及 [Module、Package 與 Program](package.zh-TW.md) 的 public surface 規則之上。
亦有 [English](ffi.md) 版本。

**Group 12 建好了。** 外部呼叫所處的 `unsafe` 情境就在這裡,而它只有**一種拼法**:`unsafe { … }`。在函式本體
內它是一個 **block-expression**、產出它 block 的值;在 module 層級同樣這對大括號是一個**宣告分組**。沒有
`unsafe fn`,型別裡也沒有 `unsafe`——簽章說的是一個函式收什麼、答什麼,而 `unsafe` 說的是誰擔保。內聯組語也在
這裡,raw pointer 的型別與它的操作亦然——本章其餘部分描述的是跑得起來的東西。

**import 那條邊也建好了。** `import "ffi"` 綁定標準函式庫的 `ffi` 模組,外部符號綁在分組裡、從那裡呼叫,而
`handle` 是一個型別(見下文「匯入 C」)。一個既沒開分組、也沒標記 `fn` 的頂層 `unsafe` 是一個畸形的分組,而且會
這樣說——_E2075 a top-level `unsafe` opens a GROUP or marks a `fn`_,那是一個 parse 的拒絕、指名的不是任何未建
形式,因為 `unsafe struct P { … }` 在這個文法的任何位置都推不出來。

> **[not yet]** 在 **import** 那條邊，今天跨得過去的是基本型別、`handle` 與 `handle?`、**交給** C 的 `str`、以
> buffer 形式交給 C 的固定寬度數值 `list`（見下方「Buffer」），以及由基本型別組成的 struct。一個 foreign binding
> 的簽章若寫到下表對應得到、而這個編譯器還沒有 C 形式的型別——從 C **出來**或裝著其他元素的 `list`、從 C
> **出來**的 `str`、`handle` 以外的 optional、enum、函式值——就會在 binding 處被拒絕：_E9121 NotImplemented:
> the foreign binding `digits` cannot cross yet: the C boundary has no form for `list[int]` yet_。
>
> **[not yet]** 在 **export** 那條邊，今天跨得過去的是基本型別，以及由它們組成的 struct。一個 `pub` 宣告的型別若是
> 下表對應得到、而這個編譯器還沒有 C 形式的——`str`、`list`、optional 或 `Either`、enum、函式值、`type`——就會被
> 回報並排除在 header 之外：_E9120 NotImplemented: `greet` is left out of the C header: the C boundary has no form
> for `str` yet_。帶有 module 層級狀態的建置，它的每個 `pub` 函式也一樣：那份狀態只由 Zerg `main` 之前的 shim
> 設定，而 C 呼叫者不會跑它；建置中另一個 module 也宣告的名字亦然，它的符號帶的是 module 標記，而不是
> `zg_<name>`。

## 內聯組語

`asm(template, operand*)` 降低成 C 編譯器自己的內聯組語。這個參考實作發出 C、自己沒有組譯器，而且不需要：
`GRAMMAR` 說 template 與 constraint 字串是**不透明的**、屬於目標 backend——那正是讓它們可以原封不動交給 `cc`
的那個承諾。

```zerg
fn main() {
 mut x := 0
 y := 7
 unsafe {
  asm("mov %1, %0", out("=r") x, in("r") y)
 }
 print x
}
```

文法留白的兩件事在這裡決定，而且它們是語言規則、不是 emitter 的細節：

- **寫下的順序就是編號。** C 編譯器把 `%0`、`%1`、… 編成**先 output 再 input**，所以語言要求會寫入的那個
  [`GRAMMAR#asm-operand`](../../GRAMMAR)——`out` 與 `inout`——寫在每一個 `in` **之前**——_E3144 an `asm`
  operand list writes its `out` and `inout` operands BEFORE its `in` ones_。另一種做法是由編譯器重新編號，
  那需要它去**解析** template——而 template 是不透明的，這正是它能被原樣傳過去的全部理由。**`clobber`**
  可以放在任何位置，因為不管它寫在哪裡都降到第三個冒號。
- **`volatile` 一律輸出。** Zerg 沒有拼寫它的方式。這裡的 `asm` 只在 `unsafe` 內到得了、而且罕見，而省略它正是
  那種會靜默刪掉 memory-mapped 寫入的最佳化，所以永不省略是預設——一個決定，不是一個缺口。

`unsafe` 之外的 `asm(…)` 是 _E3143_：它是這個語言唯一檢查不了的運算式，所以那個標記正是讓它說得出口的東西。

## Raw pointer

**型別**屬文法,**操作**不屬。`ptr` / `ptr[T]` 可以出現在簽章或欄位裡——描述指標形狀的資料是安全的——而取位址、
從它讀、寫入、位移與轉換都是 `unsafe`-only 的 intrinsic（_E3145_）。

| 寫法                   | 它是什麼                                      |
| ---------------------- | --------------------------------------------- |
| `addr(x)`              | 一個 place 的位址，型別是那裡的東西——`ptr[T]` |
| `p.load()`             | 把 pointee 讀回來                             |
| `p.store(v)`           | 透過指標寫入                                  |
| `p.offset(n)`          | 往後 `n` 個 pointee 的位址                    |
| `uint(p)` / `int(p)`   | 位址作為一個數字                              |
| `ptr(p)` / `ptr[T](p)` | 兩種指標形式之間的轉換                        |

`[T]` 正是替 load、store 與 offset 定型的東西，所以**裸 `ptr`** 沒有 pointee，這三者在它上面都被拒絕
（_E3146_）。一個轉換是**從一個指標、或從一個以數字持有的位址**做出來的，別無其他——一個值不是一個位址
（_E3148_）。

一個 `ptr` **本就可空**（位址 0）、且與 `T?` **正交**：沒有 `ptr[T]?`，判空寫 `p == 0`。

## 兩條邊、一份契約

FFI 有兩個方向，它們刻意重用你已經有的機制，而不是各自長出一套新語法：

| 邊         | 方向     | 如何表達                                                            |
| ---------- | -------- | ------------------------------------------------------------------- |
| **export** | Zerg → C | **無新語法**——package 的 public surface _就是_ 它的 C ABI，按需輸出 |
| **import** | C → Zerg | **無新語法**——由 **stdlib** 把外部 C 符號綁在一個分組裡             |

兩條邊共用**同一份**「哪些值可跨界」的定義（FFI-safe 型別）、**同一條**邊界記憶體所有權規則，以及**同一套**
錯誤與並行處理。**兩條邊都不是語法**：export 依附 `pub` surface，而 import 是一個 **stdlib 設施**——沒有
`extern` 關鍵字——其外部呼叫是 **`unsafe`** 的，位於 `unsafe` 情境內（見下）。

## FFI-safe 型別

只有具備**固定、且在邊界上已知的 C 可表示 layout** 的值能跨界。形式上，一個宣告是 **FFI-safe**，當且僅當它提到的
每個型別都是 FFI-safe；FFI-safe 型別就是那些 primitive、對 FFI-safe `T` 的 `list[T]`、opaque 外部 handle、
一個不捕獲的頂層 `fn`，以及任何**非遞迴**、由它們層層組成的 `struct`／`enum`。

| Zerg                        | C 表示法                           | 說明                                          |
| --------------------------- | ---------------------------------- | --------------------------------------------- |
| `bool`                      | `bool`（`<stdbool.h>`）            |                                               |
| `byte`                      | `uint8_t`                          | Zerg 的 char／一個原始位元組                  |
| `rune`                      | `int32_t`                          | 一個 Unicode **code point**（純量，非 UTF-8） |
| `int`                       | `int64_t`                          | 溢位在 Zerg 內仍 abort（見「錯誤」）          |
| `uint`                      | `uint64_t`                         | unsigned；溢位在 Zerg 內仍 abort              |
| `float`                     | `double`                           | 純 IEEE-754，不變                             |
| `str`                       | `const char*`                      | NUL 結尾的 UTF-8；入境 copy、出境 borrow      |
| `list[T]`（FFI-safe `T`）   | `T*` **+** `size_t` 長度           | 兩個 C 引數；呼叫期間借出（見 Buffer）        |
| 不捕獲的頂層 `fn`           | C function pointer                 | `fn` 型別中的 `mut &` 參數降為指標參數        |
| `struct`（欄位皆 FFI-safe） | C `struct`，by value               | 逐欄位對應；`list`／`str` 欄位為 fat          |
| `enum`（payload FFI-safe）  | tagged union `{ tag; union {…}; }` | discriminant + payload（layout 待決，見下）   |
| `T?`                        | tagged union——**除**下述例外       | pointer-shaped `T` → 一個 nullable pointer    |
| opaque handle               | opaque `typedef`（指標形狀）       | 一個外部資源——Zerg 永不解參考                 |

一個 **`T?`、其 `T` 為 pointer-shaped**（opaque handle，或 `fn`）**不會**長出 tag：`nil` 就是**null pointer**、
值就是那個裸指標。只有非指標 `T` 的 `T?`（例如 `int?`）才需要 tagged 形式。這就是為什麼 handle 的 out-parameter 能
對上 C 的 `T**` 慣例（見範例）。

**非 FFI-safe**——在外部綁定的簽章中被拒、也不會進到匯出的 header，且**一律附診斷、絕不靜默**：

- **generic 與 `spec` bound**——generic 在 monomorphize 前不是單一型別，所以沒有單一 C 簽章。改讓一個**具體**實例跨界
  （在固定型別上包一層 `pub` wrapper）。
- **`spec` 用作型別**（existential）——heap-boxed 且動態分派，沒有穩定 layout。這就是為什麼**`Result[T]` 永遠不是
  FFI-safe**：它右側恆為 `Err`，也就是 `Error` spec 用作型別，沒有任何例外。匯出時改用 `T?`（右側是具體的
  `nil`）或 `Either[T, C]`（`C` 為具體、FFI-safe 的錯誤型別）——不是新規則，只是把型別映射套上去。
- **`chan` 與 coroutine handle**——由 runtime 管理、reference-counted、綁定 scheduler；對 C 毫無意義。
- **會捕獲的 closure**——它是一個以 capture 為欄位的 scope-owned struct（見語言參考）。只有**不捕獲的頂層
  `fn`** 能跨界，成為一個純 C function pointer（見「並行」）。
- **遞迴或自我參照的型別**——compiler 會把它 **auto-box**（插入一層 heap indirection，見語言參考），因此它沒有
  **flat**（連續、非 boxed）的 C layout，跨界時會把 Zerg 擁有的 heap 一起拖過去。先把它壓平成一個 FFI-safe 形狀
  （一個 id 或索引）。

**C 的整數寬度。** Zerg 的 `int`／`uint`／`byte`／`rune` 是固定的（i64／u64／u8／i32）——`uint` 恰好對映
`uint64_t`——但 C 的**平台寬度** `int`、`unsigned`、`long`、
`size_t`……仍**沒有固定的 Zerg 對應**（`size_t` 不保證是 64-bit）。`list` 的 `size_t` 長度由 compiler 產生、不是你
命名的值——但一個必須命名 C `int` 或 `size_t` 的外部綁定，需要一組僅存在於邊界的 C 寬度別名。名字已經決定——
`c_int`、`c_uint`、`c_long`、`c_ulong`、`c_size`、`c_ssize`——但尚未實作（見「待決問題」）；在它們落地前，只有
Zerg 的固定寬度能跨界。

## Opaque handle——沒有指標的外部資源

Zerg **沒有安全的 pointer surface** 且 **safe by default**，所以 FFI 不能把一個可解參考的裸指標偷渡進語言。它也確實
沒有。外部資源以 **opaque handle** 跨界——即 stdlib 那個指標形狀的 **`handle`** token，Zerg 能持有卻永遠無法
窺看。它**沒有無主體的型別宣告**（裸的 `type sqlite3` 無法 parse——`type` 是強 typedef、需要右手邊）；raw token
就是 stdlib 的 `handle`，而一個具名資源是包在你自己擁有的 newtype 裡的 `Ref[handle]`（與 [Process 與 I/O](io.zh-TW.md)
的 `File = Ref[handle]` 同一套**foreign-handle pattern**）。

stdlib 把每個外部符號綁**在一個分組裡**、其簽章由你提供——linker 名**原封不動**、不 mangle:

```zerg
import "ffi"

unsafe {
    sqlite3_open: fn (str, mut &handle?) -> int = ffi.symbol("sqlite3_open")
    sqlite3_close: fn (handle) -> int = ffi.symbol("sqlite3_close")
}
```

**語言**所固定的是綁定**能住在哪裡**;API 是 stdlib 的。簽章就是這個 binding 自己的型別、一個普通的 `fn`——
`unsafe` 不是型別的一部分——因為這裡的呼叫不帶型別引數(_E2035_),所以標註是唯一一處不加新語法就能寫出 `fn`
型別的地方。讓這個符號從安全程式碼到不了的,是它被綁在哪個分組裡,也正是那些替它擔保的薄 wrapper 所在之處。任何
其他形狀的綁定——在分組外、`mut`、`pub`、名為 `main`、沒有 `fn` 型別,或給的不是單一個以字串字面值寫出的 C 識別字
——是 _E4122_;而寫在沒有 binding 之處的 `ffi.symbol(…)` 是 _E4123_。外部符號要到另一個 module,走的是分組裡包住
這次呼叫的 `pub fn`,而它仍是分組的成員:另一個 module 在 `unsafe { … }` 裡呼叫它——`unsafe { m.wrap(x) }`——從安全
程式碼寫 `m.wrap(x)` 則是 _E3083_。自己為這次呼叫擔保的 wrapper,是分組外一個普通的 `pub fn`,本體裡帶著 `unsafe`
區塊。

符號由 **linker** 解析,對象是程式一律連結的 C 函式庫,以及建置指名的函式庫([連結 C 函式庫](#連結-c-函式庫))。
它們都沒提供的符號由連結回報——`zerg: link failed`,接在 linker 自己那行 undefined symbol 之後——而不是由這個編譯器
回報,它沒辦法在連結之前去問一個函式庫裡有什麼。不論程式有沒有呼叫,每個 binding 都會被連結,所以一個指向不存在符號的
binding,即使沒人呼叫也會讓連結失敗。

一個 handle **可以**存進 binding 或欄位、被複製、傳給其他外部呼叫、以及被 `del`。它**不能**被解參考、索引、做
算術,或用 constructor 建構(它沒有欄位,_E3072_)——它只會以外部呼叫的回傳或 out-parameter 形式出現。它也不會
被檢視:它跟 channel 一樣是一個**身分**而不是值,所以沒有相等(_E4034_),也沒有 rendering(_E4076_)。`handle`
是一個 prelude 名字,所以任何宣告都不能拿它當名字(_E2061_)。

一個 handle 是一個**像任何 primitive 一樣 by-value 複製的 opaque token**——複製它就是複製那些 bit、在 Zerg
的意義上不共享任何東西、也不釋放任何東西。所以裸 handle **不是**記憶體模型的新例外：它就是些 bit，而一個含它的
struct 也照樣像其他值一樣深拷貝（reference-counted 的值仍是 `chan` 與 `Ref[T]`，裸 handle 兩者皆非）。唯一的
微妙之處是這個 token **命名了一個 Zerg 不擁有的資源**：那個外部配置完全活在記憶體模型之外，所以 scope 結束只
釋放 token（不過是些 bit，微不足道）、卻永不釋放資源；對一個 handle binding 下 `del` 也只終止名字，不釋放任何
外部東西。資源**只**由一次明確、配對的**外部 free** 釋放。

把 raw `handle` **包進一個 `Ref[handle]`**——那個 reference-counted 資源盒（見語言參考），其 `drop` 就是配對的
外部 free——再放進一個你自己擁有的 newtype（一個單欄位 `struct`，[package.zh-TW.md](package.zh-TW.md) 的模式，**不**提供
那個會把盒子再度外洩的 accessor）。它的**私有欄位使它在 module 外不透明**，所以只對外提供安全方法，而 `Ref[T]` 讓
close **精確**：被複製、回傳、或跨 `spawn` 送出，每個 `Db` 都命名同一條連線、在最後一個持有者的 scope 退出時**關閉一次**：

```text
struct Db { h: Ref[handle] }                           # 私有 + refcounted ⇒ 不透明、只關一次

pub fn open(path: str) -> Db? {
    mut raw: handle? = nil                             # 一個 mut handle out-parameter：C 的 sqlite3**
    status := unsafe { sqlite3_open(path, raw) }       # 外部呼叫是 UNSAFE——只能在 `unsafe` 內
    if status != 0 { return nil }                      # 手動映射 C 的狀態碼——沒有魔法
    return Db(h: Ref(raw!, sqlite3_close))             # 建構是一次 CALL；盒子的 drop 就是配對的 free
}
```

這裡的 `unsafe { … }` 是一個**block-expression**：它產出那次呼叫的 `int`，供下一行檢視。`mut &handle?`
out-parameter 之所以成立，是因為 handle 是一個**以值寫回的 scalar token**——就是普通的 `mut &` 參數路徑
（見語言參考），沒有新東西；注意簽章裡的 `mut &` 標記在名字**之前**。一個**就地填入呼叫端 byte buffer** 的
C 函式是另一種機制（它透過指標*寫入*，不是值的寫回）；那個 write-back 協定尚待決定（見「待決問題」）。

裸的 `struct Db { h: handle }` **給不了**這個只關一次的保證——兩份 copy 會各自試圖關掉同一條連線；而私有欄位讓裸
token 無法逸出，於是這個保證在普通的「安全」程式碼中也成立。`Ref[T]` 是**逃出 scope** 的資源之家——在單一 scope
內開啟並關閉的 handle 應改用 `defer`（見語言參考）。

## 邊界上的所有權與生命週期

讓 **scope-owned** 保持完好的規則：compiler 的自動釋放**只作用於 Zerg 配置的儲存**。外部儲存活在記憶體模型之外；
Zerg 永不隱式釋放它，也永不替 C 保留一個 Zerg buffer。字元與元素 buffer 遵循 Zerg「跨界一律 copy」的精神——
**copy 進 Zerg、borrow 出給 C**：

- **`str`／`list[T]` 傳*進* C**（一個引數）——C 拿到一個**借用的唯讀視圖**，只在該次呼叫期間有效。C 不得釋放它、
  不得寫入、也不得在回傳後保留該指標。Zerg 保有所有權，並照常在 scope 結束時釋放。
- **借給 C 的 `mut &list[T]`**——C 拿到這個 list **自己的、可寫的儲存**，只在該次呼叫期間有效。它可以寫入那
  `len` 個元素中的任一個、不能越過它們；它不能增長、縮短、釋放或保留這個 buffer。呼叫回傳時，它寫入的就是這個
  list 的內容（見 Buffer）。
- **`str`／`list[T]` 從 C _出來_**（一個回傳，或一個回傳 `struct` 的欄位）——那些位元組在邊界**被 copy 進一個
  全新的 Zerg-owned 值**，所以 C 的 buffer 只需在回傳當下有效，而 Zerg**只**釋放自己的副本、永不釋放 C 的。一個
  入境 `str` 只在 C 保證**有效 UTF-8 且無內嵌 NUL**（`str` 的不變式）時才被接受；否則以 `list[byte]` 取得。
- **C 回傳的一般 scalar 值**——一個純 scalar 的 `struct`、一個 `int`、一個 `bool`：Zerg 現在完全擁有的一份副本，
  由普通 scope 規則釋放。
- **C 配置、且 _Zerg 之後必須釋放_ 的 buffer 或資源**——**不**以 `str`／`list` 回來（那會在 Zerg 複製後洩漏 C 的
  原件），而是以一個 **opaque handle** 回來、配一個明確、配對的**外部 free**（見 opaque handle）。外部記憶體
  永遠不會被隱式釋放——一次都不會。

## 匯出一個 package（Zerg → C）

一個 package 的 C ABI 恰好就是它的 **package-public surface**——在 **root module** 上
被 re-export 的那些 `pub` 宣告（見 [package.zh-TW.md](package.zh-TW.md)「可見性」）。任何這樣的 `pub` 宣告都是
候選的 C 進入點；邊界不需要多加任何標記來宣告這件事。

一次普通建置由 entry 的 `main` 產生一個 program。一次 **library 建置**——是一個 compile option，而非原始碼改動
——則在同一趟中輸出：

1. 一個 C library，以穩定符號曝露 root public surface 的 **FFI-safe 子集**，以及
2. 一份對應的 **`.h` header**——含 include guard，收納 opaque `typedef`、`struct`／`enum` layout，以及函式原型。

一個 `pub` **method** 也會匯出：它降級成一個 C 函式，其**第一個參數是 receiver**——by-value 的 `this` 變成那個
struct by value、`mut &this` 變成指向它的指標（就地）——所以建議的 handle-wrapper method 以普通函式的形式抵達 C。
一個**非** FFI-safe 的 `pub` root 宣告會被**回報並排除**於 header 之外，而非靜默丟棄：一個 package 大可對 Zerg
依賴者提供比對 C 更豐富的 API，而該診斷讓 C ABI 誠實地反映真正跨界的東西。一個不回傳值的 Zerg 函式對映到 C `void`。

header 寫在 **object 旁邊**，名字是把 `.o` 換掉——`-o lib/calc.o` 寫出 `lib/calc.h`，include guard 為
`ZG_CALC_H`——在函式原型之前收納每個匯出簽章提到的 struct 的 layout，欄位拼成 `zg_<field>`。被排除的宣告以
`warning:` 連同位置回報，例如 _E4120 `first` is left out of the C header: a generic `fn` is not FFI-safe_，而
library 照樣建置。C 呼叫者連結這個 object，以及 Zerg program 會連結的那些 runtime 單元，因為 object 自己的本體會
呼叫它們。

**符號名穩定且不 mangle。** C 的符號空間是扁平的,穩定 ABI 又不容 mangle,所以匯出名是決定性的:它是固定前綴底下的
宣告名,method 再帶上它的型別。method 或 associated item 的 C 名若也被另一個宣告拼出(`fn Foo_bar` 與
`Foo.bar` 都是 `zg_Foo_bar`),在任何建置下都會被拒絕,即 _E4128_(見
[Diagnostics](../tooling/diagnostics.zh-TW.md));同一個名稱宣告兩次則回報為重複宣告。
編譯器替自己產生的名稱從不落在 `zg_` 空間裡,所以一個宣告的符號只可能碰上另一個宣告的符號。(確切方案,以及是否
提供逐宣告的 link-name 覆寫,是待決問題——見下。)

**前綴是 `zg_`,而且不帶 package 那一段** —— 一次 `--emit lib` 建置裡的 `pub fn add` 匯出的是 `zg_add`,`nm` 看得到。
那不是 `zg_<pkg>_add` 的暫代品:沒有 package 層可以讓那一段去命名(見 [package.md](package.zh-TW.md) 的〈四層〉),
而一個預先安排它的方案,會是一個今天沒有東西算得出來的名字。那一段買到的是**跨** package 不衝突,而它會跟著它所屬
的那一層一起到來。

> package 那一段,以及隨之而來的「跨 package 不可能衝突」的名字,要等它所屬的那一層。那是
> [package.md](package.zh-TW.md) 裡 package 層自己的 `[not yet]`,而不是這裡的第二個:在一次建置知道一個宣告屬於哪個
> package 之前,`zg_<pkg>_<name>` 沒有 `<pkg>` 可寫。

## 匯入 C——一個 stdlib 設施

grammar 裡也**沒有匯入區塊**。綁定一個外部 C 符號——把 `sqlite3_open` 命名出來讓 Zerg
可呼叫——是一個 **stdlib 設施**：stdlib 把一個 linker 符號**原封不動**（不 mangle、名字照字面採用）解析成一個
一個可呼叫值,其簽章由你提供,並與任何邊界宣告一樣被檢查為 FFI-safe,而且綁**在一個分組裡**——型別上既然沒有
標記可用,那就是讓它離安全程式碼遠一點的東西。

> **標準函式庫不靠這個碰 OS。** 綁定外部符號是給**連結第三方 C 庫**（sqlite、某個 codec……）的程式用的。
> Zerg 本身是 **zero-dependency，like Go**：它自己的標準函式庫只透過 **self runtime**——C runtime 裡的
> syscall floor——碰作業系統，絕不在這裡綁 libc / libm。所以 `io` 與 `math` 是**站在 runtime 上的純 Zerg**、
> 而非 FFI 客戶（`io.read_file` 走 runtime 的 syscall leaf 迴圈；`math.sqrt` 是數值演算法）。runtime 是唯一
> 底層；上面那套 FFI import，是**程式**要伸手到底層之外時用的。

**外部呼叫是 `unsafe`。** 呼叫這樣一個綁定,**只在 `unsafe` 情境內**合法。unsafe 模型有**兩個位置、一個字**:
函式本體內的一個 **`unsafe { … }` block-expression**(它產出區塊的值,如上面的 `open`),以及一個**module 層級的
`unsafe { … }`**,它把宣告**分組**進一個 unsafe 情境(裡面的 `fn` 是 unsafe 的,一個 `mut` binding 是一個可變
global)。沒有第三種形狀:**沒有 `unsafe fn`**,也**沒有 `unsafe mut` 前綴**。在其中任何一種裡，compiler 都不對這次外部呼叫作安全保證——你寫的那層薄 wrapper 就是你擔保之處。把
raw 綁定與它們的 wrapper 分在一組：

module 層級的分組是**一個有開頭也有結尾的情境**，兩端都會被檢查：`unsafe-item ::= decorated-decl | binding`
（[`GRAMMAR`](../../GRAMMAR) group 12）推不出巢狀的分組，所以分組裡再開一個分組會被拒絕；而沒有閉合的分組會
在**開啟它的那個 `unsafe`** 上被拒絕，而不是把檔案剩下的部分整個吞進去。這兩件事都不是在計較大括號：少一個
`}`，它底下每一個宣告都會被讀成在分組**裡面**——安全程式碼裡的一個 `mut` binding 就是這樣一聲不吭地變成可變
global 的。

**沒有獨立的 `unsafe fn`**,而那是重點、不是遺漏。一個掛在宣告上的標記會把義務**往外傳**:於是每個呼叫者都得
知道自己呼叫的東西安不安全,而那個呼叫者的呼叫者也一樣。分組給的是相反的東西——呼叫者永遠不必問,因為分組裡
的東西到不了它。一個本體需要 unsafe、而前提條件它自己履行得了的函式,寫出安全簽章、在裡面擔保;履行不了的,就
跟它碰的東西一起待在分組裡。

分組自己的規則**有**被強制:宣告在 module 層級 `unsafe { … }` 分組裡的 `fn` 是 unsafe 的,從安全程式碼指名
它——呼叫它，或把裸名字綁成 function value——會以 `E3083` 拒絕、帶位置。它的呼叫者是分組裡其他的宣告，而那正是分
組存在的理由;還有 `unsafe { … }` 區塊,一個安全函式在那裡自己為這次呼叫擔保。

foreign binding 就是這樣的函式之一。它降低成所屬分組的一個函式、本體是跨過邊界的那次呼叫,所以從安全程式碼呼叫它
是同一個 `E3083`,而從 `unsafe { … }` 區塊、或從同分組的另一個成員呼叫它,就是跑得起來的:

```zerg
import "ffi"

unsafe {
 labs: fn (int) -> int = ffi.symbol("labs")
}

fn main() {
 print unsafe {
  labs(-42)
 }
}
```

簽章在 binding 寫下的地方就對照 FFI-safe 表:不是 FFI-safe 的型別是 _E4121_,而且會讓建置停下——binding 是程式
發出的一次呼叫,不像 export 那條邊上的 `pub` 宣告,這裡沒有東西可以排除。

```text
unsafe {
    fn raw_open(path: str, mut &db: handle?) -> int { sqlite3_open(path, db) }
}
```

這個綁定是**生的**：它精確映照 C 契約，不把 C 的任何錯誤慣例帶進 Zerg。一個以 `errno`、回傳碼或 `NULL` 結果
表示失敗的 C 函式，會把那些原封回給 Zerg；把它們映射進 null-safety 模型的，是**手寫的薄 wrapper**——在 `unsafe`
內執行那次呼叫——`res.ok_or(err)`、一個提早的 `return nil`，或一個建構出的 `Either`。沒有任何自動化，而這正好
讓映射保持明確、可稽核。

### Buffer

元素是**固定寬度數值**——`byte`、`int`、`uint`、`float` 或 `rune`——的 `list`，在 buffer 裡的排列與 C 對該數值
陣列的排列完全相同，所以 binding 借給 C 的是這個 list **自己的儲存**，而不是一份副本。一個這樣的參數就是**兩個
相鄰的 C 引數**：資料與它的長度，也就是 C API 慣用的 `(buf, len)` 形狀：

| 參數           | C 引數                    | C 可以                    |
| -------------- | ------------------------- | ------------------------- |
| `list[T]`      | `const T *data, size_t n` | 在呼叫期間讀 `n` 個元素   |
| `mut &list[T]` | `T *data, size_t n`       | 在呼叫期間讀寫 `n` 個元素 |

長度是這個 list 自己的、在呼叫當下取得，所以 C 永遠不會被告知一個 buffer 沒有的長度。空 list 是 null 的 `data`
與為零的 `n`。C 不能改變長度：要接收「最多 `n` 個」位元組，就讓 list 長 `n`、讓 C 填入，再保留它回傳值所說寫入的
前綴。

**寫入需要這份儲存只屬於這個 list，而由邊界保證。** list 的 buffer 是 **copy-on-write**：`kept := buf` 會共用它，
而透過一個名字的寫入永遠不會從另一個名字看見。C 的寫入不是 Zerg 的寫入，所以 binding 會在呼叫前**解除共用**
`mut &` buffer——被其他持有者共用的 buffer 先被複製，沒人共用的就原樣借出。程式永遠不需要證明唯一性，也沒有任何
呼叫會因為缺少它而被拒絕。

```zerg
import "ffi"

unsafe {
    strnlen: fn (list[byte]) -> int = ffi.symbol("strnlen")
    bzero: fn (mut &list[byte]) = ffi.symbol("bzero")
}

fn main() {
    word: list[byte] = [104, 105, 0, 33]
    print unsafe { strnlen(word) }
    mut buf: list[byte] = [7, 7, 7]
    kept := buf
    unsafe { bzero(buf) }
    print buf
    print kept
}
```

它印出 C 數到的長度、C 寫入的內容，以及寫入沒有觸及的那份副本：

```text
2
[0, 0, 0]
[7, 7, 7]
```

從 C **出來**的 list 沒有邊界能信任的長度，而元素不是固定寬度數值的 list 沒有 C layout；兩者都仍在 binding 處
被拒絕（E9121，見上）。

### 連結 C 函式庫

**由建置指名函式庫;binding 模組從不指名。** binding 陳述的是 ABI——它呼叫哪些符號、用什麼簽章。由哪個函式庫提供
這些符號,是建置程式的那台機器的事實:同一個 `cblas_dgemm` binding 在 macOS 是 Accelerate、在 Linux 是 OpenBLAS,
而 `-L` 目錄是某一台機器的路徑。寫進模組裡,這個選擇就得在語言裡加上平台條件。所以指名連結輸入**只有一種寫法**,
就是 `zerg build` 的命令列:

| 輸入               | 意義                              | 交給連結的形式    |
| ------------------ | --------------------------------- | ----------------- |
| `-l <name>`        | 連結 C 函式庫 `<name>`            | `-l<name>`        |
| `-L <dir>`         | 在 `<dir>` 裡找 `-l` 指名的函式庫 | `-L<dir>`         |
| `--framework <fw>` | 連結 macOS framework `<fw>`       | `-framework <fw>` |
| 一個 `.c` 檔       | vendored C,由同一個 `cc` 編譯     | 它的目的檔        |

每一項都可重複。入口是唯一指名的那個 `.zg` 檔;它旁邊的每個 `.c` 都用程式的編譯器、方言與 `--target` 編譯並一起
連結,而且每次建置都重新編譯——它的目的檔從不從快取讀回,因為它 include 的 header 不是這個驅動程式讀取的輸入。只有
`--emit bin` 會連結,所以其他 stage 收到連結輸入時會被拒絕,而不是默默丟掉。不指名任何輸入的建置,連結的正是它一向
連結的:C 函式庫與 runtime,別無其他。`zerg test` 不指名任何輸入。

binding 的 Zerg 名字會成為 C 符號 `zg_<name>`(見上方「匯出一個 package」),所以 vendored C 函式不可以叫做程式所
宣告某個 binding 名字的 `zg_<name>`,否則連結會回報重複符號。

這個程式連結系統的 sqlite——`zerg build db.zg -l sqlite3`——並執行:

```zerg
import "ffi"

unsafe {
    sqlite3_open: fn (str, mut &handle?) -> int = ffi.symbol("sqlite3_open")
    sqlite3_exec: fn (handle, str, handle?, handle?, handle?) -> int = ffi.symbol("sqlite3_exec")
    sqlite3_changes: fn (handle) -> int = ffi.symbol("sqlite3_changes")
    sqlite3_close: fn (handle) -> int = ffi.symbol("sqlite3_close")
}

fn main() {
    mut raw: handle? = nil
    if unsafe { sqlite3_open(":memory:", raw) } != 0 {
        print "cannot open"
        return
    }
    db := raw!
    print unsafe { sqlite3_exec(db, "CREATE TABLE t (x INTEGER)", nil, nil, nil) }
    print unsafe { sqlite3_exec(db, "INSERT INTO t VALUES (1), (2), (3)", nil, nil, nil) }
    print unsafe { sqlite3_changes(db) }
    print unsafe { sqlite3_close(db) }
}
```

它印出每次呼叫的狀態,以及插入的列數:

```text
0
0
3
0
```

少了 `-l sqlite3`,同樣的建置停在 `zerg: link failed`,前面是 linker 指出 `sqlite3_open` 未定義的那一行;`-l` 指名
一個沒安裝的函式庫時,前面是 linker 說找不到該函式庫的那一行。

## 錯誤跨越邊界

**abort 永不跨界。** 一個 abort（`OverflowError`、`DivideByZeroError`、`UnwrapError`，任何*被 raise* 的錯誤）
是一次會執行 scope cleanup 的 Zerg stack unwind（見語言參考）；一個 C frame 沒有這種 cleanup，Zerg 也不擁有 C
的 unwind 路徑。所以當一個**被匯出**的 `pub` 函式（或一個被 C 呼叫的 Zerg callback）abort 時，unwind 會**在邊界
trap**——它**結束整個 process**，而不是撕穿 C 呼叫者的 frame（當 C 是呼叫者時，沒有 Zerg `main` stack 可停）。
要把一個失敗交給 C 呼叫者讀取，就**用 `guard` 在邊界把 abort 降級成值**，讓匯出函式回傳一個 FFI-safe 結果，而非
unwind：

```text
pub fn parse_port(s: str) -> int? {
    return guard { parse_int(s) }.ok()                 # 內部溢位變成 nil，而非 trap
}
```

反方向，一個 **`Either`／`T?` 值**在其 payload 為 FFI-safe 時，以普通 tagged union 跨界（或者，對 pointer-shaped
的 `T?`，以一個 nullable pointer）——記得 `Result[T]` 不是，所以匯出一個具體錯誤型別或 `T?`。C 呼叫者讀
**discriminant** 來分辨兩側。預期的失敗是兩邊都能檢視的資料；一個 bug 則是永不離開 Zerg 的 abort。（那個
discriminant 的具體 C layout 是待決細節——見「待決問題」。）

## 並行跨越邊界

Zerg 的並行——cooperative scheduler 上的 `spawn`，以及 `chan`——是 **runtime 內部的，不跨界**。`chan` 與 coroutine
handle 並非 FFI-safe，不得出現在外部綁定的簽章或匯出面上；結果與完成仍只在 Zerg **內部**經由 channel 傳遞。

- **一次阻塞的外部呼叫會阻塞它的 OS thread。** scheduler 把眾多 coroutine 多工到少數 OS thread 上；一個
  阻塞的 C 呼叫（syscall、sleep）會停住整條底層 thread，共用它的 coroutine 因此不前進。優先用非阻塞的 C API，
  或把一次長阻塞呼叫視為佔用 thread。runtime 如何調整或擴張該 thread pool 是實作細節（TBD）。
- **一個 `Ref[handle]` 跨越 coroutine** 分享的是同一份外部資源，其 thread-safety Zerg 無法擔保——它看不到
  C 端狀態。用一般方式序列化：把 handle 交給**一個 owner coroutine**、對它送訊息（actor pattern，見
  [Coroutines 與 Channels](../code/coroutine.zh-TW.md)），除非那個 C library 本身就是 thread-safe。
- **callback（C → Zerg）**只允許以一個**不捕獲、FFI-safe 的頂層 `fn`**、當作純 C function pointer 交出去。
  這樣的 callback 跑在 **C 呼叫它的那條 thread 上**——不是 Zerg 排程的 coroutine——所以它不得假設有 scheduler
  情境，而它內部的 abort 會**在邊界 trap**，與匯出函式完全相同。它的 context 已經決定：C 的 `void* userdata`
  在兩邊都是一個 **`handle`**——程式把它交給註冊的呼叫，callback 再以一個 `handle` 參數把它收回來。函式值目前還
  不能跨界（E9121，見上），所以 callback 與它的 context 也都還不能。

## 與語言其餘部分的一致性

FFI 不對既有模型新增例外——它多半是從中推導出來的：

- **coherence 與 orphan rule** 毫髮無傷：spec 與 existential 並非 FFI-safe，所以 `(type, spec)` 實作根本不會
  出現在 C 邊界。
- **`main`** 不受影響——library 建置沒有 `main`。
- **prelude 與 std** _就是_ 匯入機制：`handle` token 與符號綁定設施都是 **stdlib**，依附在語言層級的 `unsafe`
  邊界與 `Ref[T]` 之上；std 也可提供便利輔助（例如一個 `str` ⇄ C-string 橋接），全都遵循上述同一套規則。
- **測試**把外部綁定與匯出程式碼當作普通程式碼、依常規可見性規則處理；一個黑箱測試可以連結產生出的 header，
  完全如同一個 C 依賴者。

## 待決問題

留給後續設計回合——皆不阻擋上述模型：

- **C 寬度整數別名**，讓外部綁定能命名 C 的平台寬度整數，而不只是 Zerg 的固定寬度。名字已經決定（`c_int`、
  `c_uint`、`c_long`、`c_ulong`、`c_size`、`c_ssize`）；待決的是每個別名是獨立型別，還是某個 Zerg 寬度僅在邊界
  使用的拼法。
- C 呼叫者讀作 `.tag` 的 **tagged union 具體 C layout**（discriminant 型別、variant 值、成員命名、對齊）。
- 一個被外部呼叫的 **callback 能否 `spawn`**；它的 context 是一個 `handle`（見上方「並行」）。
- 確切的**穩定符號方案**，以及是否提供逐宣告的 **link-name 覆寫**。
- library 模式遇到非 FFI-safe 的 public 宣告：**skip-with-diagnostic**（目前傾向）對上硬性錯誤。
- scheduler 對**阻塞外部呼叫**的策略（thread pool 擴張）——一個 runtime 細節。
- 匯入設施未來是否會綁定 **`"C"` 以外的 ABI**；目前只定義 `"C"`。
