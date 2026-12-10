# Zerg 型別（Types）

原始純量、你宣告的 `struct` / `enum` / tuple、一個值如何建構,以及一種型別如何轉換成另一種。屬於
[語言參考](../language.zh-TW.md) 的一部分。亦有 [English](types.md) 版本。

## 原始型別（Primitive Types）

一組精簡且固定的集合——三種整數寬度（signed `int`、unsigned `uint`、以及 `byte` octet）、碼位 `rune` 與 double
`float`。它們旁邊**沒有固定寬度階梯**：每一個在邊界上都已對映到固定的 C 型別（[FFI](../runtime/ffi.zh-TW.md)），
所以 `i32` 或 `u8` 什麼都沒加，而 C 的平台寬度是只用在邊界的別名（`c_int`、`c_size`……），不是語言型別：

| 型別    | 說明                                           |
| ------- | ---------------------------------------------- |
| `bool`  | `true` / `false`                               |
| `byte`  | unsigned 8-bit——Zerg 的 char                   |
| `rune`  | 單一個有效的 Unicode code point                |
| `int`   | signed 64-bit 整數                             |
| `uint`  | unsigned 64-bit 整數                           |
| `float` | IEEE-754 double（f64）                         |
| `f32`   | IEEE-754 single——一種儲存格式                  |
| `str`   | immutable 的 Unicode 文字（不含 embedded NUL） |

`nil` 不是一個自己的型別——它是 `T?` 的 placeholder 值（[Null-safety 與錯誤處理](../code/errors.zh-TW.md));
而 `str` 在記憶體裡以 NUL 結尾,是 C 邊界的事（[FFI](../runtime/ffi.zh-TW.md)),不是這個型別的性質。

有兩種形式會**答出 `nil`**、而它們的外表看不出來:沒有 `-> type` 的 `fn`（`GRAMMAR#fn-decl`),以及最後一個
statement 不是 expression、或根本沒有 statement 的 **block**（`GRAMMAR#block`）。它們答出來的是一個「不存在」,
而**不存在不是任何位置握得住的值**——它沒有寬度、沒有儲存、也沒有 rendering。所以 `x := f()` 與 `z := { nop }`
會被帶位置拒絕,`print f()`、f-string 的 `{f()}` 與 `str(f())` 也一樣;由它組成的**容器**同樣如此:`[f()]` 與
`(f(), 1)` 往下一層仍然是儲存。真正接受「不存在」的位置是 `T?`,也就是 `z: int? = { nop }` 寫的那件事——一個
carrier 把位置往內移並包起來,正是[型別系統](type-system.zh-TW.md)說「位置可以 wrap」的那條規則。

因此 `i8` … `i64`、`u8` … `u64`、`f16` 與 `f64` 都不是型別，指名其中一個的程式會被**具名**拒絕——_E3166 `i32`
is not a Zerg type — the integers are `int`, `uint`, `byte` and `rune` and the float is `float`_。寬度不過是普通的
identifier、不是關鍵字，所以沒有這條規則的話 `i32(5)` 會讀成拼錯的呼叫。**seed** 建得起也跑得動它宣告的階梯，這是記在
它自己名下的落差。`f32` 不在階梯上：它是一種儲存格式（見下方）。

- **整數溢位與除以零會 raise**（`OverflowError`、`DivideByZeroError`）——這是一次 **abort**、不是值
  （見 [Null-safety 與錯誤處理](../code/errors.zh-TW.md)）；`int`/`uint`/`byte`/`rune` 絕不環繞
  （要環繞就用下方的 `+%`/`-%`/`*%`）。
- **`float` 依 IEEE-754：** 溢位 → `±Inf`、無效運算 → `NaN`，兩者都不 raise；`NaN` 與任何值（含自己）都不相等。
- **`str` 以 `rune` 迭代、不可索引**——想要原始位元組就用 **`bytearray(s)`**（可能含 NUL 的二進位也用它，
  `str` 永遠不含 NUL），要碼位就用 **`runearray(s)`**。兩者各自命名它建出來的 list——`bytearray` **就是**
  `list[byte]`、`runearray` **就是** `list[rune]`，同一個型別的較短名字，處處可與展開寫法互換，**不是**
  strong typedef（見 [Collection](../code/collections.zh-TW.md)）。
- **`rune` 的值域不是一個區間**，這讓它成為唯一以**述詞**（predicate）而非上下界界定的 scalar：一個碼位是
  `0..=0x10FFFF` **扣掉** UTF-16 的 surrogate 區間 `0xD800..=0xDFFF`，那些不是字元。所以 `rune(0xD800)` 會
  raise `OverflowError`，即使那個數字綽綽有餘地放得進這個型別的 32 bit；而 `r: rune = 0xD800` 是同一條規則
  對一個已知值給出的編譯錯誤。這也是 `rune` 不是 32 bit 整數的原因：`i32` 會是一個區間，`rune` 不是。

### 儲存格式（Storage formats）

**儲存格式**是一種原始型別：它用比計算所用型別更少的位元組來存放一個數，而且自己**沒有數值 profile**。目前建好的
只有 `f32`：IEEE-754 binary32，四個位元組，替 `float` 儲存。它為緩衝區而存在——權重、activation、快取——在那裡
`list[float]` 要花兩倍的記憶體與兩倍的頻寬；`list[f32]` 每個元素佔四個位元組。它沒有重開上面的階梯：寬度是第二種
計算方式，而儲存格式是把在唯一那個浮點數型別裡算出的值**存起來**的方式。8-bit 格式 `fp8` 與 `bf8`（#564）屬於
同一類；`f16` 與 `bf16` 尚未決定。

- **它只與 `float` 互轉。** `f32(x)` 把 `float` 捨入到最接近的 binary32（超出範圍的是 `±Inf`，與 `float` 溢位
  一樣），`float(v)` 則把它精確地放寬回去。其他每一對都要經過 `float`，而且會這樣說——_E3172 `int(…)` over
  f32_ 要你寫 `int(float(v))`。
- **浮點字面值會採用它**，就像採用 `float` 一樣：`w: f32 = 1.5` 與 `list[f32]` 位置上的 `[0.5, 1.5]` 都在
  `float` 裡計算、在存入時捨入一次。`float` 的**值**不會被採用——`w: f32 = x` 是 _E3033_；請寫 `f32(x)`。
- **沒有任何運算子接受它**——算術、比較、`==` 與 `in` 都是 _E3173_。值要先放寬、在 `float` 裡計算、再存回去：
  `f32(float(a) + float(b))`。
- **它沒有 rendering。** `print v`、`str(v)`、f-string 的 `{v}`，以及握有它的複合型別都會被拒絕（轉換是
  _E3172_，其餘是 _E3174_）；請 render `float(v)`。它也不能 derive `Eq`、`Hash` 或 `Encode`。

除此之外它是一個普通的值：binding、欄位、參數、回傳值、元素與 map 的值都可以是它。

### 整數運算（Integer operations）

