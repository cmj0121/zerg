# Zerg Derive 與預設行為

型別想拿到實作、又不必逐一手寫每個 method 的**兩種**途徑，以及它們之間那條不可跨越的界線。本文延續
**[Spec 與 Generics](specs.zh-TW.md)**。另有 [English](derive.md) 版本。

## 兩種「免費」行為的來源

一個型別要拿到自己沒手寫的實作，其實有**兩種**截然不同的方式，而 Zerg 把它們嚴格分開：

| 來源                        | 由誰撰寫       | 能讀 fields？ | 依據的輸入         | 使用者可自定？ |
| --------------------------- | -------------- | ------------- | ------------------ | -------------- |
| **behavioral default body** | **spec** 作者  | **不能**      | `this` 及其 method | **可以**       |
| **concrete impl**           | **型別**擁有者 | 能            | 型別自己的 fields  | 可（手寫）     |
| **structural derive**       | **compiler**   | 能（特權）    | 型別的結構         | **不可**       |

concrete impl 就是手寫的基準線——一般的 module-local 程式，本來就能讀自己的 fields。另外兩層才是「免費」層，
本文接下來要談的，就是這兩者之間的界線。

## 不變式：spec 對 fields 是盲的

一個 `spec`——無論是 **required** 簽章或 **provided** 的 default body——只能透過 **`this`** 及其介面
（與其他 spec）暴露的 method 看見一個值，**永遠不讀 field**。

讀取一個值的**結構**——它的 fields、它的 variants——是 **compiler 的特權**，不是語言層的能力。任何以
`spec` 形式寫成的東西都做不到。這同時守住三件事：

- **抽象與表示脫鉤**——`T: X` 這個 bound 只暴露行為，從不暴露 layout；
- **spec 程式沒有結構性 `match`**——不必為了提供某個 method 而拆解 struct 或 switch variant，spec 因此
  保持精簡而通用；
- **結構只有一處被讀**——就是 compiler——所以「誰能看見 fields？」有唯一、可稽核的答案。

## Behavioral default——spec 自帶，且使用者可自定

provided method 是**寫在 `this` 上其他 method 之上的 default body**，從不寫在 fields 之上（也就是上述那條
不變式）。它讓一個 spec 只靠很小的 required 核心，就導出許多 method；實作者可以**繼承**、也可以**覆寫**
其中一個。每個使用者 spec 都能帶這種 default——這就是**可擴充**的那一層。

```zerg
spec Summable {
 fn zero() -> This                       # required
 fn add(other: This) -> This             # required

 fn sum(items: list[This]) -> This {     # provided——只讀 method，不讀 field，也沒有 match
  mut acc := this.zero()
  for x in items {
   acc = acc.add(x)
  }
  return acc
 }
}

struct Cents {
 pub v: int
}

impl Summable for Cents {
 fn zero() -> Cents {
  return Cents(0)
 }

 fn add(other: Cents) -> Cents {
  return Cents(this.v + other.v)
 }
}

fn main() {
 print Cents(0).sum([Cents(1), Cents(2), Cents(3)]).v
}
```

實作 `zero` 與 `add`，`sum` 就免費得到。這是**從行為導出行為**、完全不碰結構，所以自然遵守 field-blind，也
完全可由使用者自定——這就是「我要怎麼定義自己可重用的 default？」的答案。

## Structural derive——compiler 的特權，且封閉

`#[derive(X)]` 就是請 **compiler** 靠**讀取 T 的結構**，產生 `(T, X)` 的 canonical 實作——product
**逐欄位**、sum **逐 variant**，並遞迴進入每個欄位自己的 `X`。它**不是**「空 impl 繼承 default body」的
語法糖：spec 沒有結構化 default（它 field-blind），所以 `derive` 是一個**以受祝福的 spec 為鍵的
compiler code generator**，與上面兩層都不同。

**為何使用者沒辦法自定新的 structural derive。** 從結構產生 impl，需要一段**會讀結構**的程式。這段程式
只可能是：

