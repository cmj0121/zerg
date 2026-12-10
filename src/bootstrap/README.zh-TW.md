# The Zerg bootstrap seed

[English](README.md) | 繁體中文

一個以 Go 實作的 Zerg 編譯器，如今唯一的職責是**建置 `src/compiler/` 裡的自舉編譯器**。它是種子，不是產品：當
`zerg` 能編譯自己之後，使用者工具鏈該做的事（`fmt`、`lint`、`test`、值得一讀的診斷訊息）都屬於那個以 Zerg 寫成
的編譯器，種子只保留第一次建置所需的部分。

這個唯一目的就是設計準則。種子只支援 `Zerg-boot` 子集——自舉原始碼實際用到的那一小片語言——別無其他。超出子集的
程式會以一行訊息與非零 exit code 被拒絕；它絕不會被靜默誤編譯。

## 用法

```sh
zerg0 build <file.zg>              # 編譯並連結成執行檔（預設 --emit bin）
zerg0 build --emit c <file.zg>     # 只到產生 C translation unit 為止
zerg0 build -o out --keep-c f.zg   # 指定輸出路徑，並保留產生的 .c
```

`build` 是唯一的子命令。失敗時在 stderr 印出 `file:line:col: message` 並以非零值結束——足以定位問題，不多說。

沒有 `--emit lib`，因此沒有 C 標頭檔，也不會回報標頭檔漏掉了什麼（docs/runtime/ffi.md）：種子建置的是程式，
而它唯一要建的那個程式有 `main`。

## 自舉鏈

```text
make build                        # 或者手動跑它的三個步驟：
go build -o bin/zerg0 ./cmd/zerg  # 1. Go 種子——叫 zerg0，不叫 zerg
zerg0 build src/compiler/zergc_seed.zg -o bin/.zerg-stage1
                                  # 2. 種子建出一個「中繼」編譯器
zerg build --emit bin -o bin/zerg src/compiler/zergc.zg
                                  # 3. 由中繼建出實際出貨的 zerg
```

出貨的編譯器是由「以 Zerg 寫成的編譯器」建出的，不是由種子——種子只需要造出一個夠好的中繼。這讓種子離開
交付路徑，也讓每一次建置都走過自舉路徑。在那之後，種子只在「機器上還沒有 `zerg`」時，才需要重新推導出它。

**種子從 `zergc_seed.zg` 建出 stage1，不是從 `zergc.zg`。** 種子的入口是少了 `zerg doc --serve` 的出貨入口；
`--serve` 需要 `net`，而種子編譯不了 `net`：它會丟掉被 import 的模組裡含有 `spawn` 的函式，沒辦法 `impl`
另一個模組宣告的 spec，也沒有 `Either` 這個名字。stage1 只需要建出 `zergc.zg`，建置碰不到任何 socket；
被要求 `--serve` 時，它指名拒絕。步驟 3 從 `zergc.zg` 建出完整的命令列。

## 契約：三層，中間沒有灰色地帶

種子只有一件工作——建出自舉編譯器——所以它**必須**支援什麼不是品味問題，而是
`src/compiler/zergc_seed.zg`、`src/compiler/zerg/*.zg` 以及它們 import 的 stdlib 模組
（`io`、`ascii`、`strconv`、`cli`）實際用什麼寫成。語言的每一種形式都恰好落在三層之一。

**第一層——支援。** `Zerg-boot` 子集。降階成 C，並由種子自己的單元測試涵蓋。

**第二層——`NotImplemented`。** 合法的 Zerg，但自舉原始碼不使用。**指名拒絕**、非零 exit，
而且發生在產出任何東西之前。種子不是一個小一號的 Zerg——它是**一支程式的編譯器**，其餘都是別
人的工作。

**第三層——`SystemError`。** 種子完全無法歸類的狀態：沒有降階的 AST 形狀、解析不到任何東西的
型別、從未綁定的呼叫目標。這些不是程式設計者的錯，是**種子自己的**錯——它必須這樣說出來並中止，
而不是掉進 `0`、把一支沒人寫過的程式交給 cc。第三層的存在，才讓前兩層是一個**封閉集合**，而不
是中間留著無聲縫隙的兩份清單。

`make refuse` 守住第二、三層：一個案例斷言非零 exit、預期的句子，以及那句話來自種子本身、而不是
cc 對著產生的 C。

## 第一層——種子支援什麼

每一項都被自舉鏈實際用到，這是它還留著的理由。數字是 2026-07-30 當下該鏈的程式碼行數，已排除註解
與字串字面值。

| 功能                             | 說明                                                            |
| -------------------------------- | --------------------------------------------------------------- |
| `fn`，含 `mut &` 參數            | 傳參考的接收者（296 處）                                        |
| value struct                     | 宣告、建構、欄位存取、巢狀                                      |
| enum——一般、帶 payload、**遞迴** | tagged union，自我參照自動裝箱（`Ty`、`Expr`、`Stmt`）          |
| 固有 `impl T` 與 `This`          | 值接收者，攤平成第一個參數 `this: T`（25 處）                   |
| `match`                          | arm 是運算式、以換行分隔、可解構（104 處）                      |
| `list[T]`                        | `append` / `len` / `x[i]` 讀寫、`for … in`（520 處）            |
| `str`、`byte`、**f-string**      | 串接、`str(bytes)` / `list[byte](str)`、`f"…"`（162 處）        |
| `Result[T]`、`guard`、`raise`    | driver、`io` 與 `strconv` 走的錯誤路徑                          |
| `return e if c`                  | 後置條件 return——385 處，用得最多的糖                           |
| `if` / `else`、三種 `for`        | `for cond`、裸 `for`、`for x in xs`；`break`、`continue`、`nop` |
| `import`、`pub`                  | 帶命名空間的呼叫、整程式攤平                                    |
| `__zrt_*` intrinsic              | runtime 地板，含 `__zrt_exec`（`zerg` 就是這樣呼叫 cc 的）      |

型別：`int`、`uint`、`float`、`bool`、`byte`、`str`、`nil`、`list[T]`、具名 struct 或 enum、
`Result[T]`，以及 `impl` 內的 `This`。

## 第二層——種子指名拒絕什麼

**這張表就是「語言規格為什麼不提種子」的理由。** 種子拒絕的形式不是 Zerg 的缺口——出貨的 `zerg`
降階得了它——所以 `docs/` 對這裡的任何一項都不標註,寫 Zerg 的讀者也永遠碰不到。它們是種子自己的
契約,而這裡就是記載它們的地方。

以下沒有一項出現在自舉鏈裡；每一項都是**驗證過不存在**，不是假設。以 `zerg0` 於 2026-07-31 量測。

| 形式                                                                  | 那是什麼                 |
| --------------------------------------------------------------------- | ------------------------ |
| coroutine：`spawn`、`chan[T]`、`select`、`<-`、`close`、`for v in ch` | 整章並行                 |
| `map[K, V]`——字面值，以及複製一個                                     | 那個容器                 |
| 當成值用的 **closure literal**                                        | 具名的 `fn` 值可用       |
| slicing `xs.slice(a, b)` / `xs[a..b]` / `xs[..]`                      | 子範圍                   |
| 模組層級 `const`                                                      | 函式外的 binding         |
| `#[dyn]` dispatch                                                     | 那個 decorator           |
| `unsafe`、`asm`、`ptr[T]`                                             | 通往裸機的那道門         |
| command literal `` `git status` ``                                    | 行程代換字面值           |
| `for k in m` 走訪一張 map                                             | 那個迭代                 |
| `e in ValueError`——錯誤 taxonomy 的**子樹**測試                       | docs/code/errors 的 `in` |
| optional method call `p?.m(…)`                                        | `?.` 之後的呼叫          |
| `for i in n..` 走訪開放 range                                         | 沒有上界的迴圈           |
| `struct` 上的 `#[sealed]`                                             | 模組私有的建構子         |

`e is ValueError` 種子建得起來，沒有讀法的是 `in`。這兩個是不同的關係（identity 與 subtree，見
docs/code/errors.zh-TW.md），而只有其中一個在這裡。有五條 oracle skip 就架在這一個缺口上
（`error_tree`、`err_kind_subtree` 及其同類），見 `test-data/oracle-skips.txt`。