- **Bitwise**——`&`、`|`、`^`、`~`（and、or、xor、complement）與位移 `<<`、`>>`，適用 `int`/`uint`/`byte`。`>>` 對 signed
  `int` 是 **arithmetic**（補符號位）、對 unsigned `uint`/`byte` 是 **logical**（補 0）——由型別的正負號決定，所以不
  需另設 logical-shift 運算子；位移量**超出型別寬度**——負數、或 ≥ 寬度——會 raise（`OverflowError`）。
  這些 desugar 到 spec，所以 user type 可多載：在宣告的型別上 `a & b` 就是取自其 `BitAnd` impl 的
  `a.bitand(b)`，而 `|` `^` `<<` `>>` 分別是 `bitor`（`BitOr`）、`bitxor`（`BitXor`）、`shl`（`Shl`）與
  `shr`（`Shr`），位移距離是 `int`。前綴的 `~a` 是取自 `Not` 的 `a.bitnot()`：和兄弟們一樣帶 `bit`，
  因為 `not` 是關鍵字（見 [內建 spec](specs.zh-TW.md)）。沒有該 impl 的宣告型別由運算子自己的錯誤碼
  拒絕，並點名它缺的 spec。bitwise **符號**永不與邏輯 **關鍵字** `not`/`and`/`or` 撞臉。
- **Wrapping**——`+`、`-`、`*` 溢位 raise；**`%` 後綴**的 `+%`、`-%`、`*%`（及一元 `-%`）改為 **mod 2^n 環繞**——供
  hashing、checksum、bit-mixing 這類「刻意繞回」的場景。**checked** 版已經是 `guard { a + b }` → `Result`（不需
  `checked_*`）；**saturating** 延後。
- **`int` 與 `uint` 是兩個型別,絕不相混**——`int + uint` 是 compile error,而且**不是特例**:運算子的兩個運算元
  必須已經是同一個型別,不論哪一對(見下)。這一對值得單獨點名,是因為 C 的答案才是地雷——在那裡有號運算元會轉成
  無號,所以 `-1 < 1u` 是 false。顯式 cast 一側:`int(u) + i`。
- **除法與餘數**——`/` 與 `%` 採 **Euclidean** 定義：餘數**恆為非負**（`0 ≤ a % b < |b|`），且
  `a == (a / b) * b + a % b` 對任何正負號都成立，所以 `a % n`（n>0）對任何 `b` 都是合法的 index/bucket。這是數學上
  canonical 的 `div`/`mod`、而非 C 那種號隨被除數的 truncation。那要付多少代價是實作的事,不是本頁作出的承諾:那個修
  正是幾個指令,一個實作在**能證明兩個運算元都非負**時**可以**把它省掉,而今天的參考編譯器是無條件產生它的。
  `a / 0` 與 `a % 0` raise `DivideByZeroError`，`INT_MIN / -1` 溢位
  （`OverflowError`）；truncating 與 flooring 變體屬 stdlib（延後）。
- **`//` 的結果恆為 `int`**——`a // b` 就是同一個 Euclidean 除法，只是換一種寫法讓讀者一眼看出結果是整數、
  不必先看運算元。兩個整數時它**就是** `/`：語言只有**一條**整數除法規則，再加一條對負除數行為不同的
  規則會是陷阱而非功能。兩個 `float` 時它以 double 相除，再經過 `int(x)` 用的同一道範圍檢查落回 `int`，
  所以 `7.5 // 2.0` 是 `3`、`-7.5 // 2.0` 是 `-4`，不需要 `int(...)` 來回一趟（`7 // 2.0` 也一樣——untyped 的
  `7` 從它的運算元採用 `float`）。`/` 完全不變、維持型別驅動
  ——`int / int` 是 `int`、`float / float` 是 `float`——因為已具型別的 `int` 值永遠不會隱式變成 `float`
  （見下方「數值字面值」）。`//` **不會**開啟註解——Zerg 的註解以 `#` 起始。

### 有型別的位置（Typed positions）

底下有好幾條規則講的都是**一個值遇上一個宣告型別** —— 什麼放得進去、字面量採用什麼、什麼會被拒絕。它們需要的是同
一個問題的答案,所以那個答案只講一次、講在這裡,其他規則引用它:**一個有型別的位置**,就是語言已經知道要什麼型別的
地方。

它們是這些,而且這份清單是**窮盡的**:

| 位置                      | 例子                           |
| ------------------------- | ------------------------------ |
| 有型別的 binding          | `x: byte = e`                  |
| assignment                | `x = e`（`x` 已宣告）          |
| `return`                  | `return e`                     |
| 引數                      | `f(e)`                         |
| 參數的預設值              | `fn f(x: byte = e)`            |
| 欄位的預設值              | `struct P { x: byte = e }`     |
| struct 字面量的欄位       | `P(e)`                         |
| enum variant 的 payload   | `Shape.Line(e)`                |
| list 字面量的元素         | `xs: list[byte] = [e]`         |
| map 字面量的 key 與 value | `{e: e}`                       |
| 寫進 map                  | `m[k] = e`                     |
| 容器方法的引數            | `xs.append(e)`                 |
| channel send              | `ch <- e`,以及 `select` 的 arm |
| `??` 的 fallback          | `x ?? e`                       |
| 另一個運算元              | `a + e`                        |

位置是**結構性**的,不是語法上的:它取決於這個運算式**對它外面那個構造來說是什麼**,而不是它怎麼被寫出來。**分組用
的括號不是位置** —— `(e)` 跟 `e` 是同一個位置 —— 這正是「用位置陳述的規則」不會被多打幾個括號繞過的原因。

**一個位置可以把值包起來;絕不改值的型別。** 位置替值建的東西是 carrier(下一段)或 spec 的盒子
([Spec 與 Generics](specs.zh-TW.md))——裡面的值保持自己的型別。放不進位置的值會被拒絕,修法是**寫出來**的轉換
`T(x)`(下方「型別轉換」)。

**carrier 不會終結一個位置——它把位置往內移一層。** 當宣告的型別是 `T?`、`Result[T]` 或 `Either[X, Y]` 時,真正跟
值相遇的是它的 **payload**,而那個 payload 就是同一個位置:`x: int? = e` 把 `e` 放在 binding 的位置上、對著 `int`;
`return Either.Left(e)` 則把它放在 `return` 的位置上。底下每一條規則在那裡讀到的都是 `T`,永遠不是外面那層 wrapper。

這份清單是一次一個靜默 miscompile 長出來的——每一個編譯器還沒被告知的位置,都是一個被靜默放進不合身型別裡的值,
carrier 的情形也在內(`x: float? = i` 印出 `5`;`Left(300)` 放進 `Result[byte]` 靜靜被截斷)。這份清單是契約:一個
新的語法形式欠一個「這是不是有型別的位置」的答案,而答案屬於這裡。現在每一個位置都會拒絕別的型別的值,並說出它在
哪裡拒絕。

**放不進去的字面量在每一個位置都被拒絕,包含另一個運算元。** `b: byte = 1` 之後 `b + 300` 是編譯錯誤:`300` 不是
`byte` 的值,所以它不採用,剩下的就是一個 `byte` 對著一個 `int`——兩個型別,沒有運算式。它以前會把整個運算式改定型
為 `int` 並印出 `301`,而那讓運算元這個位置成為唯一一個「字面量逃掉了那個本來要拿來量它的範圍」的地方。