- 一個 **spec / default body**——被 field-blind 禁止，或
- 一個 **macro**——Zerg 刻意沒有，或
- **compiler**——那就不是使用者撰寫的。

所以使用者自定 structural derive 是**結構上不可能**，不是漏做。可 derive 的集合是**固定且 compiler
擁有**的；使用者 spec 永遠不在其中——_E4024 cannot derive `Show`: on a struct the derivable specs are
compiler-owned, and a `spec` you write is never one of them … write `impl Show for P` instead_。可擴充的
一層是上面的 behavioral default；結構這一層是封閉的。

## 委派式 derive——在 `enum` 上,對任何 spec

`#[derive(S)]` 在 **enum** 上是另一條規則,而差別在於**生成的程式碼從哪裡來**。在 struct 上它讀的是型別的
**結構**,所以那一半是編譯器擁有的封閉集合;在 enum 上它是**委派**——每個 arm 把呼叫交給 payload,而 payload
已經實作了 `S`——而那個改寫對**任何** spec 都是機械可得的,包括你自己寫的。

```text
#[derive(Show)]
enum Shape {
    Circle(C)
    Square(S)
}

# 就是你原本要自己寫、而且每加一個 variant 就要自己補的那個 impl:
impl Show for Shape {
    fn show() -> str {
        return match this {
            Shape.Circle(v) => v.show()
            Shape.Square(v) => v.show()
        }
    }
}
```

加一個 variant,委派自動重生——這正是把它 derive 出來的理由。

有兩種形狀會被**拒絕**,而且理由是同一個:**那個改寫不存在**。

- 收 **`This`** 的方法(`fn same(o: This) -> bool`)必須連**另一個**引數也一起 match,而沒有任何東西保證
  兩個 arm 是同一個 variant;
- **不帶值**的 variant 沒有東西可以委派。

## 可 derive 的 spec 清單

這組受祝福的 spec——每個都有一份 compiler 擁有的 canonical 結構解讀。每一個都經由 `derive` **opt-in**;
**沒有**自動導出的相等,也沒有隱含的 `Object` spec。**`Eq`**、**`From`**、**`Ord`**、**`Hash`**、
**`Encode`** 與 **`Decode`** 都已建;後兩者是 `codec` 模組的 spec,所以 derive 其中之一的檔案要 import 它。

標在**泛型**目標上的 derive,會為它的每一次實例化各推導一份:`#[derive(Eq)] struct Box[T]` 是一個用該型別自己的
參數寫出來的實作,並如同任何 `impl[T]` 那樣依每次實例化被具現(見 [Spec 與 Generics](specs.zh-TW.md))。它讀一次
結構,而答案跟著引數走——`Box[int]` 比的是它的 `int`,`Box[str]` 比的是它的 `str`。每個參數都以該 spec 為
bound,`impl[T: Eq] Eq for Box[T]`,因為本體要對它的值問這個 spec:`N` 沒有 `Eq` 時,`Box[N]` 或 `Box[Box[N]]`
都沒有 `Eq`,要它的 `==` 就在寫下的地方被拒絕(_E4010_)。

**`From`** 是其中唯一不讀型別自身結構、而讀變體的:在 `enum` 上它生成每個變體所蘊含的那個轉換,對每個帶單一
payload 的變體各一份 `impl Into[E] for P`,於是一層的錯誤只要 `e.into()` 就成為呼叫者的,不必為每個變體手寫一次
`match`。這正是這個語言選擇要付的那筆包裝費——它沒有開放式的 error downcast,而取而代之的答案就是每層一個 error
enum。這個轉換仍然是**寫出來的**:位置從不做轉換,所以 `?` 自己不會把錯誤抬上去。不帶 payload 的變體不蘊含任何
轉換,會被略過;兩個帶同一型別的變體會給那個型別兩個轉換,因此被拒絕(_E4091_)——一個型別對一個目的地只有一份
`Into`。