**`is` 後來分家了。** 那一段原本結尾寫著「問 `is` 的案例兩個編譯器都能被檢驗」，而在 `p is P` 兩邊
都拒收的時候,那是真的。現在不是了:出貨的編譯器把對**型別名字**的測試折成編譯期常數（見
docs/core/specs.zh-TW.md），而種子指名拒絕它——`the ``is`` type test is not yet supported`，它自己的
句子,這也是上面那一列寫的是**錯誤種類**而不是 `is` 的原因。問 `is` 於一個錯誤種類的案例，兩個編譯器
仍然都能被檢驗;問它於一個型別名字的案例，是 `zerg` 獨有的。

它同時也是一個**用錯句子的拒絕**。`e in ValueError` 對種子而言讀成「對一個叫 `ValueError` 的值做成員
測試」，於是那個名字以一般運算式解析、答案是 `undefined name "ValueError"`——拼錯字會拿到的那句話，
對這個運算子什麼也沒說。第二層說的是**指名拒絕**，而這不是；記在這裡而不修掉，是因為自舉源碼從來
不問這個問題。

同樣是**用錯句子的拒絕**，而且是寫 stdlib 的人真的會碰到的那一個：**`str(x)` 的 `x` 是一個型別參數**。
種子把 `fn show[T](x: T) -> str { return str(x) }` 擋下來，說的是
`cannot build a str from T; str(x) takes a scalar or a list[byte]/list[rune]`——一句在講轉換定義域的
話，講得像是程式遞了一個壞引數，但真正發生的事情是這個問題問得早了一步。
`internal/sema/strbridge.go` 檢查 `str(x)` 的方式是對引數問 `ScalarOf`，而在泛型函式體裡，引數的型別
還是 `T`；種子是**抽象地**檢查那個函式體，所以拒絕落在宣告處，不管那支函式有沒有被呼叫過。同一個
rendering 換成 `f"{x}"`，兩個編譯器都建得起來：`inferFStr` 只 synth 洞裡的運算式並回傳 `str`，把
rendering 留給 lowering，而 lowering 是在代入之後才跑的。`zerg` 兩種拼法都在代入之後才問——`show(7)`
建得起來，`show(p)` 傳一個 struct 則是指名 `P` 的 `E9059`，那才是讀者能據以行動的診斷。這個落差的代價，
是每個由種子編譯的模組都得遵守的一條規矩：`src/stdlib/testing.zg` 用插值而不用轉換
（`raise f"assert_eq failed: {a} != {b}"`），而 stdlib 裡任何一個泛型函式體只要伸手去用 `str(x)`，
壞掉的就不是一支程式，是整條自舉鏈。

其餘語言有的，種子都有：`defer`、`del`、`with`、tuple 與 `t.0`、range 當值與當可迭代對象、optional
與整組 group-8 運算子、`init()`、`spec` / `impl`（含 provided method）、泛型函式定義、
`#[derive(Eq, Ord)]`、`Ref[T]`、struct 與 tuple pattern、block 當 `match` arm body、
`for c in s` 走訪一個 str 的 code point、`import … as` 改名，以及 `pub` module 常數。在其中幾項
上種子是兩個編譯器中**較寬**的那個——那是關於種子的事實，不是關於語言的。

**前端還剖析得動**不等於支援：拒絕可能落在 sema，也可能落在 emitter 門口。收窄 parser 是另一趟
獨立的工作，而且不急——真正重要的是第一層以外的東西不會抵達 C。

## 第三層——種子把自己的失敗說出來

`SystemError` 給的是前兩層都蓋不到的情況，它存在的理由是：另一個選項就是種子過去做的事——從
`switch` 掉進 `"0"`，然後 emit 出一支引用了沒人宣告的識別字的 C。接著 cc 會對著 `.zerg-cache`
底下、程式設計者打不開的檔案報一個真實的錯——一則指著錯誤程式的診斷。

| 情況                               | 必須發生什麼                            |
| ---------------------------------- | --------------------------------------- |
| 沒有降階的 AST 節點                | `SystemError: no lowering for <node>`   |
| 解析不到任何東西的型別             | `SystemError: <site> has no type`       |
| 從未綁定的呼叫目標                 | `SystemError: unresolved call <name>`   |
| emitter 從未註冊的 carrier／helper | `SystemError: <helper> was not emitted` |

規則是：**種子可以拒絕一支程式，也可以失敗——但它永遠不可以無聲地錯。**

## 佈局

```text
src/bootstrap/
  cmd/zerg/        # 只做 build 的 driver：旗標、呼叫 cc、exit code
  internal/
    token/         # token 種類與其拼法
    lexer/         # 原始碼文字 -> token
    parser/        # token -> AST
    ast/           # AST 節點型別
    sema/          # 名稱解析與型別檢查
    types/         # sema 所依據的型別表示
    module/        # import 解析、whole-program 攤平
    mono/          # 單態化（泛型、遞迴 enum boxing）
    emit/          # AST -> C，以及 driver 據以連結的 runtime manifest
    build/         # 一次呼叫走完管線：load -> sema -> mono -> emit
    diag/          # 診斷
```

## 已知落差

種子刻意是較窄的那個編譯器，凡是它沒有實作的，多半都會被它拒絕。這裡列的是**它沒有拒絕**的地方——它自己
沒有把程式擋下來，於是 `zerg` 成了較嚴的那一個，而 `scripts/reject-check.sh` 會把該案例標記為 `seed-gap`。

「它自己」就是整件事的全部。下面其中兩項，都曾有整整一年被算成拒絕，因為種子產生的 C 是被 **clang** 擋
下的：`-Wint-conversion` 與 `-Waddress-of-temporary` 在那裡是錯誤，在 gcc 底下只是警告，於是同一個種子、
同一支程式，在 macOS 讀起來是綠的，在 Linux 是紅的。cc 的診斷代表種子已經把那支程式 emit 出去了，而那正
是這項斷言存在要抓的事。

- **一個 unit 能吐出多少 C，這裡沒有上限。** 大到足以耗盡機器的程式在這裡是被 SIGKILL 的——沒有代碼、
  沒有位置、沒有任何可讀的東西。`zerg` 超過 `$ZERG_EMIT_MAX` 就以 `E5016` 拒收，而這是種子不會補上的
  落差：種子的存在只為了建一支程式，而那支程式遠低於任何值得設的上限。
- **本檔案沒有 import 的模組，透過帶限定的 enum variant 命名時會被接受。** 檔案只 import 了 `mid`
  （而 `mid` import 了 `lib`），此時 `lib.Colour.Red` 是整個程式攤平後才可及的名字，語言拒絕它；種子
  對任何 namespace 成員都沒有執行這條規則，而 variant 現在也成為其中之一——它讀得懂
  `mod.Enum.Variant`，因為編譯器自己的診斷登錄表就是隔壁模組的一個 enum。`zerg` 會以 `E5007` 拒絕。
- **帶預設值的 `mut &` 參數會被接受，而用到該預設值的呼叫會 segfault。** GRAMMAR#param 讓 `mut &` 只在
  該次呼叫中成立，且它的引數必須是 `mut` 的 lvalue；預設值沒有任何呼叫端變數可指。種子把預設值運算式
  emit 在該放指標的位置，於是對 `fn f(a: int, mut &b: int = 0)` 呼叫 `f(5)` 會對一個字面值解參考。
  `zerg` 在宣告處就拒絕它。
- **跨越 `defer` 的 `mut &` 引數會被接受。** GRAMMAR#param 說借用不得逃逸；種子把值交給那個 deferred
  thunk，而那裡該放的是指標。`zerg` 在呼叫處拒絕它。
- **裝不進自己參數的預設值會被接受。** `fn f(a: int, b: str = 1)` 照寫出來的樣子被 emit 出去，然後由 cc
  來報那個型別。`zerg` 在宣告處就判定一個預設值。