### 型別從哪裡流進來——四個 carve-out

型別是**由下往上**算出來的:一個運算式的型別來自它的組成。有四個 carve-out——**而且只有這四個**——讓宣告的
型別往另一個方向流,流進一個無法為自己發言的運算式:

- **(a) 字面量的型別。** **未定型字面量**採用它所落位置的型別,並**在該型別中計算**(見下方「數值字面量」)。
- **(b) 複合值的型別。** **沒有元素能為自己發言的複合字面量**——`[]`、`{:}`,以及在 `list` 與 `[T; N]` 陣列
  之間做選擇的填充形式 `[v; N]`。空的 `{:}` 會以它所落的 typed position 的型別建出來。不是 typed position
  的地方什麼也不給它——`if` 或 `match` 的分支、tuple 的元素、`x := [{:}]` 的元素、`print` 的運算元——在那裡它
  會被拒絕:_E3034 this expression gives the empty map `{:}`, which has no type of its own_,除非外層宣告的
  型別先回報了不相符。
- **(c) closure 的參數型別。** closure **省略的 `: type`**,取自它被檢查所對的那個函式型別;從未遇到期望型別
  的省略型 closure 是錯誤。
- **(d) carrier 的 payload 型別。** 值、`Err` 或 `nil` 進入 `T?`、`Result[T]`、`Either[X, Y]`——payload 是同一個
  位置,只是往內一層。

**值泛型**也不是第五個:函式的 `N` 是**從**引數型別推出來的（`fn sum[N: int](xs: [int; N])`）,跑的方向與
這裡其他所有東西相同。

**只有四個**這件事是被檢查的、不是被宣稱的:`make layering` 把 seed 的雙向 checker 綁在這份清單上——它把
期望型別推進去的節點種類就是這些、沒有別的——並要求 `zerg` 的推導家族完全不接受期望型別。要多一個
carve-out,gate 一定會把它指名出來。

轉換**不是第五個 carve-out**:這四個決定的是運算式**還沒有的**型別,而轉換改的是它已經有的型別。

### 數值字面量（Numeric literals）

數值字面量是 **untyped** 的——它採用它的 **position** 要求的型別,在上面任何一個有型別的位置,並在**編譯期**檢查。
沒有 position 要求時,整數字面量預設為 `int`、帶小數/指數的字面量（`1.0`、`1e3`）預設為 `float`；
非十進位 `0x…` / `0o…` / `0b…` 也是普通整數字面量。