**沒有 `#[derive(Reflect)]`,而要有它的門檻是一個呼叫者。** 描述一個型別有哪些欄位、各是什麼型別的 per-type
常數是導得出來的——那些知識本來就是 compiler 的——但目前還沒有任何東西需要一份 `Encode` / `Decode` 沒有更直接
回答的通用描述。要它的理由是「一份被多個 derive 共用的描述,比多個各自去讀結構的 derive 便宜」;在呼叫者出現
之前,那是一筆沒有人可省的節省。

在**帶 payload 的** `enum` 上,`#[derive(Eq)]` 與 `#[derive(Ord)]` 會同時比對兩側的 tag **與** payload:每個
variant 一個 arm,arm 裡面再對另一個運算元做第二層 `match`。tag 不同時,相等回答 `false`;順序則依**宣告順序**
回答,而那是逐對寫成字面值的——帶值 variant 的 enum,它的 tag 是不透明、只能 match 的(`E4006`),沒有 discriminant
可以相減。

| Spec     | 結構規則                                      | 要求（每欄位） | 排除                  |
| -------- | --------------------------------------------- | -------------- | --------------------- |
| `Eq`     | 逐欄位 `eq`/`ne`（`==` / `!=`）               | `Eq`           | `chan` / `Ref` / `fn` |
| `Ord`    | 逐欄位 lexicographic、再依 variant 順序       | `Eq` 與 `Ord`  | 任何 `float` 欄位     |
| `Hash`   | 合併各欄位 / tag 的 hash（`equal ⇒ 同 hash`） | `Hash`         | 任何 `float` 欄位     |
| `Encode` | product 逐欄位、sum 先 tag 再 payload         | `Encode`       | 沒有列的形式          |
| `Decode` | 逐欄位 / 由 tag + payload 重建                | `Decode`       | 沒有列的形式          |

`Eq` 是 `struct` / `enum` 上 `==` / `!=` 的唯一來源:一個既無 `#[derive(Eq)]`、也無手寫 `impl Eq` 的型別**不能**
用 `==` 比較——那是編譯錯誤、不是靜默的結構化 default。`Ord` 要求 `Eq`(super-spec `spec Ord: Eq`),所以
`#[derive(Ord)]` 也逼你一併 derive——或手寫——`Eq`。`float` 欄位或 payload 同樣被拒(`E4098`),透過 `type` 名稱也一樣:
`NaN` 既不小於、不等於也不大於任何值,所以建立在它之上的順序都不是 total。

`Hash` 只要求一個 method,`fn hash() -> uint`(見 [Spec 與 Generics](specs.zh-TW.md)),而 derive 把它寫成一次
fold:product 依宣告順序混入每個欄位自己的 hash,sum 則把 payload 混進一個以 variant 位置為起點的值,所以帶著相等
payload 的兩個 variant 仍然不同。整數、`bool` 與 `str` 欄位的 hash 與 `int`、`str` key 相同;宣告型別的欄位呼叫
它自己的 `hash()`。於是 derive 出的 `Eq` 判為相等的兩個值,fold 進同樣的數、答出同一個 `uint`。`Hash` 不要求
`Eq`——`spec Hash` 不指名 super-spec——但 `map` key 與 `set` 元素兩者都需要,缺其一的宣告型別在那裡被拒
(`E4119`)。`float` 欄位在 decorator 處被拒(`E4117`),型別沒有 `Hash` 可混入的欄位也是(`E4118`)。

> **[not yet]** 章節承諾有 `Hash`、而本 compiler 尚未建置的欄位——`list`、tuple、optional、typedef 或型別參數——是
> _E9119 NotImplemented: `#[derive(Hash)]` on `P`: the field `xs` is a `list[int]`_。

`Ord` 只要求一個 method,`less`。另外三種比較在運算子處由它寫出,而不要求實作者提供;每個運算元只出現一次,`a <= b` 降階為
`not (b < a)` 而不是 `a < b or a == b`,所以任一邊的呼叫都只跑一次。不論降階怎麼呼叫 `less`,運算元仍由左到右求值。