- **會呼叫任何東西的預設值會被拒絕，而且那句話宣稱是語言禁止它。** `struct C { c: chan[int] =
chan[int]() }`——或任何不是字面值、模組常數，或它們之間算術的預設值——都會被以「_a default value must be
  a constant expression that does not reference a parameter/field_」擋下來。語言說的正好相反：一個預設值
  「是**每次建構**時求值，而不是在宣告處求一次——裡面的運算式（一個呼叫、一個對模組常數的求和）會在每一次
  省略該欄位的建構中重跑一遍」（`docs/core/types.md`，"Field defaults"），而 `zerg` 接受它。種子是把預設值
  **逐字**回填到每一個呼叫處與建構處，而且根本不會對那個運算式做**型別判定**——`checkConstDefault` 只驗形狀，
  所以一個預設值沒有被記錄的 `ExprType`，一個呼叫會以壞掉的 C 抵達 cc。因此那個拒絕對種子而言是對的、對
  Zerg 而言是錯的：一個穿著語言規則外衣的 `NotImplemented`。這也是 `src/stdlib/testing.zg` 裡的
  `Context.events` 是 `pub` 且不帶預設值的原因——模組私有欄位必須帶一個，而一個全新 channel 唯一能有的預設值
  就是一個呼叫。
- **頂層 binding 的型別標註不會拿來對照它的值。** `answer: bool = 42` 建得起來，那個全域變數就是種子隨手
  做出來的樣子；同樣的不相符若發生在**區域** binding 上，種子是會拒絕的。`zerg` 對待頂層標註的方式與對待
  區域的一致——全域採用宣告的型別，不相符在宣告處被拒絕。
- **取用了某個函式名字的模組常數會被接受。** `const f := 1` 與 `fn f()` 並存——不論原始碼順序如何——都會被
  emit 出去，然後 cc 對著產生的程式碼報 "redefinition of 'zg_f'"：兩者都攤平進同一個頂層命名空間、同一個
  C 符號。`zerg` 在常數的宣告處拒絕這個衝突。（以函式為名的**區域**變數在兩個編譯器裡都仍然合法——那是
  遮蔽，屬於一般的作用域規則。）
- **名為 `fnptr` 的型別會撞上 seed 的 fn 值型別。** 被持有的函式存成 `zg_fnptr`
  （`typedef void (*zg_fnptr)(void)`），使用者的 `struct fnptr` 也取這個 C 名稱，所以同時持有 fn
  值與該 struct 的程式會帶著 "typedef redefinition" 抵達 cc。`zerg` 把自己造出的每個名稱都拼在 `zgh_`
  之下，與所有使用者名稱分開。
- **拿 optional 去 `match` 一個 range 會被接受。** `zerg` 拒絕該 arm。
- **收窄成 `byte` 參數的 `int` 會被接受。** 對 `fn take(b: byte)` 呼叫 `take(1000)` 會編成一次截斷，cc 則
  對著產生的 C 發出警告。`zerg` 拒絕它：`byte` 會**加寬**成 `int`，反方向則什麼都不成立，因為 byte 的算術
  本來就停在 `byte`，所以沒有任何地方需要那個方向。
- **宣告了兩次的欄位或 variant 會被接受。** `struct A { v: int; v: str }` 與 `enum E { X; X }` 在種子底下
  都建得起來也跑得動。`zerg` 兩者都拒絕——第二個 variant 永遠到不了，於是一個只提到第一個的 `match` 讀起來
  像是窮盡的，而那個 enum 其實有兩個。（重複的**參數**種子倒是抓得到。）
- **optional tuple `(A, B)?` 曾被 emit 成 `void`。** carrier 掃描在 tuple 的 C 型別命名之前就去問元素的
  `ctype()`，於是 `Opt[Tuple]` 沒被認成 carrier，函式便靜靜地什麼都沒回傳；cc 對著產生的 C 報
  "variable has incomplete type 'void'"。現在它被指名拒絕了——單純的 `(A, B)` 回傳可行，而 `zerg` 兩種都
  建得起來。這也是 **stdlib 不得使用 optional tuple** 的原因：它同樣由種子編譯，跟那裡什麼都不用 slicing
  是同一個道理。
- **持有東西的 tuple 不能被複製。** `t := (1, s)`（`s` 是 `str`），以及任何持有 `list` 或 `map` 的 tuple，
  都會被指名拒絕——"copying a (int, str) is not supported in Phase 1d iteration 2 (only Ref[T] and structs
  holding Refs)"。純量組成的 tuple 複製沒問題，持有同樣東西的 struct 也沒問題，所以這只針對 tuple。`zerg`
  兩種都複製得了：tuple 會拿到一份按形狀產生的 `_copy`，旁邊還有一份 `_drop`，那正是 `(int, str)` 在離開
  作用域時把它的 `str` 還回去的原因。
- **宣告了兩次的型別名稱會被接受。** `struct`、`enum` 與 `spec` 共用同一個命名空間——所以同一個檔案裡的兩個
  `enum E`、兩個 `spec T`，以及 `struct A` 與 `spec A` 並存，都是一個名字對上兩份宣告。種子每一種都建得起來也
  跑得動。`zerg` 拒絕這樣的一對，並在兩者種類不同時把那兩個種類講出來。兩個檔案各自的私有型別，在兩個編譯器
  裡都是兩個型別；一個檔案宣告了自己的 `P`，又在型別位置寫了 `sink.P`，種子照建，`zerg` 則拒絕，因為型別位置
  會丟掉限定詞，兩者拼起來一樣。
- **形狀不對的 `display` / `debug` override 會被接受。** docs/runtime/format.md 釘死了 override 的契約——
  `fn display() -> str`，只有值進去、它的文字出來——而 `zerg` 會在宣告處拒絕任何一個叫這兩個名字、卻收引數
  或回答別的東西的方法。種子沒有 rendering dispatch，所以那個方法對它而言就是個普通方法，程式照建。
- **巢狀深度超過 `zerg` 轉譯上限會被接受。** `zerg` 拒絕運算式、block 或型別巢狀超過 200 層的程式
  （docs/conformance.md）——它一邊數自己的遞迴，一邊量測每一棵完成的運算式樹的深度，後者才抓得到那種
  **扁平**的鏈（`1 + 1 + … + 1`、一長串方法鏈）：它在迴圈裡剖析，parser 從來沒有更深過。它的 emitter 還會
  數第三次，數的是它**走過**的那棵樹，而不是程式寫出來的那棵，這才抓得到原始碼從未寫出的深度——被回填進
  呼叫處的預設引數，就把兩者疊在一起。種子在 Go 那個可增長的 stack 上剖析，上述每一種形狀、在每一個位置
  它都接受。這個落差在收窄的方向上是無害的——種子唯一的輸入，也就是編譯器自己的原始碼，只巢狀五層——但它
  仍然是落差：種子完全不強制任何上限，而夠深的程式最終會是一次 Go 的 stack 上限 panic，而不是一則診斷。
- **`Either.Left(v)` 讀不出來；裸的 `Left(v)` 才讀得出來。** `Either` 的兩側是某個內建型別的 variant，而
  不是某個宣告出來的 enum 的，所以種子那條 enum 命名空間的路徑找不到 `Either`，回報的是名稱未定義。
  `zerg` 要求限定的那種形式（variant 一律透過它的型別具名，內建型別也不例外），這也是這裡用到它的三支語料
  程式被以該理由跳過的原因。
- **`Result[T]` 上的 `Ok(v)` 與 `Err(e)` 會被拒絕。** `zerg` 把它們讀成 Result 的 `Left` 與 `Right` pattern
  的第二種寫法；種子只認得這兩側的那兩個名字，會把它回報成型別沒有的 pattern。編譯器自己的原始碼寫的是
  `Left` 與 `Right`，所以這裡種子是較窄的那個編譯器。
- **`#[obj]` 是個未知的 decorator。** `zerg` 會把它展開成一個裝著函式值的伴生 struct 與一層泛型包裝；種子
  只讀 `#[derive(…)]`，別的都不讀。它的展開需要 closure capture，而種子同樣沒有，所以那一對裡手寫的那一半
  在這裡也一併被拒絕。
- **會捕獲的 closure 會被拒絕。** `zerg` 把 lambda 的捕獲提升成一份 per-site 的環境 struct，並透過 fn 值
  自己的 env 欄位交給那次呼叫；種子則把會捕獲的 lambda 擋下來——「a closure used as a value is not yet
  supported」——在這一項上它是較窄的那個編譯器。
- **把 closure 有預設值的參數留給預設值的呼叫會被拒絕。** 在以 `:=` 直接綁到該 literal 的名字上呼叫時，
  `zerg` 會像具名 `fn` 的呼叫那樣把它補上；種子則拿引數去對 closure 的型別，回報 _function "closure"
  expects 2 argument(s), got 1_。在這一項上它是較窄的那個編譯器。