- 字面量**放不進**要求的型別 → **compile error**（`byte = 300`、`uint = -1`、超過 i64 的 `int` 字面量）——不是
  runtime overflow。它是寫出來的轉換的常數雙生(`byte(300)`,
  [型別轉換](#into--一個普通的轉換-spec)):目標的型別是已知的、值也是已知的,所以答案現在就是已知的。

- **有型別的 `float` context 接受一個 untyped 整數字面量——而且只接受字面量**:`x: float = 1` 合法(字面量採
  用),而 `x: float = i`(`i` 是 `int` 值)是一次**轉換**、要寫出來——`x: float = float(i)`。帶小數或指數的字面
  量(`1.0`、`1e3`)從一開始就是 `float`、絕不是 `int`。

- **字面量是採用,值是轉換,而這兩者值得分清楚。** `b: byte = 5` 寫下一個 byte,完全沒有轉換;而
  `b: byte = n`(`n` 是 `int` 值)是一次**轉換**,而轉換要寫出來:`b: byte = byte(n)`,它在執行期可能 raise
  `OverflowError`。採用在編譯期定案;寫出來的轉換才會執行。

  偏離字面量預設的採用是一個 **lint** 發現(`L502`)——`1.5 + 1` 會被報而 `1.5 + 1.0` 不會——因為讀
  `xs: list[byte] = [1, 2]` 的人應該在頁面上看見 byte,而不是從宣告去推斷它。它是建議而不是語言規則。這個
  finding 會指名每一個字面量,並給出讓型別現形的寫法——`float` 用 `1.0`,而型別本身沒有字面量形式時則用
  `byte(1)`。

- **一個由字面量組成的運算式,本身就是一個字面量。** `100 + 100` 裡沒有任何東西自帶型別,所以整個運算式一起採
  用:`x: byte = 100 + 100` 是 byte 算術,答案 `200`。每個組成都在運算子執行**之前**先對著目標型別量——
  `x: byte = 300 - 100` 被拒,指名的是 `300`,不是它會變成的 `200`——而之後的算術就是目標型別自己的算術,所以
  `x: byte = 200 + 100` 同樣被拒。`float` 目標會讓運算子成為 float 運算子:**`x: float = 1 / 2` 是 `0.5`**,
  因為兩個字面量在 `/` 執行之前就已經是 float 了。

  除以常數 `0` 在任何地方都是編譯錯誤,不論是否可達——與「放不進去的字面量」是同一個論證,只是發生在那個「不需
  要任何型別出錯就會失敗」的運算子上。

- **界限由 position 決定。** 一個整數字面量在沒有東西要求別的時候對著 `int` 量,在 `uint` position 上則對著
  `uint` 量——所以 `u: uint = 18446744073709551615` 就是那個值、不是錯誤,而 `x := 18446744073709551615` 與
  `int(18446744073709551615)` 仍然被拒。**兩個**界限都超出的字面量,不論在什麼 position 都是編譯錯誤:那不是這
  台機器裝得下的數。

## 使用者定義型別（User-Defined Types）

宣告你自己的**積型別**（`struct`）與**和型別**（`enum`），兩者都可對 `[...]` 泛型化。

**宣告出來的型別，名字就是一個普通的 identifier**（[GRAMMAR#type-ident](../../GRAMMAR)）：名字不決定一個東西
是什麼。`Point` 之所以是型別，是因為有一個 `struct Point` 宣告了它；`point` 也一樣，`struct _Box` 也一樣。型別
用 PascalCase 是這套函式庫遵循的**慣例**，編譯器不強制。

`Point(1, 2)` 是建構、`point(1, 2)` 是呼叫，靠的是各自**被宣告成什麼**，不是怎麼拼——兩者共用一個命名空間，
所以同時宣告 `struct Fine` 與 `fn Fine` 是一個把兩者都指名的錯誤，一個名字在任一時刻最多只有一個意思在作用域裡。
呼叫一個沒有任何宣告的名字，是未定義的名字（`E4016`）；呼叫一個宣告過、但不是 `struct` 的型別，訊息會說出它是
哪一種（`E4064`）。

在 0.2.0 之前，第一個字母**就是**那條規則，而它的代價大於它買到的東西：`fn Fine` 是一個合法卻叫不動的宣告、一個
型別不能叫 `_Box`（只因為 `_` 根本沒有大小寫）、而 `point(1, 2)` 被拒絕時指名了一個程式從沒寫過的型別。

**可見性（`pub`）**——每個宣告（型別、欄位、函式）**預設 private，只在自己的 module 內可見**；在前面加 `pub`
才會匯出、供他處使用。mutability 是另一條獨立的軸、**不**在這裡宣告：它屬於**實例（instance）**（也就是
binding；見 Values & Memory），絕不屬於欄位或型別。module 與 package 是什麼，以及可見性、coherence、entry point
如何跨越它們，見 [Module、Package 與 Program](../runtime/package.zh-TW.md)。

```text
struct Node {
    value: int
    next:  Node?            # 自我參照——自動 boxing（見 Values & Memory）
}

enum Either[X, Y] {         # 泛型 sum type
    Left(X)
    Right(Y)
}
```

泛型 **`enum`** 建好了,每一次應用一份特化,而且遞迴的那種不需要指標:
`enum Tree[T] { Leaf; Node(T, Tree[T], Tree[T]) }` 會像任何遞迴型別一樣把自己那個槽自動裝箱。一個變體解出它
**提到**的參數,其餘由位置補上——`Either.Left(1)` 對 `Y` 什麼都沒說,所以它寫在型別所在的地方,而沒有位置的
建構是 _E3156_。
有了 `enum Two[A, B] { L(A); R(B) }` 與一個 struct `P`,由這種變體組成的 list 或 map literal 會把各元素解出的
結果合起來:`[Two.L(P(1)), Two.R(2)]` 是一個 `list[Two[P, int]]`。元素必須一致,順序不論:每個參數都解出之後,
對某個參數給出不同答案的元素是 _E3036_,並指名那個 payload;沒解出 `B` 的 `[Two.L(P(1)), Two.L(3)]` 則是
_E3156_。tuple 不會被合併,所以 `[(1, Two.L(P(1))), (2, Two.R(2))]` 是 _E3156_。跟一般 enum 的一樣,泛型 enum
的變體也要透過它的 enum 來指名:裸的 `L(1)` 是 _E3079_。

泛型 **`struct`** 建好了。宣告是一個 **template**,一次應用(`Box[int]`)是一個以那個名字存在的普通型別。
一次建構**從它自己的引數解出參數**,那是[型別系統](type-system.zh-TW.md)對一次呼叫定的規則,而建構就是一次
呼叫:`Box(7)` 不論寫在哪裡都是 `Box[int]`,而 `b: Box[str] = Box(1)` 解出 `Box[int]` 之後在**繫結處**被拒——
與 `x: float = id(5)` 走的是同樣兩步。一次使用還可能寫錯的東西各自被拒收:引數個數不對(`E4093`),以及指名
template 卻沒寫引數(`E4094`)。

沒有任何欄位型別提到的參數——**phantom**,例如 `struct List[C, T] { pub items: list[T] }` 的 `C`——是引數解不出的
那一個，所以它來自**位置**,和 generic `fn` 呼叫的結果一樣:`n: List[U32, int] = List([1, 2])` 從引數解出 `T`,
從繫結取得 `C`。`return`,以及參數不提及被呼叫者任何型別參數的引數，也都是位置。引數先解，位置只補上它們留下
的部分。沒有位置的建構，例如 `b := List([1, 2])`,是 _E4095_。在宣告檔以外，實作 `New` 的型別透過它建構，參數
寫在型別上:`List[U32, int].new(xs)`。

一個型別參數會**穿過**一次應用被帶下去:`fn get[T](b: Box[T])`,以及一個 template 的欄位再指名另一個應用
(`struct Wrap[T] { inner: Box[T] }`),兩者都會特化,而各自產生的型別會被宣告在拼出它的人看得到的地方。

**遞迴與自我參照型別**可直接運作——一個 `struct Node { next: Node? }`、一個 `enum Expr { Num(int); Add(Expr,
Expr) }`——**不需 pointer**:編譯器把那個自我參照的槽自動裝箱在一個 refcounted cell 之後,所以這種值的複製是**按
參照**(refcount 共享),不是深拷貝。這種值能釋放、複製、比較與印出到多深,由[值與記憶體](memory.zh-TW.md)說明。

其實 `Either`、`Result[T]`、`T?` 並不特殊——它們就是建立在 `enum` 上面的普通 stdlib 型別
（見 [Null-safety 與錯誤處理](../code/errors.zh-TW.md)）。一個 `enum`
的 **variant 隨型別的可見性**——`pub enum` 公開它的每一個 variant（可建構、可 `match`）；沒有 per-variant 的私有。

一個 `enum` 的 **discriminant 對「fieldless enum」與「payload enum」行為不同**——分界在於是否*每一個* variant 都無
欄位。一個 **fieldless** `enum` 可以給某個 variant 明確的 `= <discriminant>`——一個 **compile-time 常數整數**、
在各 variant 間互異（未指定者為前一個 `+ 1`、從 `0` 起算）——使它成為 **C 式整數 enum**：`variant = <int>`。它與
陣列長度是**同一個編譯期常數**，所以 `A = BASE`、`A = 2 + 3` 與 `A = BASE * 2 - 1` 都是這個形式，而函式呼叫不
是；摺不出來的那個是**在該 variant 上**報錯。這種
enum 有**原生、C 相容的整數 repr**（依一條 default 規則以 `int` 為底、不需標註）;**enum 名稱是一個值命名空間**
——`Color.Green` 指名該 variant、`Color.of(n)` 由數字反轉回來——其中 `int(v)` **讀**出 discriminant、
`E.of(n) -> E?` **反轉**回來(未知的 `n` 給 `nil`、絕不變成錯的 variant)。

那個命名空間是 **enum 自己的**,兩個 enum 各自宣告一個 `Red` 是可以的:有 `enum Colour { Red; Green }` 與
`enum Signal { Amber; Red }` 時,`Colour.Red` 與 `Signal.Red` 是兩個剛好拼法相同的不同 variant,各有自己的
discriminant。帶限定的名字是**在它指名的那個 enum 裡面**解析的,所以指到該 enum 沒有宣告的名字會是
_E4031 `Apple` is a variant of `Fruit`, not of `Colour`_——一句關於那一行上的 enum 的話,並且帶位置。

**裸的 variant 名字不是一個值**,而理由就是上面那一段:`c := Red` 會是 _E3079 `Red` is a variant of `Colour`, and
a variant is named through its enum_。要是由「當下 scope 裡剛好有什麼」來決定,那麼在一個檔案裡宣告一個 variant,就
會改變另一個檔案裡某個名字的意思 —— 那正是 [Grammar](../surface/grammar.zh-TW.md) 為 pattern 位置給出的論證,而它
在這裡一字不改地成立。一個 variant **就是**那一對,所以那一對就是它的寫法,在每一個位置都是。反過來也成立:variant 不會從
binding 拿走名字,所以 `Red := 7` 綁定的是一個 int,在它的 scope 內 `Red` 與 `Red(…)` 讀的都是那個 binding;出了 scope,裸
寫法又是 _E3079_。

這條規則問的是**這個檔案的** enum,因為裸名字是這個檔案的([Module、Package 與 Program](../runtime/package.zh-TW.md))。另一個檔案宣告的
variant 根本不會被這裡的裸寫法碰到:在一個宣告了 struct `Chan` 的檔案裡,`Chan(ch)` 建出的就是那個 struct,不管程式別處
哪個 enum 有 `Chan`;而一個只有別的檔案把它宣告成 variant 的裸名字,是未定義的名字——那則訊息會透過這個檔案為該
module 綁定、能直接或經由 re-export 走到那個 module 的命名空間說出那個 variant(`far.Remote.Chan`);這個檔案沒有任何
import 走得到那個 module,或那個 enum 是私有的時候,則改為說出宣告它的檔案。預設值裡也是
如此——預設值不管在哪裡被呼叫,都是宣告它的那個檔案的運算式——裝飾器展開出來的內容裡也是。當這個檔案的兩個 enum
都宣告了這個名字,建議的寫法會是其中第一個:它是兩種可行寫法之一,而知道要哪一個的是讀者。

沒有裝飾器能選別的寬度:layout 裝飾器已被刪除（見 [Decorator](decorators.zh-TW.md)）;序列化/wire 形式則是
`Encode` / `Decode` impl（[Derive](derive.zh-TW.md)）、絕不是裝飾器。

一個 **payload** `enum`（任一 variant 帶欄位）則保持其 **tag opaque、只可 match**——不允許 `= 5`，你 `match` 的是
variant、絕不是 tag。要把這種 variant 綁定某個特定整數，就寫**顯式轉換**：一個從 variant 到數字的 `match`，再一個
回來、且**帶驗證**。這又是*convert by re-construction, never reinterpret*——數字是從 variant **建**出來的、不是把
tag 的 bytes 重讀——而且它天然吸收 baked-in 值給不了的不連續值、別名與版本演進。

一個 **tuple**——`(int, str)`，欄位以位置存取 `.0`、`.1`——不過就是一個**匿名 `struct`**：同一個積型別，只是不具名、
供一次性的位置束用（多重回傳、`divmod -> (int, int)`）。因為匿名，它是全語言**唯一結構化定型**的形式——`(int, str)`
不管寫在哪都是同一個型別，而每個具名 `struct` 與 `enum` 仍是 **nominal**。它沿用整套積型別機制——copy-by-value、
以及結構層的一條規則:**具名型別自己 opt-in;無名形式繼承它組成的 opt-in。** 一個 tuple(array 也一樣)在**每個
組成**都有 `Eq` / `Ord` / `Hash` 時就有——不需要宣告,因為無名形式沒有宣告點,而它的組成已經各自 opt-in 過了
（見 [Spec 與 Generics](specs.zh-TW.md)）。它不能帶的是**自己的**行為——沒有 inherent method、沒有手寫的
`spec` impl：一旦某個值需要行為、nominal 身分、或值得閱讀的欄位名，就改用具名 `struct`。
tuple 的結果是 **first-class**——可存、可傳、可解構——所以多重回傳不需要任何額外機制
（見 [模式比對](../code/control-flow.zh-TW.md)）。

`==` 與 `!=` 就是這條規則建出來的樣子：`(1, "a") == (1, "a")` 逐個部分比較，而裝著一個沒有 `Eq` 的部分的
tuple 會因為那個部分被拒絕（`E4020`）。`<` `<=` `>` `>=` 也一樣：`(1, 2) < (1, 3)` 是 `true`，由第一個不同的
部分決定，而沒有 `Ord` 的部分——`float`，或有 `Eq` 卻沒有 `Ord` 的型別——會因為那個部分被拒絕（`E3044`）。
`list`、`map` 與 `set` 沒有順序。

`Hash` 也是同一條規則：每個部分都有 `Hash` 的 tuple 可以當 map key 或 set 元素——`{(1, 2): 3}`——而裝著沒有
`Hash` 的部分的 tuple 會因為那個部分被拒絕（`float` 是 `E4079`，沒有 `Hash` 的宣告型別是 `E4119`）。

> **解構**已經建好,而且是讀回一個 tuple 的日常方式——`(a, b) := two()`。沒有括號的 `a, b := two()` 不是一個
> 形式:GRAMMAR#bind-target 導出的 tuple 形狀是帶括號的,所以逗號上報的是標點(_E2005 expected a newline or
> `;` to separate statements, found `,`_)。

**`type X = Y`** 定義一個**全新、獨立的型別**——不是透明 alias。`X` 承接 `Y` 的表示與實作（它的欄位或 variant、
以及它的 `spec` impl,現在 `This` = `X`),但是一個**獨立身分**:`X` 與 `Y` 是**不同型別、即使結構完全相同**,而且
兩者間**不能 cast**——要轉換就 **re-construction**(`X(y)` / `Y(x)`),與任何轉換一樣。

**`Y` 有的運算子,`X` 在兩個 `X` 之間就有**,而且結果是 `X`:兩個 `Celsius` 的 `c + d` 是一個 `Celsius`,`c < d` 是
`bool`,`type Flag = bool` 上的 `not f` 是 `bool`。這與 identity 並不衝突——identity 決定一個值可以**遇到**什麼,運算子
決定可以對它**做**什麼——而這正是 strong-typedef 這個工具存在的理由。一個 `X` 旁邊放別的東西則被拒絕:`c + 1` 要寫成
`Celsius(1)`、`c + i` 要寫成 `int(c)`,因為一個沒有型別的字面值**不會**像採用 `Y` 那樣去採用一個具名型別。

有一項繼承是刻意不給的:`X` **不**承接 `Y` 的 `Into` impl——`X` 能轉換成什麼,是 `X` 自己的宣告。一個**單型**的 `type X = Y`
在 runtime **降低成 `Y`**——區別**只在編譯期**,所以 `Celsius = int` 不花任何成本(無 box、無包裝),而一個 `Celsius`
沒有明確的 `int(c)` / `Celsius(x)` 就永遠不是 `int`。`type` **不帶泛型**,`type Pair[T] = (T, T)` 在
`[` 處被拒絕(_E2098_):它的根是 scalar,沒有型別引數到得了那裡,而參數化的 newtype 是泛型 `struct`,依引數實例化、
帶自己的 impl。這是 **strong-typedef** 工具——一個 `UserId`,行為像 `int`、卻永遠不能被當作一個裸 `int` 或
`ProductId` 傳進去——並與單欄位 struct 的 **newtype** 有別:newtype 是把值*包*進一個新欄位、配全新 impl,而非沿用整個
形狀。prelude 的 **`Result[T]`** 與 **`T?`** 是它在 `Either` 上、由 compiler 提供的泛型形式(內建,而非 `type`
寫得出的東西,因為 `type` 不帶泛型),這也是為什麼它們彼此不同、要用 `ok_or` / `ok` 顯式跨越。

`Y` 本身也可以是一個 `type X = Y`,深度不限、宣告順序不限。在 `type Celsius = int` 之上,`type Reading = Celsius`
既不是 `Celsius` 也不是 `int`:它以鏈的根部那個 `int` 運算,`int(r)` 則一步走出到那個根。繞成循環的鏈沒有根,
鏈上的每個宣告都是 _E3159_。

> **[not yet]** 底型 `Y`,或它那條鏈的根,必須是**純量**。其餘一律帶著位置具名拒絕:_E9042 NotImplemented:
> `type Name = str` over a non-scalar — this compiler builds a strong typedef over a scalar, where the new
> name costs nothing at runtime; a `str`, a container or a struct underneath needs the copy and drop rules
> to follow the name_。缺的正是那句話說的:一個讓所有權規則跟著走的名字,而那是關於 `drop` 與 copy helper 的問題,
> 不是型別層的問題。上面那個運算子的部分**已經**建好,涵蓋語言所有的純量;寫在 `X` 自己身上的 `spec` impl 也一樣;
> `X` 不做的,是承接寫在 `Y` 身上的 impl。

## 建構與封裝（Construction & encapsulation）

建立一個值的**唯一原語是 struct literal**——它會指名每個欄位，所以只在「每個欄位都可見」處才能用。所謂
**constructor 不是獨立特性**：它就是一個（通常 `pub` 的）associated function，內部回傳一個 literal；該函式在型別
自己的 module 內執行，能在**建構當下**就把型別的 invariant 立好。inherent `impl` 裡的一個 `fn` 是 associated
function 還是方法,由它的 **body** 決定:[`GRAMMAR#impl-decl`](../../GRAMMAR) 把線畫在 `this` 上——不用它的 `fn`
不帶 receiver,要透過**型別**去叫,`User.from_id(…)`;不呼叫地寫成 `User.from_id`,就是那個函式作為
[值](../code/functions.zh-TW.md)。**私有欄位是外部永遠指不出的欄位**：它必須帶預設值
（見下），所以外部的建構把它省略掉、由宣告決定它的值。要讓 literal 本身在 module 之外不可用，那是 `#[sealed]`
decorator 做的事：宣告它的檔案仍寫 `T(…)`,其他地方的建構是 _E3165_,所以外部透過公開的 associated fn 建構
([Decorators](decorators.zh-TW.md))。

### 欄位預設值（Field defaults）

欄位可以宣告**預設值**——`h: int = 4`——而預設值正是讓該欄位的 constructor 參數可以被**省略**的東西：對
`Box(w, h)` 而言，`Box(1)` 建出的值與 `Box(1, 4)` 相同。這就是[函式參數預設值](../code/functions.zh-TW.md)本來
就遵循的規則，套用在依欄位的 constructor 上；而且兩個方向都照著走：回填是從已寫出的參數尾端開始，所以預設值只讓
**那一個**欄位可省略、不會讓它前面的欄位也可省略；而預設值是**每次建構各求值一次**，不是在宣告處只算一次——裡面
若寫了運算式（一個呼叫、幾個 module 常數的和），每一次省略該欄位的建構都會再跑一次。

預設值可以讀同一個 struct 的**更早的欄位**，就像參數預設值讀更早的參數：`struct P { pub a: int; pub b: int = a * 2 }`
讓 `P(3).b` 是 6。它讀的是**這一次建構**給該欄位的值——寫出的、被名字跳過的、或本身也是預設的——所以欄位的名字
會遮住同名的 module 常數，而建構那段程式碼的任何綁定它都看不到。讀**自己**或讀寫在**後面**的欄位是錯誤：求值是由左
到右，所以兩者在任何順序下都沒有值可讀—— _E4080 the default on field `a` of `P` reads the field `a`, which is not an
EARLIER field_。

**沒有零值（zero value）**。因此沒有預設值的非 optional 欄位在建構時是**必填**的，少給就是錯誤、並且會指名該欄位。
**唯一的隱含預設值**是 `T?` 欄位的 `nil`，那是它天生的「不存在」狀態——`T?` 不必寫 `=` 就可以省略。

兩半在可見性上會合：**非 `pub` 欄位是 module-private，而且必須帶預設值**。依欄位的 constructor 是公開的，所以
「沒有預設值的欄位」就是每次建構都得供值的欄位——而外部無法為一個自己讀不到的欄位供值。沒有預設值的私有欄位會在
該欄位自己的宣告處被拒絕（`E4045`），並指名該欄位。

欄位可見性是**讀與寫綁在一起的單一旋鈕**——`pub` 欄位可讀、且在 `mut` binding 下可寫；private 欄位兩者皆否，
而從另一個 module 指名一個 private 欄位在兩個方向上都是編譯錯誤，並附上位置（見
[Module、Package 與程式](../runtime/package.zh-TW.md)）。
**沒有「對外可讀、對外不可寫」的獨立軸**；更細的控制以 method 表達。

copy-by-value 重新框定了「可寫 `pub` 欄位」的意義：改它只會動到持有者**自己那份 copy**，永遠影響不到別人的值
（無 aliasing）。所以 `pub` 可變欄位**不是共享突變的隱患**。把欄位設 private 的理由，不是阻止別人改你的值——copy
已經擋掉了——而是**保護 invariant**：只有型別自己的 method 能改該欄位，於是該型別的每個值都恆為合法。沒有 invariant
的純資料型別，欄位大方公開即可；必須恆為合法的型別，則把欄位設 private，並提供：

- **讀**——一個 `pub` getter method，回傳該欄位的一份 copy（copy-by-value 下便宜）；
- **改**——一個 `pub mut fn` mutator（其 receiver 是 `This`、就地 mutate——`this` 不是參數），在其中重新確立
  invariant。

要造「一個既有值、只改幾個欄位」的新值，就呼叫 constructor、帶上要改的欄位、其餘顯式複製——`Foo(age: 2,
name: base.name)` 產生一個**新**值、`base` 原封不動——這適用於欄位可見的型別；opaque 型別則用回傳新實例的
`with`-風格 method。一個能替你複製未變欄位的 spread / `..base` 簡寫**尚未在語法中**——那是另一個未定的設計問題、
不是你今天能寫的糖。Zerg **沒有可變的 builder 或 cascade**：它只對公開欄位型別有用（而那種 constructor 呼叫已經講
完一切）、碰不到私有欄位、又會把值拖過一串無效中途狀態——與「immutable by default」「建構當下即合法」相衝。

## 型別轉換（Type Conversion）

Zerg **以重新建構（re-construction）轉換、絕不以重新詮釋（reinterpret）**——一次轉換 `T(x)` 是*用 `x` 的值建一個
新的 `T`*、如同 constructor；**沒有 C 式的 cast** 把一種型別的位元當成另一種來看（reinterpret），也不提供。三種
型別操作因此清楚分開：**建**一個新值（`T(x)`，這裡）、**測**一個值的身分（`x is T` → `bool`，見
[型別測試](specs.zh-TW.md)——錯誤種類比對它攜帶的 tag,其他每一個名字都是對運算元自己型別的編譯期常數;
裝箱的值則讀它被裝箱時對上的那張見證表）、以及**絕不**把一種型別的儲存重新詮釋成另一種。

轉換**預設顯式**——`int` 不是 `bool`；要轉就用 constructor 風格呼叫建一個（`bool(8)`、`int(c)`）。`bool(x)` 作用
在數字上回答的是 `x != 0`——truthiness 本來要問的那個問題被寫了出來,所以它永遠不會沒寫就進到條件裡。primitive
之間的轉換由**編譯器內建**；使用者型別不能對 primitive 加。

**窄化一個 primitive** 可能丟失值，因此比照算術檢查：

- 整數轉換的值**放不進**目標就 raise（`OverflowError`）——`byte(300)`、`uint(-5)`、對超過 i64 的 `uint` 做
  `int(u)`。**checked** 版是 `byte.new(x)` → `Result`（`New`）；要**截斷**到低位就先遮罩——`byte(x & 0xFF)` 一定 fit、
  所以不會 raise。saturating 延後。
- **`float` → 整數**捨去小數（`int(3.7)` 是 `3`——是本意、非 bug），但當整數部分**超出範圍**、或 float 是
  `NaN` / `±Inf` 時 raise。

### `Into` —— 一個普通的轉換 spec

轉換是**寫出來的**。`T(x)` 在 scalar 之間轉換;使用者型別經由 constructor 或具名函式轉換;沒有東西會自己轉換——
**position 只會把值包起來,絕不改值的型別**(見上方「有型別的位置」)。`Into` 不是語言替你執行的機制:它是**替
「可轉換」命名的 spec**,讓泛型程式碼可以要求這個能力——

```text
spec Into[T] {
    fn into() -> T
}
```

- **型別靠實作它來加入。沒有任何內建型別加入**,而理由是分開的兩個。數字之間,轉換是寫出來的 `T(x)`——那就是上面
  那條規則的全部,而一個並列的 `.into()` 會需要 position 說出它指的是哪個目標,那是 [型別系統](type-system.zh-TW.md)
  在同一句話裡禁止的。而轉成文字則根本沒有東西可加入:`display` 是內建的值**渲染**、不是 spec
  (見 [Format](../runtime/format.zh-TW.md)),所以想要文字的泛型完全**不需要 bound**。那是關於 `display` 不是
  spec 的事實,不是「每個值都渲染得出來」的保證。
  (**複合值**會結構化渲染——`str(P(7))` 就是 `P(x: 7)`——泛型在 monomorphize 之後也一樣。**channel**、**函式值**
  與 **nil** 則永遠不會渲染——見 [Format](../runtime/format.zh-TW.md)。成立的是「不需要 bound」這條規則;撐在它
  後面的那個渲染並不是普世的。)
- **剩下的是語言沒有的那種轉換**:`impl Into[Meters] for Feet`,以寫出來的 `x.into()` 呼叫。內建型別上的 `into`
  會被指名拒絕,並說出該改寫什麼。
- **泛型程式碼以它為 bound**——`fn f[T: Into[Meters]](x: T)` 可以呼叫 `x.into()`,目標由 bound 定死。**引數
  是 bound 的一部分**:一個實作了 `Into[Feet]` 的型別並不滿足 `Into[Meters]`。
- **一步,絕不串接**——`X → Y` 和 `Y → Z` 不會給你 `X → Z`。寫兩步,或自己宣告 `X → Z`。

**super-spec** 也帶著它的引數:`spec Keyed: Into[str]` 說的是 `Keyed` 在 `str` 上擴充 `Into`,所以一個
`impl Keyed` 欠的是把 `Into` 自己的參數換成 `str` 之後的那些簽章。bound 的引數是拿去跟 impl **比對**;super 的引數
則是**代入**被指名 spec 的參數——兩件不同的事,做在不同的地方。(`Eq` 不帶參數,所以
[Spec 與泛型](specs.zh-TW.md) 為 `Ord` 寫的 super-spec 就是裸的 `spec Ord: Eq`。)

**運算子的兩個運算元必須已經是同一個型別。** untyped literal 會採用另一個運算元——上方的「另一個運算元」位置——
所以 `1.5 + 1` 是兩個 `float`。兩個**已定型**、型別不同的運算元是編譯錯誤,不論哪一對:`i + f` 和 `i + u` 是同一
個錯、同一個修法——把一側寫成 cast(`float(i) + f`、`int(u) + i`)。每一對都是同一條規則;沒有東西被 promote,也
沒有任何目標會被往下推進運算式。

**`T(x)` 接受的轉換**就是這些,沒有別的。它們不是 `Into` impl,從來也不是:`T(x)` 是一個內建形式,而這是它有答案
的那些對。

| from    | to                               | 會 raise   | 說明                                         |
| ------- | -------------------------------- | ---------- | -------------------------------------------- |
| `byte`  | `int`                            | 否         | 每一個 byte 都是一個 int                     |
| `rune`  | `int`                            | 否         | 每一個 code point 都是一個 int               |
| `int`   | `float`                          | 否         | 不會失敗;超過 2^53 可能失精度                |
| `int`   | `byte`                           | 是         | 超出範圍 → `OverflowError`                   |
| `int`   | `rune`                           | 是         | 不是 code point → `OverflowError`            |
| `int`   | `uint`                           | 是         | 負數 → `OverflowError`                       |
| `uint`  | `int`                            | 是         | 超過有號數上限 → `OverflowError`             |
| `str`   | `int` / `uint` / `float`         | 是         | **解析**文字——`ValueError` / `OverflowError` |
| `float` | `int` / `byte` / `uint` / `rune` | **被拒絕** | `E3090`——丟掉小數是一個決定;寫出動詞         |

**這張表的形狀是一個中樞,而中樞是 `int`。** 每一組被接受的配對都有一側是 `int`,那正是「一步」規則畫成的圖。所
以不在表上的配對就不是這個語言擁有的轉換,而不在表上只有兩種方式。

**`byte → float` 不在**,因為那會是 `byte → int → float`,而一步就是一次轉換的定義:寫成兩步,`float(int(b))`。
兩個數字之間每一組缺席的配對都是同一句話換上別的名字——`byte → rune`、`byte → uint`、`rune → uint`——每一組都是
`E3091`,而它會把它要的那兩步印出來。

**`float` 作為來源之所以不在,理由不同**,而且它是這裡唯一的不對稱:丟掉小數不是缺了一步,而是一個**決定**,並且
有四個都說得通的答案。所以語言拒絕替程式做這個決定,由程式用一個動詞寫出來——`math.trunc`、`math.floor`、
`math.ceil` 或 `math.round`,每一個都回答一個 `int`,因此它們是整個轉換而不是其中一半——或者用 `//`,那個本來就
落在 `int` 的除法。`float` 上的 `int(x)` 是 `E3090`,而它會指名該寫哪個動詞;目標更窄時就是動詞再加上轉換,
`byte(math.trunc(x))`。一個 `int` 裝不下的量會 raise `OverflowError`,和其他每一個會失敗的轉換一樣(見
[標準函式庫](../runtime/stdlib.zh-TW.md))。

**`bool(x)` 和 `str(x)` 不在這張表上**,這也是上面那一列點名四個目標、而不是每一個目標的原因。兩者都不是這個意
義下的轉換:`bool(3.5)` 是上面說的那個零值測試,答 `true`,而 `str(x)` 是透過 `display` 渲染一個值——那是語言給
的渲染、不是型別去實作的 spec,也不是每個值都有的東西（見 [Format](../runtime/format.zh-TW.md)）。兩者都沒有
丟掉任何小數,所以兩者都沒有決定要做。

`int("42")` 以自己的一列進了表,因為它是穿著同一種寫法的另一種運算:它**解析**數字的文字,而不是重新建構一個值,
而且只有 `int`、`uint` 和 `float` 這麼做(見[內建函式](../runtime/builtins.zh-TW.md))。

**編譯器算得出來的轉換就會被算出來。** `byte(300)` 是良構的 —— 然後它以**常數**的身分失敗:值是已知的,轉換已知
會 raise,於是在編譯期報出來而不是留到執行期。可達性不參與其中;`if false { b := byte(300) }` 是同一個錯誤。

**「已知」是一個概念,而它就是 const-expr。** 一個字面量、一個初始值是 const-expr 的繫結、一個 `const`,以及它們
之上的運算子:`300`、`200 + 100`、對 `big := 300` 而言的 `big`、對 `const N := 100` 而言的 `N` 與 `N * 3`。這和
填充計數 `[v; N]` 要求的是同一個概念,而且是刻意的——這份文件裡一句話有兩種讀法,正是一個語言對同一個問題長出兩
個答案的方式。

**它在一次呼叫處停下,在 `mut` 繫結處也停下。** `byte(f(300))` 在它執行的地方 raise,不論 `f` 是普通函式還是泛
型:一次呼叫不是常數形式,而上面 enum discriminant 那條規則用的正是同一句話。`mut` 繫結被排除的理由是它自己的:它在繫結與轉換之間可以被寫入,所
以它在那裡持有的並不是它在這裡持有的。

**這兩個位置的差別在於拿一個未知的值怎麼辦,而不在於什麼算未知。** 填充計數非要一個數不可,所以它被拒絕
(`E4040`);而轉換一個值本來就是一次普通的轉換,所以它在執行的地方被檢查。

**它穿得過 monomorphization。** 一個泛型的本體是以它的**特化**被檢查的——`fn hold[T](v: T)` 裡的 `y: T = 300`
以 `byte` 呼叫時會被拒絕,而且會指名那個 byte——因為代換發生在常數規則之前,不是之後。型別引數正是讓範圍這個問題
問得出口的東西,而到那時它已經是已知的。

一個型別可以帶**好幾個**,而那是身分的結果、不是另立的規則:一個帶參數的 spec,它的引數被摺進 (type, spec) 這一對
裡(見 [Spec 與 Generics](specs.zh-TW.md)),所以 `impl Into[Meters] for Feet` 與 `impl Into[Yards] for Feet`
是兩個各自標準的實作,而不是一個型別把 `into` 宣告了兩次。

那麼一句裸的 `x.into()` 指的是哪一個,由 **bound** 決定,正如上面第三點所說:在 `fn f[T: Into[Meters]](x: T)`
裡面,那個呼叫解析到那個 impl。在它外面沒有這個事實可讀,而對一個帶著好幾個的型別呼叫,得到的是
_E3154 `into` on a Feet is declared by more than one spec implementation, and this call says which by
nothing_ ——拒收,而不是依宣告順序回答;依順序回答會讓結果取決於哪個檔案先被載入。

一個值、一個 `Err` 或 `nil` 在有型別的位置進入 `Either`,是**包裹**規則在運作、不是轉換
（見 [Null-safety 與錯誤處理](../code/errors.zh-TW.md)):carrier 建在值的外面,值在裡面保持自己的型別——仍然是
建構,絕不是 reinterpret。