不符要求的欄位會讓 derive 變成**點名該欄位的編譯錯誤**，絕不靜默略過——`#[derive(Ord)]` 若含 `float`
欄位會被拒，正如 [Spec 與 Generics](specs.zh-TW.md) 裡手寫規則所要求（`float` 無 total order；請手寫並以
canonical `±0.0`、把 `NaN` 放在一端來處理）。

以下橫切情形都從既有記憶體模型自然導出，無需新規則：

- **遞迴 / 自我指涉**（auto-boxed）型別可正常 derive——生成的 impl 會像對待任何欄位一樣，遞迴穿過那層
  透明的 box。
- **`Ref` 值**（`chan`、`Ref[T]`）以 refcount-bump 複製（記憶體模型的規則、不是 spec）。它在 derive 出的 `Eq`
  下**並不**以 identity 比較，也不是 `Encode`/`Decode`，所以持有它的型別這三者都無法 derive。derive 被拒時用的
  就是運算子用的那個代碼：_E4034 a `chan[int]` is an identity rather than a value, and the language gives it no
  equality_。`Ref[T]` 與 `fn` 欄位是同一類、同一個答案,這也是 `Eq` 那一列把它們點名排除的原因。
- **新增一個 `enum` variant** 會自動重新 derive——作者沒有 `match` 要更新，因為走訪結構的是 compiler，
  不是使用者程式。

## `derive` 語意與 coherence

- `#[derive(X)]` 產生**唯一的** `(T, X)` canonical 實作——與手寫 impl 填的是同一個槽，只是用生成取代
  撰寫。
- 要特化，就**改成手寫 `impl X for T { … }`** 而非 derive；兩者不可並存（重複 impl 是錯誤），符合
  **每個 `(type, spec)` 唯一 canonical 實作**。
- **orphan rule 不變**：`derive` 撰寫於手寫 impl 合法的所在——擁有 `T` 的 package 或擁有 `X` 的 package。
- `#[derive(…)]` 內只能是**受祝福**的 spec；放使用者 spec 是編譯錯誤。

## Serialization——完整範例

serialization 正是 structural derive 存在的目的：一種機械式、逐欄位的對映，沒人該為每個型別手寫，但它
既不需要 reflection、也不需要 macro。這兩個 spec,以及它們寫入時經過的兩個游標,都屬於 `codec` 模組,所以
derive 其中任一個的檔案要 import 它;沒有 import 的檔案裡的 derive 是 _E4125_。

```zerg
import "codec"

#[derive(Encode, Decode)]
struct User {
 pub id: int
 pub name: str
 pub tags: list[str]
 pub email: str?
}

fn main() {
 mut out := codec.Encoder()
 User(1, "ann", ["a"], nil).encode(out)
 mut src := codec.Decoder(out.bytes)
 back := User.decode(src)!
 print back.name
}
```

`codec` 把 `Encode` 宣告成 `fn encode(mut &out: Encoder)`,把 `Decode` 宣告成 associated fn
`fn This.decode(mut &src: Decoder) -> Result[This]`,因為此時還沒有值可以呼叫它。

`Encoder` 把位元組收進 `bytes`,`Decoder(bytes)` 則從前面讀回來。兩者都是具體型別而不是 spec:spec 參數是一個
box,而 `mut &` 後面的 box 會讓每個位元組都經過一次分派。derive 出的 `encode` 依宣告順序呼叫每個欄位自己的
`f.encode(out)` 寫出它的列,`decode` 則經由 `F.decode(src)` 讀回來,不論 `F` 是宣告型別還是內建型別。

**每個 primitive 都回答這兩者。** `codec` 為 `int`、`uint`、`float`、`bool`、`byte` 與 `str` 實作
`Encode` 與 `Decode`,位元組就是下表的列,所以不論是 derive 還是手寫的 impl,讀寫任何值的方式都是
`int.decode(src)?` 與 `x.encode(out)`。`list`、`[T; N]` 與 optional 沒有自己的 impl:derive 先寫出它們的個數、
什麼都不寫或存在位元組,再呼叫元素的。`Decoder` 留著四個方法供手寫 impl 使用:

- `remaining()` 是剩下的位元組數;
- `advance(n)` 跳過 `n` 個位元組而不複製,回答它們開始的索引;
- `count()` 讀取 `str` 或 `list` 經檢查的個數;
- `presence()` 讀取 optional 的 `00` / `01`。

sum 型別依 variant derive 也是同一套——**先 tag、再 payload**。

**位元組。** 全部是小端，也不補齊。`Encoder` 寫出一個值的位元組,`Decoder` 把同一串讀回來。嵌在別的值裡的
值——欄位、list 元素、payload、有值的 `T?` 裡的 `T`——走同一列，而自動 box 的遞迴槽寫的是那個值，不是那個 box。

| 形式      | 位元組                                             |
| --------- | -------------------------------------------------- |
| `int`     | 8 個位元組、小端、二補數                           |
| `uint`    | 8 個位元組、小端、無號                             |
| `bool`    | 一個位元組:`00` 是 false、`01` 是 true             |
| `byte`    | 那個位元組                                         |
| `float`   | 8 個位元組、小端、IEEE-754 binary64 的位元         |
| `str`     | 一個 `uint` 的位元組數，再接那些 UTF-8 位元組      |
| `list[T]` | 一個 `uint` 的元素數，再接每個元素                 |
| `[T; N]`  | 依序寫出它的 `N` 個元素，不寫個數                  |
| `T?`      | 一個位元組：`0` 是 nil、`1` 是有值，有值才接上 `T` |
| struct    | 欄位依宣告順序，前後都不加東西                     |
| enum      | tag 寫成一個 `int`，再依序接每個 payload 值        |

`int` 是有號 64 位元。`1` 是 `01 00 00 00 00 00 00 00`，`-1` 是 `ff ff ff ff ff ff ff ff`。`uint` 是無號
64 位元，長度就是這樣一個值：`str` 數的是**位元組**、不是 code point，也不寫結尾的 NUL，所以 `"ab"` 是
`02 00 00 00 00 00 00 00 61 62`。空的 `str` 或空的 `list` 是八個 `00`，後面什麼都沒有。

`float` 是 binary64 的位元樣式寫成小端的 `uint`,所以 `1.0` 是 `00 00 00 00 00 00 f0 3f`,`-0.0` 是
`00 00 00 00 00 00 00 80`。兩個方向都是算術:`encode` 以 2 的冪縮放找出符號、指數與 mantissa,`decode` 以
`math.ldexp` 重建值,兩者都不在記憶體裡重新詮釋位元組。每個有限值、兩個零與兩個無限大都逐位元原樣回來,
subnormal 也是。NaN 一律寫成唯一的 quiet NaN `00 00 00 00 00 00 f8 7f`,所以回來的仍是 NaN,但不保留符號與
payload。

`[T; N]` 不寫個數，因為長度就在型別裡，讀的一方本來就知道：放著 `1 2 3 4` 的 `[byte; 4]` 正好是
`01 02 03 04`。外部格式的固定長度欄位要的就是這一列，例如 16 個位元組的 nibble 區塊。只在執行期才知道的
長度是 `list[T]`，它的個數寫在線上。

`T?` 是一個位元組，nil 為 `00`、有值為 `01`，而且只有那個位元組是 `01` 時才接上 `T`。作為 `int?` 的 nil
是 `00`。有值的 `7` 是 `01`，再接 `int` `7` 的八個位元組。這不是 enum 那條規則——optional 不是 tag 再加
payload。

struct 就是欄位依宣告順序排下去，前後都沒有別的：沒有名字、沒有個數。空的 struct 什麼都不寫。
`struct P { x: int; y: int? }` 放著 `1` 與 nil 時，是那個 `int` 的八個位元組，再接一個 `00`。