- **`#[derive(Hash)]` 會被拒絕，以宣告型別當 key 也是。** `zerg` 會 derive `Hash`，並以 struct 或 enum 自己的
  `Eq` 與 `Hash` 當 `map` 或 `set` 的 key;seed 的受祝福集合只有 `Eq` 與 `Ord`，key 也只接受 `int` 與 `str`。它唯一
  的輸入兩者都用不到，所以在這裡它是較窄的那個 compiler，而不是錯的那個。
- **enum 上的 `#[derive(S)]`，若 `S` 是你自己寫的 spec，會被拒絕。** `derive` 中負責轉交的那一半——每個 arm
  把呼叫交給自己的 payload——是一套對任何 spec 都成立的改寫，所以 `zerg` 會把它 derive 出來。種子則兩半都
  只認一組欽定的名單，直接把程式擋下；在這一項上它是較窄的那個編譯器，而不是錯的那個。
- **spec 的 associated fn 會被拒絕。** `spec` 或其 `impl` 裡的 `fn This.f`,種子的 parser 讀到 `.` 就停下;泛型 body 裡的
  `T.f()` 是 undefined name。編譯器自己的原始碼兩者都沒用到。
- **`spec` 裡的關聯型別或關聯值會被接受。** GRAMMAR#spec-member 推導得出的只有必要簽章與 provided
  method，別無其他——spec 承載的是行為。種子讀到其中的 `type Item` 與 `BITS: int` 會照樣走下去；`zerg`
  兩者都指名拒絕。（兩者皆非的成員，像 `SIZE := 4096`，種子倒是會擋。）
- **把型別引數明寫出來的呼叫，在泛型上會被接受。** `pairup[str, int]("k", 9)` 在這裡建得起來，`id` 是泛型時
  單引數的 `id[int](7)` 也是；`zerg` 兩者都拒絕，因為 GRAMMAR 讓後置的 `[ … ]` 一律是索引，而泛型是從它的
  引數取得型別。在不是泛型的函式上，單引數的那種形狀種子倒是會擋，只是理由是它自己的。
- **裸的 variant 會被當成值接受。** GRAMMAR 說 enum 把自己的名字放進值的命名空間，而不是把 variant 放進
  去，所以一個 variant 要透過它的 enum 才到得了——`Color.Red`。種子讀得懂那種形式，卻不要求它，於是單獨的
  `Red` 在這裡仍然解析得出來；`zerg` 指名拒絕它。種子自己的原始碼不需要為此遷移，理由與「它的落差就是它
  自己的契約」相同：對於遵守規則的程式，它是 oracle，而不是規則的執法者。（在 pattern 位置上沒有落差，也
  沒有規則要執行：裸名在兩個編譯器裡都是綁定，GRAMMAR#pattern 說的就是這件事。）
- **透過 enum 具名的泛型 enum variant 會被交給 cc。** 對 `enum Box[T] { Full(T); Empty }` 而言，
  `Box.Full(42)` 是 `zerg` 唯一接受的寫法（裸的 `Full(42)` 就是上面那條 `E3079`），而種子是對著樣板而不是
  某個特化去 lowering 它：不論綁定有沒有標註型別，cc 都會把 `struct { void f0; } Full;` 報成不完整型別，
  而 `b: Box[int] = Box.Empty` 則是「_cannot bind Box to a Box[int] binding_」。這種建構沒有任何寫法能在
  兩個編譯器裡都建得起來，所以寫了它的語料程式是 oracle 的略過項。編譯器自己的原始碼沒有宣告任何泛型 enum。
- **拿 `This` 當一份宣告的名字會被接受。** `This` 是 self 型別，每個 `impl` 都寫得到它，卻沒有人宣告它，
  所以它與 `this` 一樣是保留的——但它是唯一一個被 lexer 讀成普通識別字的保留字，而種子對關鍵字表以外的名字
  沒有任何規則。於是 `struct This`、`fn This()`、`type This = int`、一個參數，以及一個 `enum` variant，
  在這裡全都建得起來，而 `zerg` 一一指名拒絕。（小寫的 `this` 種子倒是會拒絕，因為那一個確實是關鍵字
  token。）
- **目標帶著型別引數的 `impl` 會被接受，而且什麼都沒實作。** `impl Size for list[int] { … }` 與固有的
  `impl Box[int] { … }` 在這裡都建得起來：種子把整條 `GRAMMAR#impl-decl` 都剖析下來，連 `impl` 自己的
  `generics?` 也在內，接著把那個 block 掛到任何呼叫都找不到的地方，於是 `xs.size()` 的回答是「list 沒有
  這個名字的方法」——一則落在**使用處**的拒絕，離那份從未被擋下的宣告只有一步。`zerg` 拒絕的是宣告本身，
  並把形式與它的位置說出來。（帶參數的 `impl[T] Spec for list[T]` 種子倒是會擋，只是理由是它自己的：它把
  讀到的參數丟了，於是目標裡的 `T` 解析不到任何東西，答案是 `unknown type "T"`，而不是一句關於形式的話。）
- **不是 UTF-8 的原始檔會被接受。** `GRAMMAR#letter` 說原始碼是 UTF-8，所以一個夾著孤零零 `0xFF` 的檔案
  不是 Zerg 原始檔；種子從讀檔到 emit 都是以位元組為單位，沒有任何 str 不變量會被違反，於是那個位元組一路
  穿過 lexer 進到字串字面值，再以 `"\377"` 出現在 C 裡。`zerg` 是把檔案讀成一個 `str`，讀不成就拒絕並把
  路徑講出來——編碼是唯一一處它是較嚴編譯器的地方，而理由不是它多加了一條規則，是它有一個型別。
- **頂層的敘述會被接受，然後被丟掉。** `program ::= stmt-list`（`GRAMMAR#program`）是 Zerg 的 script
  mode，所以頂層的 `print 999`、`if …` 或 `for …` 都合乎文法——而一支編譯出來的程式沒有地方跑它們，因為
  `main` 之外只住著在它之前就備妥的不可變狀態（docs/runtime/package.md）。種子把每一個都剖析進
  `file.Items`，既不降階也不提一句，於是程式建得起來，什麼也不印。`zerg` 在它被寫下的那一行指名拒絕它，
  只有 `nop` 例外。這是 `zerg` **加上**的規則，而不是種子丟掉的規則，也是這裡的常態方向。
- **一次轉換只折疊寫出來的字面值，透過名字抵達它的已知值會被留到執行期。** docs/core/types.md 說
  `byte(300)` 在編譯期就被指出來，理由是「這個值是已知的」，而語言所謂的已知就是 const-expr——一個字面
  值、初始式是字面值的繫結、一個 `const`，以及它們之上的運算子。`zerg` 問的正是這個問題（填充計數
  `[v; N]` 問的也是同一個），所以 `big := 300; byte(big)`、`const N := 300; byte(N)` 與 `byte(N * 3)`
  都是編譯錯誤。種子只折疊字面值本身：這三個它都建得起來，並在它們執行到的地方 raise `OverflowError`。
  `reject-check.sh` 裡有三個案例帶著這個標記。範圍的另一端兩個編譯器停在同一個位置——一次呼叫與一個
  `mut` 繫結對兩者都不是常數——所以這個落差是區間的中段，不是它的盡頭。
- **任何兩個純量之間的轉換都會被接受，不論是哪一對。** docs/core/types.md 列出了 `T(x)` 有的那些配對、
  並說「沒有其他」——`int` 是每一對都踩著的中樞——但種子是按**形狀**降階一次轉換的，一個類別加一個寬度，
  而形狀對每一對都有答案。於是 `byte` 上的 `float(b)`、`rune(b)`、`uint(b)`，以及 `byte(3.5)`、
  `uint(3.5)`、`rune(65.5)` 與 `int(1.9)` 在這裡全都建得起來。`zerg` 逐一拒絕：來源是 `float` 就是一個
  要用動詞寫出來的決定（`E3090`，`math.trunc` 與它的三個兄弟），其他不在表上的配對則是把穿過 `int` 的兩
  步寫成了一步（`E3091`）。`reject-check.sh` 裡有十七個案例帶著這個標記，而這一章是 `zerg` 比較嚴、而不是
  反過來的地方。（種子自己的原始碼不需要遷移：`src/stdlib` 裡已經沒有任何地方寫出表外的配對，那也正是
  兩個編譯器能建出同一套標準函式庫的原因。）