### `New` —— checked 建構式

`T(x)` 不是建出一個 `T` 就是 **abort**;`T.new(x)` 問同一個問題,但把答案**回傳**成 `Result[T]`。這個 spec 是語言
自己的,沒有程式需要宣告它:

```zerg
spec New[A] {
    fn This.new(a: A) -> Result[This]
}
```

- **scalar 的 `new` 就是加上 guard 的轉換。** `int.new(s)` 就是 `guard { int(s) }`,parser 也照這樣讀。所以它接受的
  配對與上表完全相同,`Right` 帶的 kind 也與 abort 時相同:`int.new("zz")` 是 `ValueError`,`n` 存著 300 時的
  `byte.new(n)` 與 `n` 存著 -1 時的 `uint.new(n)` 是 `OverflowError`,而且都不會 abort。**常數**引數走上面的常數
  規則:`byte.new(300)` 跟 `byte(300)` 一樣,在編譯期就是 _E3029_。`str.new(x)` 與 `bool.new(x)` 是加上 guard 的
  `str(x)` 與 `bool(x)`。
- **它是內建且封閉的。** `impl New[str] for int` 是 _E3170_,因為 `int.new(…)` 永遠不會呼叫到它。因此 scalar 不滿足
  任何 `New[A]` bound,正如沒有內建型別實作 `Into`。