enum 先把 tag 寫成一個 `int`，再把括號裡的每個 payload 型別依序寫出。沒有 payload 的 variant 停在 tag。
每個 variant 都沒有欄位時，tag 就是那個 variant 的 discriminant，也就是 `int(v)` 讀到的數，包含寫成
`= n` 的。任一 variant 帶 payload 時，tag 是不透明的（`E4006`），所以那個數是從 `0` 起算的宣告序號。
`enum E { A; B = 4 }` 把 `B` 寫成 `04 00 00 00 00 00 00 00`。`enum Shape { Dot; Line(int) }` 把 `Line(3)`
寫成 `int` `1` 的八個位元組再接 `int` `3` 的八個位元組，把 `Dot` 寫成 `int` `0` 的八個位元組。

**沒有列的形式在欄位處被拒絕**(_E4124_):`rune`、tuple、`map` 與 `set` 沒有列,
`chan`、`Ref`、`fn` 與 handle 是 identity 而不是值,而宣告型別只有自己具備該 spec 時才能委派。型別是套用後泛型
型別的欄位,例如 `Box[P]`(`P` 兩者都 derive),經由它自己的 `encode` 編碼,並經由帶著型別引數的型別
`Box[P].decode(src)` 解碼。只有當引數是正在 derive 的型別自己的參數時,`decode` 才被拒絕:`struct P[T]` 裡的
`B[T]` 沒有型別可讓 derive 出的本體點名。`Box` 上 derive 出的 `Encode` 會向每個型別引數要求它,所以型別為
`Box[rune]` 的欄位在父型別的宣告處是 _E4124_,因為 `rune` 沒有 `Encode`。手寫的
`impl[T: Encode] Encode for Box[T]` 也以同樣方式委派,它的 bound 同樣在欄位處檢查。`Box[int]` 欄位則經由 `int`
的編碼。

**`decode` 在哪些輸入上失敗。** 以下每一種都是 `Result` 的失敗,絕不是 abort:

- 輸入在值結束前就用完;
- 沒有任何 variant 的 tag,無欄位 enum 與帶 payload 的 enum 皆然;
- optional 的存在位元組或 `bool` 既不是 `00` 也不是 `01`;
- 一個放不進 `int` 的個數,或大於其後剩餘位元組數的個數——在為它建立任何東西之前就檢查,所以由空 struct
  組成的 list 也受同一個上限約束;
- 位元組不是合法 UTF-8 或含有 NUL 的 `str`,經由 `guard { str(bytes) }` 讀取。

值之後剩下的位元組**不是** `decode` 的失敗:巢狀的值後面一定還有位元組,所以輸入是否該在那裡結束,是呼叫端的
問題,由 `src.remaining()` 回答。

在**泛型**型別上,每個參數都以該 spec 為 bound——`impl[T: Encode] Encode for Box[T]`。primitive 經由它在
`codec` 的 impl 滿足這個 bound,所以 `Box(3).encode(out)` 寫出那個 `int`;`Box[rune]` 則沒有 `encode`,呼叫處是
_E4010_。derive 出的 `decode` 沒有引數提到 `T`,所以 `T` 取自答案落地的位置:
`r: Result[Box[int]] = Box.decode(src)` 解碼出一個 `Box[int]`,而 `r := Box.decode(src)` 是 _E4009_。

當線上格式必須不同——換一個 key、或刻意不把某個欄位放上線——就**手寫 impl 而非 derive**；它取代生成的那一份，
所以仍是唯一 canonical 實作，仍然沒有 macro。

`Decode` 回傳 `Result[This]`，所以格式錯誤只是一般的 value-tier 失敗——happy path 免 `guard`、出錯以 `?`
傳播——絕非 abort。（`Result[T]` 非 FFI-safe，但這裡無妨：`Encode`/`Decode` 是純 Zerg spec，永遠不跨
C 邊界——見 [FFI](../runtime/ffi.zh-TW.md) 參考。）