- **同一個模組的兩個檔案各自宣告一個同名的私有函式會被拒絕。** 私有函式屬於宣告它的檔案
  （[package](../../docs/runtime/package.md)），所以 `zerg` 建得起這一對，每個檔案的裸呼叫都到達自己的那個
  （`examples/1g/filefns`）。種子只用模組替函式定鍵，在第二個那裡停下，說
  `function "m__helper" is already declared`；一個 `pub` 的和一個私有的並排，它也一樣拒絕，而 `zerg`
  同樣建得起來。這對 bootstrap 不花任何代價：編譯器自己的原始碼裡，沒有同一個模組的兩個檔案宣告同一個私有名字。
- **兄弟檔案的函式被裸名使用——無論是呼叫，或是當成值——都會被接受。** 檔案是隱私的單位，所以 `zerg`
  對私有的報 `E3001`、對 `pub` 的報 `E3114`，而 `f := helper` 與 `helper()` 是同一個發現。種子只用模組替
  函式定鍵，所以沒有宣告這個名字的檔案仍然到達兄弟檔案的那個。這對 bootstrap 不花任何代價：種子編譯的
  原始碼沒有裸名使用兄弟檔案的函式。`scripts/reject-check.sh` 的 `a-sibling-private-fn-named-bare`、
  `a-sibling-private-fn-taken-as-a-value` 與 `a-sibling-public-fn-taken-as-a-value` 帶著 `seed-gap` 標記。
- **沒有上界的 inclusive range 會被接受，而寫著它的那個 arm 永遠不會成立。** `GRAMMAR#range-arm` 規定
  `..=` 的上界是必要的，而剖析器把缺席的那個讀成 `nil`——那也是一支程式寫得出來的東西，`1..=nil`。`zerg`
  不論它從哪裡來都拒絕這個形式（`E3136`）。種子把缺席的上界讀成 0，於是那個 arm 對每一個值都是假的，`match`
  就一聲不響地落到它的 catch-all。`reject-check.sh` 裡有一個案例帶著這個標記。
- **行尾的 range 運算子會被接受，而下一行被讀成它的上界。** 一行 `b := x in 1..`、下一行是 `10`,有兩種讀法——
  開放 range 加上一個 statement,或 `1..10`——所以 `zerg` 拒絕在 `(` / `[` 之外結束一行的 `..` 或 `..=`
  （`E2093`）。種子的 lexer 在兩者之後都不插 `;`,於是一聲不響地採用第二種讀法。`reject-check.sh` 裡有三個
  案例帶著這個標記。
- **拿一個根本不是集合的東西當 `in` 的右邊會被接受，而由 cc 作答。** `in` 測的是成員資格，而一個集合是
  list 的元素、map 的鍵、range 的成員，或一個 error kind（[grammar](../../docs/surface/grammar.md)）；
  `3 in 5` 三者都不是，所以 `zerg` 拒絕它（`E3119`）。種子在這裡根本沒有讀這個運算子——它 emit 出
  `(3 ? 5)`，也就是少了第二個分支的 C 條件式，於是由 clang 對著沒有人寫過的生成程式碼作答。建置失敗不等於
  程式被拒絕，而這正是 `seed_refuses` 圍繞著寫的那個分別。`reject-check.sh` 裡有一個案例帶著這個標記。
- **拿一個 `spec` 當 struct 欄位的型別會被接受。** 一個 spec 是一個界限、也是一個介面，不是某個值的型別
  （[specs](../../docs/core/specs.md)），所以 `zerg` 在每一個寫得出型別的位置都拒絕它（`E9048`）。種子只
  對參數和結果問這個問題，不對欄位問，於是 `pub v: Tag` 宣告了一個沒有任何東西給得出表示法的欄位，而程式
  建得起來。`reject-check.sh` 裡有一個案例帶著這個標記。
- **把一個 box 放在 `T: Eq` 界限上會被接受，然後由 cc 作答。** 兩個 box 永遠不能按值比較
  （[specs](../../docs/core/specs.md)），所以對 `e: Sz` 的 `same(e, e)`，`zerg` 會拒絕（`E4010`）。種子
  不拿界限檢查 spec 型別的引數，產生的泛型實例參數是 `void`，clang 拒絕它。`reject-check.sh` 裡有一個
  案例帶著這個標記。
- **除以常數 `0` 會被接受，並在執行期 raise。** `x := 1 / 0` 是編譯器算得出來的值，所以 `zerg` 在那個除法
  處就作答，而不是把程式留著自己走到那裡——與在具型別的位置折疊一個字面值是同一套道理。種子在這裡什麼都不
  折疊，直接 emit 那個除法，接著由它的 runtime 檢查 raise 出來。兩者最後都拒絕了這支程式；只是其中一個是
  在程式跑起來之前做的。
- **一份 `pub` 宣告可以提到模組私有的型別。** `pub fn make() -> Secret` 與模組私有的 `struct Secret` 並存
  會被接受，於是依賴者拿得到一個它根本拼不出名字的型別的值——「一份宣告的可見度，永遠不能高於它提到的
  型別」（docs/runtime/package.md）沒有被強制。參數，以及型別是私有的 `pub` 欄位，情況也一樣。`zerg` 在
  宣告處拒絕它，因為那才是有一行可以改的一方。私有型別上的 `pub` **method** 也一樣——那是同一句話讀在
  receiver 上，而規格說「一個型別的 `pub` method 隨它一起走」，正是這一點讓它是同一條規則、而不是另一項
  客套。在鄰近的那條規則上，種子反而是較嚴的那個編譯器——它從被寫
  出來的那天起就拒絕透過命名空間提到的模組私有型別（`lib.Secret`），而且只拒絕限定的那種拼法，因為它根本
  不會把型別攤平進 importer 的命名空間。
- **模組私有的欄位，從另一個模組讀得到，也寫得進去。** 種子會要求 GRAMMAR#field 規定私有欄位必須帶的那個
  預設值——好讓外部程式碼不必提到一個它不該讀的值就能建構該型別——然後又讓那個值被讀出來。`zerg` 對讀與寫
  一視同仁地拒絕，落在使用處。
- **import 沒有遞移性，而種子不強制這件事。** 兩個編譯器都把命名空間綁進同一個程式層級的空間，所以只要
  建置過程碰得到某個模組，它過去就是每個模組都叫得出名字的模組：只 import 了 `mid` 的 `main` 仍然寫得出
  `lib.make()`。`zerg` 現在會記錄每個綁定是由哪個模組**寫下**的，並拒絕本模組沒有 import 的命名空間——同時
  仍然把它與憑空杜撰的前綴分開，後者在兩個編譯器裡都是未定義名稱。
- **編譯器 primitive 的運算元型別沒有被檢查。** 機制其實在那裡——`internal/sema/infer.go` 裡的
  `unaryIntrinsic(n, Float, Int)` 就指名了引數型別——但它不會觸發，所以 `__zrt_trunc(true)` 建得起來、印出
  `1`，而 `__zrt_trunc("hello")` 則被 emit 出去，讓 cc 對著一個沒有人寫過的暫存 C 檔提出抱怨。`zerg` 在呼叫
  處就回答這兩者（`E3094`）：primitive 是按**名字**降階成一個帶有真實簽章的 C 函式，所以錯的運算元不是變成
  cc 的診斷，就是在 C 悄悄替你轉型的地方變成一個安靜的錯答案。`reject-check.sh` 裡有兩個 case 帶著這個標記。
- **`#[test]` 函式不會被型別檢查。** 種子在 `sema.Check` 跑之前，就把每個 `#[test]` 從項目清單裡剝掉
  （`internal/build/build.go` 的 `dropTestItems`），所以 `#[test] fn t() { x: int = "no" }` 建得起來也跑得
  動，呼叫一個根本不存在的函式也一樣。`zerg` 把 `#[test]` 當成一個普通宣告上的普通 decorator，函式本體與
  其他函式一視同仁地檢查：一個編不過的測試就是編譯錯誤，在一般建置裡如此，在 `zerg test` 底下也如此。種子
  這樣剝掉對種子而言並沒有錯——它讓一般建置產生的 C 不論有沒有 `#[test]` 都逐位元組相同——但這也代表：唯一
  會跑測試的那個編譯器，也是唯一會看測試一眼的那個。