- **宣告的型別以實作它來加入**,而 `new` 就是它驗證的地方:對拒收的輸入回答 `Right(err)`。
- **此時 `T(a)` 就是 `T.new(a)!`**,在宣告 `T` 的檔案之外。單一個位置引數經由 `new` 建構,`new` 回答的 `Err` 原封
  不動地 raise,所以 `guard { T(a) }` 回答的 `Err` 與 `T.new(a)` 相同。
- **實作 `New` 會封住逐欄建構式**,如同 `#[sealed]`(見 [Decorator](decorators.zh-TW.md))。在宣告檔案內 `T(…)`
  仍是逐欄建構,`new` 自己的本體就是用它建出答案;在檔案外,其他任何形狀——兩個值、具名引數——都是 _E3165_。
- **一次呼叫解析出一個 `new`。** 同時實作 `New[str]` 與 `New[int]` 的型別宣告了兩次 `new`,所以在 bound 之外
  `T.new(x)` 是 _E3154_,與任何由兩個 impl 宣告的關聯 fn 相同——`T(x)` 也跟著如此。

- **泛型型別也沒有不同。** `impl[T] New[list[T]] for Span[T]` 讓檔案之外的 `Span([1, 9])` 成為
  `Span.new([1, 9])!`,impl 的 `T` 從這個值解出，就像裸型別上的關聯 fn 一樣（見 [Spec 與泛型](specs.zh-TW.md)):
  這裡是 `Span[int]` 的 `new`。

`zerg fmt` 把 `guard { int(s) }` 寫成 `int.new(s)`(`F411`,見 [Formatter](../tooling/fmt.zh-TW.md))。宣告型別的
`guard { T(x) }` 則不動:`T` 是否實作 `New`、這一行是否在 `T` 自己的檔案裡,都是 token pass 沒有的事實。
`zerg desugar` 基於同樣的理由**婉拒**把 `T(a)` 寫成 `T.new(a)!`,這是定案而不是缺口（見
[Desugar](../tooling/desugar.zh-TW.md)):這條規則仍是編譯器的 lowering,而一個用猜的 pass 會把普通的建構改寫成
一個不存在的呼叫。