- **`assert` 不是種子認得的字，而它說出來的話點錯了 token。** `assert cond` 是出貨語言的一個敘述
  （`GRAMMAR#assert-stmt`），也是 `zerg` 獨有的關鍵字。種子的 lexer 把 `assert` 讀成普通識別字，於是整條
  敘述變成兩個接連的運算式，回來的是 _expected a newline or ';' to separate statements, found an
  identifier_——指著**條件**、而不是指著那個字——一句讀起來像「少了分號」的話，而少分號正是它唯一不是的
  問題。靠這個形狀辨認它:欄位號差了那個字加一個空格的寬度。`src/stdlib` 底下刻意沒有任何一條，因為那棵樹是
  種子編的；但它 raise 的那個**錯誤種類**（`AssertionError`，11）在這裡照樣鏡射，因為種類編號是與 runtime
  共用的 ABI，一份停在 10 的表會讓後來的種類佔走 11。
- **module 層的 `unsafe { … }` 群組不是種子讀得懂的形式，所以種子建的程式 `import "log"` 會失敗。** 它跟這裡
  其他每一條都相反:不是種子接受了 `zerg` 拒絕的東西,而是種子拒絕了 `zerg` 接受的東西——而且那個拒絕是標準
  函式庫裡的一個 parse 錯誤,跟提出 import 的那支程式本身無關。回來的是 _module "log": log.zg failed to
  parse: expected an expression, found 'unsafe'_,指在 import 的那一行,而不是指在那個群組。

  那個群組就是 `log` 的全域 logger,而它沒有別的寫法:module 狀態是不可變的（`E3056`）,而一個系統層級的
  logger 依定義就是 module 狀態。`src/stdlib` 其餘部分遵守的那條規則——待在種子讀得懂的子集裡,這也是那裡
  沒有任何 `assert` 的原因——被剛好一個模組刻意打破,而且只有那一個。其他每個 stdlib 模組仍然兩個編譯器都
  建得起來,而種子自己編的東西沒有一個 import 它。

  因此用 `bin/zerg0` 建的程式沒辦法 log——而且因為 `testing` 會 import `log`(好讓 `ctx.log` 的註記就是
  其他每一行同樣的那種行),它也沒辦法 import `testing`。兩者都不構成代價:種子只有 `build` 一個命令,
  所以它從來不跑測試,而它看得到的 `#[test]` 也在檢查前就被剝掉了(見上一條)。用 `bin/zerg` 建的兩件事
  都做得到——而除了自舉本身,這條工具鏈產出的每一支程式都是後者。

- **stdlib 檔案裡 `# zerg0: skip` 的區段，種子看到的是空行。** 種子會把它嵌入的每個模組整個編譯，而它編
  `io` 是因為編譯器 import 了它——所以在 `io` 任何地方寫下種子不降轉的形式，就算編譯器呼叫的東西都碰不到，
  也會擋住自舉。`io` 的 `File`、標準串流，以及逐行、逐 byte、逐塊的讀取器正是這種形式：泛型 `impl`、
  `Iterator`、`Either`、`Ref` cell。它們每一個都寫在一行 `# zerg0: skip` 與一行 `# zerg0: end`（或檔案結尾）
  之間，`src/stdlib/embed.go` 的 `SeedCut` 把那一段換成空行交給種子，所以其他每一行都保有原本的行號。出貨的
  編譯器把這兩行都當成註解讀。

  因此用 `bin/zerg0` 建的程式有 `io` 的整檔葉子、`Reader` / `Writer` spec 與 `io.Fd`，卻沒有 `io.open`、
  `io.create`、`io.stdin`、`io.stdout`、`io.stderr`，也沒有讀取器的 `read()` / `bytes()` / `chunks(n)`——
  對它來說每一個都是未定義的名字。

- **凍結只看得見裸名字。** 在 `for x in xs` 裡面,種子和 `zerg` 一樣拒絕 `xs.append(v)` 與 `xs = [9]`,而除此之外
  什麼都不拒絕。同一種結構改動的其他寫法 —— 穿過 **path**(`for x in p.xs { p.xs.append(v) }`)、穿過字面值
  **索引**(`xs[0]`)、把被走訪的集合**交給**一個 `mut &` 參數,以及寫入**裝著**它的東西(在 `for x in p.xs` 裡的
  `grow(p, x)` 或 `p = Box([x, x])`)—— 在種子底下全都編得過,而且真的會把正在被走訪的集合長大或重新綁定。
  `mut fn` 上的 `p.grow(x)` 是例外,但不是因為這條規則:種子在 `mut fn` 本身就把那支程式擋下來了。

  這對 bootstrap 沒有代價:種子會編譯的原始碼裡沒有一份寫了這幾種形式,而一個「種子接受、`zerg` 拒絕」的程式永遠
  不會被 `make oracle` 拿去比對 —— 它只跑種子建得起來的東西。`scripts/reject-check.sh` 裡這樣的 case 各帶一個
  `seed-gap` 標記,所以種子學會這條規則的那一天,gate 會說出來,而這一條也就跟著移除。

- **`fn main(mut &args: …)` 不會被拒絕。** 種子檢查 `main` 參數的**型別**,而 `zerg` 還檢查它是不是以值傳遞 ——
  引數清單是 runtime 交過來的,所以借用它不是 entry 有的形狀。在種子底下,那個宣告會走到 cc,得到
  _passing 'zrt_list' to parameter of incompatible type 'zrt_list \*'_。

  種子會編譯的東西裡沒有一份這樣宣告,而「種子接受、`zerg` 拒絕」的程式永遠不會被 `make oracle` 拿去比對。
  `scripts/reject-check.sh` 的 `main-borrows-its-arguments` 帶著 `seed-gap` 標記,種子問出第二半的那天它會自己退場。

- **取走 import 名字的 binding 不會被拒絕。** `zerg` 在 binding 上回報 `E4075`:namespace 只能靠寫出它的名字
  來抵達、沒有別的寫法,所以同名的區域 binding 不是遮蔽一個運算式,而是讓那個 import 在該區塊剩下的部分**再也
  拼不出來**。種子接受這支程式,並把限定名字解析成 namespace、越過那個 binding —— 這既不是兩個編譯器都聲明的
  「最內層 binding 贏」,所以它跑的是一支兩份語言定義都沒有描述的程式。

  這個衝突的另一半 —— **頂層名字**對上 namespace —— 種子確實有檢查(`declareSurface`),但只在它檢查的那套拼法
  裡:整程式攤平會把一個模組自己的宣告改名,卻讓 namespace 綁定維持原樣,所以**同一個模組內**的衝突比的是兩種
  永遠不可能相等的拼法。這正是 `lexer.zg` 的 `fn emit` 撞上 `check.zg` 的 `import "./emit"` 之後,變成四步之外
  一個什麼都沒指名的診斷的原因(#57)。

  種子會編譯的東西裡沒有一份寫成這兩種形狀,而「種子接受、`zerg` 拒絕」的程式永遠不會被 `make oracle` 拿去比對。
  `scripts/reject-check.sh` 的 `local-shadows-namespace` 帶著 `seed-gap` 標記。

- **destructuring target 裡的 struct 形狀不檢查型別名字。** GRAMMAR 導得出 `Name{ … }` 的每個位置,`zerg` 都問
  同樣三個問題——名字是一個斷言、它列出的每個欄位都存在、沒有 `..` 就要列全——所以在一個 `P` 上寫 `Q{x} := p`
  是 `E4085`,在兩個欄位的 struct 上寫 `P{x} := p` 是 `E4087`。種子有 destructuring target 這個形式,卻一條規則
  都沒有,所以這兩支程式都建得起來,而且從錯的形狀裡綁出東西。

  這對 bootstrap 不花任何代價:種子會編譯的東西裡沒有一份寫成這兩種形狀,而「種子接受、`zerg` 拒絕」的程式永遠
  不會被 `make oracle` 拿去比對。`scripts/reject-check.sh` 的 `a-struct-target-naming-the-wrong-type` 和
  `a-struct-target-missing-a-field-and-a-rest` 各自帶著 `seed-gap` 標記。

- **associated fn 在種子眼裡就是一個方法。** `zerg` 讀的是 GRAMMAR#impl-decl 自己畫的那條線——_a named
  constructor `User.from_json(…)` (an associated fn, no `this`) or a private method `u.recompute()` (uses
  `this`)_——所以 inherent `impl` 裡 body 不用 `this` 的 `fn` 不帶 receiver、要透過**型別**去叫。種子給
  `impl` 裡每一個 `fn` 都配一個 receiver,所以 `p.make(2)` 會把實例當成第一個寫下的引數傳進去,而且建得起來。

  這對 bootstrap 不花任何代價:編譯器自己的原始碼一個 associated fn 都沒宣告,而「種子接受、`zerg` 拒絕」的程式
  永遠不會被 `make oracle` 拿去比對。`scripts/reject-check.sh` 的
  `an-associated-fn-reached-through-an-instance` 帶著 `seed-gap` 標記。

- **泛型跨過 array、borrow 或函式型別不會被特化。** `zerg` 會把型別參數解出來、並代換過型別由之組成的每一種形狀;
  種子三種都不會:`fn first[T](xs: [T; 2])` 和 `fn put[T](mut &slot: T, v: T)` 會帶著它編不動的 C 走到 cc ——
  _field has incomplete type 'void'_ ——而 `fn apply[T](f: fn(T) -> T, …)` 它會用自己的話拒絕,
  _cannot use `fn(int) -> int` as `fn(T) -> T`_,那正是 `zerg` 在兩個走訪被綁在一起之前帶著的同一個缺陷。

  這對 bootstrap 不花任何代價:編譯器自己的原始碼沒有寫過跨這兩種形狀的泛型,而種子建不起來的程式是一個
  **skip**、不是一次比對。`test-data/codegen/generic_shapes.zg` 連同它的理由列在表上。

- **陣列 `[T; N]` 不是種子搬得動的值。** 種子把它降成裸的 C 陣列，而 C 不能回傳、指派或條件式地選一個，
  所以回傳陣列的函式、作為 variant payload 或元素的陣列、直接交給 `[T; N]` 參數的 literal，以及值為陣列的
  `match` 或 `if`，全都走到 cc——_void function should not return a value_、_array initializer must be an
  initializer list_。`zerg` 把陣列包進一個 struct，上面每一種都建得起來。

  這對 bootstrap 不花任何代價：編譯器自己的原始碼沒有宣告任何陣列，而種子建不起來的程式是一個 SKIP 而不是
  一次比對。`test-data/codegen/array_valued_match.zg` 與 `test-data/codegen/array_literal_elem_adopts.zg`
  連同它的理由列在清單上。

- **`impl` 目標的限定詞不會被檢查。** `zerg` 會記下 `impl` 的目標上有人打了限定詞——`impl Show for shape.P`——
  並問其他每個型別位置的限定詞都會被問的同一個問題:是一個這個檔案沒有 import 的真模組,還是一個程式裡根本沒有
  綁定過的名字。種子把限定詞丟掉、只讀裸名字,所以 `impl Show for bogus.P` 建得起來。

  這對 bootstrap 不花任何代價:編譯器自己的原始碼沒有在點名目標上寫過 `impl`,而「種子接受、`zerg` 拒絕」的程式
  永遠不會被 `make oracle` 拿去比對。`scripts/reject-check.sh` 的
  `an-impl-target-through-a-module-that-is-not-imported` 帶著 `seed-gap` 標記。

- **繞成循環的 `type` 鏈不會被拒絕，而用到它的地方永遠不會返回。** `type A = B` 與 `type B = A` 並排，底下沒有
  任何型別，`zerg` 在循環上的每個宣告回報 `E3159`。沒有東西指名這一對時，種子會把它建起來；一旦有東西指名——
  `print A(1)`——它就沿著鏈無止境地走下去，建置永遠不會結束。

  這對 bootstrap 不花任何代價：編譯器自己的原始碼根本沒有宣告任何 `type X = Y`，而一個種子不會返回的程式也不能
  當它的 oracle。`scripts/refuse-check.sh` 的 `typedef-cycle` 只拿這個問題問 `zerg`。

- **模組常數不屬於它的檔案，而兩個檔案的同名私有常數會一聲不響地答錯。** `zerg` 像對私有函式一樣，用宣告它的
  檔案替私有常數定鍵：每個檔案的裸讀取都是自己的（`examples/1g/fileconsts`），裸讀兄弟檔案的私有常數是
  `E3001`，裸讀兄弟檔案的 `pub` 常數是 `E3116`，同一個模組裡兩個 `pub` 的是 `E4077`。種子把一個模組的每個常數
  綁在同一個名字下，所以兩個各自宣告 `const LIMIT` 的檔案建得起來，而且兩邊都讀到最後一個——`zerg` 印
  `1 2` 的地方它印 `2 2`——上面每一個被拒絕的讀取也都建得起來，並答出一個值。

  這對 bootstrap 不花任何代價：編譯器自己的原始碼裡，沒有同一個模組的兩個檔案宣告同一個常數，也沒有裸讀兄弟
  檔案的常數。`scripts/reject-check.sh` 的 `bare-const-from-a-sibling-file`、
  `a-sibling-private-const-named-bare`、`two-public-constants-of-one-module` 與
  `a-third-file-reading-a-constant-two-files-keep-private` 帶著 `seed-gap` 標記。

- **兩個檔案的 `impl` 區塊替同一個型別給出同名的 associated value 會被接受。** associated value 屬於它的型別，
  不論 `impl` 寫在哪裡，所以一個檔案的 `impl P` 裡的 `K := 1` 與另一個檔案裡的 `K := 2` 並排時，`zerg` 拒絕
  （`E4077`）。種子把這一對建起來。

  這對 bootstrap 不花任何代價：`zerg` 建得起編譯器自己的原始碼，所以它們沒有這樣的一對，而「種子接受、`zerg`
  拒絕」的程式永遠不會被 `make oracle` 拿去比對。`scripts/reject-check.sh` 的
  `one-associated-value-in-two-files` 帶著 `seed-gap` 標記。

- **`for mut` 走訪它無法寫回的東西會被接受。** `zerg` 把迴圈變數綁到被走訪 collection 的槽位，所以它
  問一次寫入需要的東西：這個 scope 可寫的 collection（不可變的 `xs` 是 `E3006`）、以及凍結拼得出的 place
  （呼叫結果是 `E3164`）。種子兩者都建起來，改了一個沒有人讀的值。

  這對 bootstrap 不花任何代價：編譯器自己的原始碼沒有用 `for mut` 走訪不可變的 collection 或呼叫結果。
  `scripts/reject-check.sh` 的 `for-mut-over-an-immutable-list` 與 `for-mut-over-a-call-result` 帶著
  `seed-gap` 標記。

- **在迴圈裡 `del` 一個迴圈沒宣告的名字會被接受。** 下一圈是之後的路徑，所以 `zerg` 會拒絕它（`E3168`），
  除非緊接著是 `break` 或 `return`。種子的 `del` 只撤銷名字、什麼都不釋放，所以它建出的程式是安全的，缺的只是
  那個拒絕。

  這對 bootstrap 不花任何代價：編譯器自己的原始碼不在迴圈裡 `del` 任何東西。`scripts/reject-check.sh` 的
  `a-del-in-a-loop-of-an-outer-name` 帶著 `seed-gap` 標記。

- **`for mut` 會丟掉種子沒寫回的編輯，而且什麼都不說。** 種子綁一份 copy，在一輪跑到結尾時寫回，
  而且只對以名字或欄位指名的 list 這樣做。所以當這一輪以 `continue` 或 `break` 離開、被走訪的是陣列、
  或經由索引（`g[0]`）到達時，編輯都會被丟掉：每一種都印出迴圈之前的值，而綁定槽位本身的 `zerg`
  印出編輯後的值。

  這對 bootstrap 不花任何代價：編譯器自己的原始碼沒有寫任何 `for mut`。`test-data/codegen/for_mut`
  放兩者一致的形狀給 `make oracle`；`test-data/codegen/for_mut_more` 放這些，只由 `zerg` 執行。

- **variant pattern 的限定名不會被檢查。** 種子讀單獨的 variant 名，丟掉寫在它前面的 enum，所以 `Nope.Red`
  對一個 `Colour` 會走進那個 arm，`E.A | F.B` 對一個 `E` 也一樣。`zerg` 不論 pattern 在哪裡，都拿限定名去比
  subject（`E4074`）。這對 bootstrap 不花任何代價：編譯器自己的 pattern 寫的都是 subject 的 enum。
  `pattern-qualifier-names-nothing` 與 `a-wrong-qualifier-inside-an-or-pattern` 帶著 `seed-gap` 標記。

- **帶 payload pattern 的 arm 會涵蓋它的 variant。** 種子把任何指名某個 variant 的 arm 都算成涵蓋它，所以
  `A(0)` 搭 `E.B` 對它來說是 exhaustive 的，而 `E.A(1)` 得到的是 `E.B` 那個 arm 的答案：最後一個 arm 是降階裡
  不測試的 `else`。`zerg` 只在每個 payload 位置都比對一切時才把 arm 算進去（`E4019`）。這對 bootstrap 不花任何代價：
  編譯器自己的 payload 都是名字。`a-literal-payload-does-not-cover-its-variant` 帶著 `seed-gap` 標記。

- **第一個 arm 是 `T?`、後面的 arm 是 `T` 的 `match` 會走到 cc。** 種子拒絕另一種順序，但它從 optional
  那個 arm 取得 match 的型別，再讓單純的值進去，於是兩者降階成同一個條件式，被 clang 拒絕。`zerg` 不論順序
  都拒絕這一對（`E3021`）。這對 bootstrap 不花任何代價：編譯器自己的 arm 型別都一致。
  `a-match-answering-an-optional-then-a-value` 帶著 `seed-gap` 標記。

- **固定寬度階梯在這裡建得起來。** `i8`…`i64`、`u8`…`u64` 與 `f64` 不是 Zerg 型別：五個純量在邊界上
  本來就各是一個固定的 C 型別,`zerg` 會具名拒絕寬度（`E3166`）。種子宣告了它們，建得起 `i32(5)` 與
  `fn f(x: i32)`,所以在這裡它是比較寬的編譯器。這對 bootstrap 不花任何代價：編譯器自己的原始碼沒有指名任何
  寬度。`fixed-width-*` 案例帶著 `seed-gap` 標記，只有兩者都拒絕的 `fixed-width-f16` 例外。

- **`f32` 在這裡有數值 profile。** 在 `zerg` 裡 `f32` 是儲存格式：它只與 `float` 互轉（`E3172`）、不接受任何
  運算子（`E3173`）、也沒有 rendering（`E3174`）。種子把它當作固定寬度的浮點數，所以 `int` 上的 `f32(n)`、
  `int(x)`、`x + x`、`x == x`、`-x` 與 `print x` 在這裡都建得起來。這對 bootstrap 不花任何代價：編譯器自己的
  原始碼沒有指名 `f32`。種子接受的 `f32-*` 案例帶著 `seed-gap` 標記。

- **`sizeof[T]` 與 `alignof[T]` 在這裡建得起來。** 兩者都不是 Zerg 的 built-in:原始型別的大小由語言固定,
  `p.offset(n)` 以指向的元素計數,`zerg` 會具名拒絕兩者（`E3167`）。種子計算佈局並印出 `8`。這對 bootstrap
  不花任何代價：編譯器自己的原始碼不要求任何佈局。`sizeof-builtin` 與 `alignof-builtin` 帶著 `seed-gap` 標記。

- **`#[test]` 之後的 decorator 會被丟掉。** `#[test, derive(Eq)] fn t()` 與 `#[test, sealed] fn t()` 在這裡
  建得起來：種子在列表裡找 test 標記，其餘的不理。`zerg` 逐項問它是否適用於那個宣告，並拒絕第一個不適用的
  （`E2066`）。這對 bootstrap 不花任何代價：編譯器自己的測試每個只帶一個 decorator。`derive-after-test-on-a-fn`
  與 `sealed-after-test-on-a-fn` 帶著 `seed-gap` 標記。

- **optional 欄位上的 derived `Eq` 在這裡建得起來。** 持有 `Node?` 的 struct 上的 `#[derive(Eq)]` 在種子下
  能編譯，持有 `int?` 的則會到達 cc。`zerg` 在 decorator 處拒絕該欄位的比較（`E3039`、`E4038`）。這對
  bootstrap 不花任何代價：編譯器自己的 derived 型別不持有 optional。`derived-eq-over-a-carrier-field`
  帶著 `seed-gap` 標記。

- **stack 溢位在這裡不是 abort。** `zerg` 讓每個可能被一次呼叫再進入的函式，在開頭對它 stack 的界限做一次檢查，
  所以那裡的溢位會以一般的 `StackOverflowError` unwind:待決的 `defer` 照跑,`guard` 也接得住它
  （docs/code/errors.md）;它也會拒絕陣列超出那次 unwind 所剩空間的遞迴函式（`E4127`）。種子不產生檢查、也沒有
  `E4127`,所以它建出來的程式保留 runtime 的具名 fault:同一行 `StackOverflowError: stack overflow` 與狀態 1,
  不跑任何 `defer`。種子保留了這個 kind 的編號並拒絕建構它，所以兩個編譯器在其餘每個 kind 上都一致。這對
  bootstrap 不花任何代價:`bin/zerg` 由它自己重建，所以出貨的編譯器帶著那次檢查。

- **由長度填入的 `bool` 值參數在這裡建得起來。** 種子沒有值 generic:它把 `[N: bool]` 讀成型別參數，把指名它的
  陣列長度當成沒有限制，所以 `fn count[N: bool](xs: [int; N])` 拿到 `[int; 2]` 會建置並執行。`zerg` 把 `N` 解成
  那個長度，並拒絕把長度填進 `int` 或 `uint` 以外的值參數（`E4010`）。這對 bootstrap 不花任何代價：編譯器自己的
  原始碼不宣告任何值參數。`length-into-a-bool-value-parameter` 帶著 `seed-gap` 標記。

- **泛型 `type` 在這裡建得起來。** `type Pairs[T] = list[T]` 不是 Zerg:GRAMMAR#type-decl 不帶泛型，參數化的
  newtype 是泛型 `struct`,`zerg` 會在 `[` 處具名拒絕（`E2098`）。種子讀進參數並建出這個 alias。這對 bootstrap
  不花任何代價：編譯器自己的原始碼不宣告泛型 `type`。`a-generic-type-alias` 與
  `a-generic-type-alias-over-a-tuple` 帶著 `seed-gap` 標記。

- **容器上的 spec `impl` 在這裡被接受。** `impl Size for list[int]` 不是 Zerg:實作以型別的名字為鍵，
  內建容器沒有名字，`zerg` 會具名拒絕（`E2099`）。種子接受這個 impl,只拒絕對它方法的呼叫。這對 bootstrap
  不花任何代價：編譯器自己的原始碼不在容器上實作 spec。`a-spec-impl-on-a-builtin-container` 帶著 `seed-gap`
  標記。

- **沒有欄位提及的參數在這裡被猜出來，有位置時則交給 cc。** 以 `struct B[C, T] { pub xs: list[T] }` 為例，
  裸的 `b := B([3])` 在種子下建得起來，`C` 由種子自行填上；`b: B[byte, int] = B([3])` 則以型別不相容的
  初始值抵達 cc。`zerg` 從建構所落的位置取得 `C`,和 generic `fn` 呼叫的結果一樣，並拒絕裸的寫法（`E4095`）。
  這對 bootstrap 不花任何代價：編譯器自己的原始碼不宣告這種型別。

## 修改種子時

讓一項改動可以放心進行的不變量：**自舉原始碼所產生的 C 不得變動**。若那是真正的死碼移除，前後產生的 C 會逐位元組
相同；若不相同，那個差異就是這項改動真正的影響半徑。

```sh
zerg0 build --emit c src/compiler/zergc_seed.zg > after.c  # 與改動前的擷取結果比對
go build ./... && go test ./...                            # 種子自己的測試（只有單元測試）
make build                                                 # 而且自舉鏈仍能閉合
```

種子只由單元測試覆蓋。`test-data/` 語料描述的是語言，因此歸自舉編譯器所有，由 `make corpus` 執行——見
[`src/compiler/README.md`](../compiler/README.md)。

想把語言覆蓋率加回這裡，幾乎總是錯的選擇：自舉編譯器才是語言生長的地方。種子只需要好到足以建出它。
