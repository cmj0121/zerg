# Zerg Spec 與 Generics（Specs & Generics）

Zerg 如何抽象行為——`spec` 介面、泛型 bound、spec 當型別用的 existential,以及每個型別都有的內建 spec。屬於
[語言參考](../language.zh-TW.md) 的一部分。亦有 [English](specs.md) 版本。

行為分成**兩層**。型別可定義 **inherent method**——自有行為，只有握著具體型別時才能用。而**抽象**一律透過
**`spec`**：一個具名的行為介面——method 簽名，其中有些帶 **default body**（見下）——且**永不含 field**、
**永不含 associated type**、**永不含 associated value**（見下節）。滿足是 **nominal**：型別必須**明確宣告**它實作某 `spec`，且每組
**(型別, spec) 只有一個正規 impl**——**帶參數**的 spec 會把參數算進這組，所以 `Indexable[int, T]` 與 `Indexable[Range, list[T]]`
是不同組、各有自己的正規 impl（見下方「解析帶參數的 spec」）。

`spec` 是抽象行為的**唯一**機制，因此它扮演三個角色——泛型參數的 **bound**、型別所 **conform** 的介面、以及
（見下）**當成型別本身**。內建行為也都是 spec、不是編譯器魔法：`Err` 就是 `Error` spec，相等、排序、雜湊、迭代、
以及 opt-in 的轉換都是普通 stdlib spec。型別的 inherent method 不必隸屬任何 spec；**唯有 spec 所保證的，才可被抽象**。

**spec bound 就是泛型型別的完整介面。** 在泛型於 `T` 的程式碼裡，對一個 `T` 值唯一能用的操作，就是它 spec bound
所宣告的 method——它的欄位與任何 inherent method 都不可見。因此：

- **空的 `spec`** 是合法的 bound、被所有型別滿足，但它保證**零**行為：這種 `T` 只有 memory model 給的**結構能力**
  ——copy 它、`del` 它、當參數傳、存起來、送進 channel——連一個 method 都沒有。
- **相等、排序與雜湊都是 opt-in、絕非自動。** 沒有**自動實作的 `Object` spec**、也沒有隱式的 `==`。一個型別只有透過
  **`#[derive(Eq)]`** 或手寫 `impl Eq` 才取得結構化相等（`==` / `!=`）,透過 `derive(Ord)` 取得全序,透過
  `derive(Hash)` 取得雜湊;比較兩個沒有 `Eq` impl 的型別的值是編譯錯誤。上面那些結構性
  記憶體操作是例外,因為那些是表徵的性質、不是 spec 抽象的行為。撐起 `derive` 的那套 compiler 擁有的
  **結構化衍生**（**`Eq`**、**`Ord`**、**`Hash`**、**`Encode`** 與 **`Decode`** 在 `struct` 與 `enum`
  （不論有無 payload）上已建置）
  見 [Derive 與預設行為](derive.zh-TW.md) 參考。

`spec` 也可**當型別用**，不只是 bound：spec-typed 的值可持有任何實作它的型別——heap-boxed、single-owner、
scope-owned，並**動態 dispatch**（實際要跑哪個 method，在執行期依值的真實型別決定）。抹除是**對值單向**的——一旦
boxed，具體值就被隱藏、**永遠無法還原**（不能 downcast、不能 reinterpret；要拿到具體型別只能「一開始就留著」、無從
反抹除）。它的**身分**是另一回事：**`x is T`** 問「這個 boxed 值的具體型別是不是 `T`」、產出一個純 **`bool`**，
答案是從 box 本就帶著的 dispatch 身分讀出來的（見下方「型別測試」）。

**沒有 `dyn`，將來也不會有。** existential 的兩種編碼這裡都已經有了：**開放**的那個是 closure——一個持有被捕獲
實作者的函式值結構，也就是 [`#[obj]`](#obj把一個-spec-的方法當成值持有) 生成的東西——而**封閉**的那個是 `enum`，
它的 `match` 會把具體型別交還。`dyn` 這個關鍵字會是前者的第三種拼法，只是把 vtable 放在 closure 已經在的位置。
無論其他怎麼變，有兩件事都留在門外：**每個 instance 一個 header**，那會讓每個值為多數程式沒有的使用點付費、而且
仍然解決不了異質大小；以及 **object-safety 閘**，因為 `#[obj]` 已經據以拒絕的那張表就是同一張。

在一個 boxed 值上，**unary** 操作會 dispatch 到真實型別、可用：它的 spec method，加上 `debug`，以及結構性記憶體
操作（`del`、傳參、存欄位、送 channel）。box 是靠繫結來複製的，絕不是靠 method：`g := e` 建出一個獨立的新 box
（內含 `Ref` 值 refcount-bump），而 `e.copy()` 是 _E3131_，也就是任何型別缺少某個 method 時給的那個診斷。但
**binary same-type** 操作——`Eq` 的 `==` / `!=`、`Ord` 比較、以及因此的 `Hash` keying——**不可用**：它們的 `other: This`
運算元正是抹除掉的具體型別，而 `is` 只測身分、絕不把它交回。兩個 boxed 值因此**永遠不能以值比較**。box 一個值是為了
動態 dispatch 它的 spec method；要比較、排序或當 key，就留著具體型別（monomorphized 的 `[T: S]` bound）。

同一道關卡也落在另外兩類成員上：spec 的 **associated function**（`fn This.zero() -> This`——無 receiver，box
沒有可供分派的 _起點_）與它的**泛型 method**（vtable 每個型別一格、而非每個型別實參一格）。兩者都需要一個**具名的
具體型別**，所以在 **existential 上**各自是 compile error——這不是禁止該 spec 當型別，只是禁止那一個呼叫，和 binary
op 完全一樣。因此**沒有 object-safety gate**：一個 spec **永遠可以當型別**，box 就只提供「單憑 `this` 就能分派」的
東西——並把回傳 `This` 的結果 re-box 成同一個 spec。

`spec` 當**型別**用是**已經建起來的**。`fn go(g: Greet)` 收一個 box,`g: Greet = En(7)` 建一個,`list[Greet]`
可以裝一組不同型別的實作者,`g.hello()` 透過 box 帶著的見證表分派,`g is En` 讀的也是同一張表。box 是一個計數
cell,它擁有自己的 payload:複製它會建出一個獨立的 cell——spec 值是一個**值**——而且它會在作用域結束時被還回去,
和其他每一個被擁有的值一樣。

> **[not yet]** **沒有任何實作**的 spec 沒有見證表,因為那張表是從 `impl` 寫出來的。它仍然是型別——
> `fn go(g: Greet)`、欄位、`list[Greet]` 與 `g is En` 在沒有實作者時都能編譯——但透過它呼叫或 render 是
> _E9118 NotImplemented: a call to `hello` through the spec `Greet` while nothing implements it_。參數化的
> spec 更窄:只有 `impl Conv[int] for A` 時,`c: Conv[str]` 在型別本身就是 `E9118`。

box 會 **render**。見證表在 copy 與 drop 旁邊帶著一個 rendering,填的是 payload 自己的那一份——所以 `print sk`
對一個 `Sink` 會顯示它裝著的 `Stderr` 或 `Chan`,而 `list[Shape]` 會把每個元素印成它自己的型別。

**參數化的** spec 也是型別,那是第三個角色的完成:`fn go(c: Conv[int])` 收一個箱子,`list[Conv[int]]` 裝得下
兩個實作者,而同一個型別可以在**兩個**引數上實作同一個 spec——`impl Conv[int] for A` 與 `impl Conv[str] for A`
並列,兩個箱子各自分派到自己那一支。從頭到尾用的都是 `ast.spec_key` 這把鍵:見證表本來就以名字**加上引數**為
鍵,而成員現在安置在同一把鍵底下。

box 服務不了的三種成員,各自都在呼叫處被拒:**二元同型別**成員是 _E3155_,兩個 box 之間的 `==` 與 `!=`、
任何把 box 當成部分來比的 `==`(`[e] == [f]`)、以及在 box 的集合上用 `in` 也是(放在 `T: Eq` bound 上的
box 是 _E4010_);**泛型方法**是 _E3157_——一張表每個必要成員一個槽位,而泛型方法會需要每個型別引數一個——
**associated fn** 則是 _E3160_,不論透過 box 還是 spec 本身的名字。

concrete bound 的 generic 會在產出的 C 裡 **monomorphize**——編譯器為每個具體型別各生成一份特化版本——而把 `spec`
當型別用是唯一改用 dynamic dispatch 之處。concrete type 之間**沒有 subtyping**，所以泛型是**不變（invariant）**
的：`list[Cat]` 不是 `list[Animal]`——要抽象一整族就用 spec bound（`[T: X]`），而非 subtype 代換。

**型別引數由呼叫端解出**,而且是結構性的:宣告為 `list[T]` 的參數收到 `list[int]` 就決定了 `T`,所以 `max(a, b)`
不必寫 `[int]`。沒有任何引數提到的型別參數是編譯錯誤而非猜測;而 **bound 在 instantiation 時檢查**——那是具體型別
第一次存在、可供檢查的地方。

泛型 **`fn`**、泛型 **`struct`**、泛型 **`enum`** 與泛型 **method** 全都建好了,指名一個以上 spec 的 bound 也是
——`T: Eq + Show` 是一個連言,而沒被滿足的那個 spec 就是拒絕訊息會指名的那個。一個帶著自己 `[U]` 的方法,寫在一個
帶著自己 `[T]` 的型別上,兩份參數列都解得出來:`T` 由接收者決定(因為它就是第一個參數),`U` 由引數決定。

> **[not yet]** 參數化的 spec 不能拿來 bound 一個 **spec 自己的**型別參數:`spec Ix[K: Same[int]]` 是
> _E9001 NotImplemented: a parameterized `S[…]` as a bound — this compiler carries a spec's type arguments only
> on an `impl`_。函式與 struct 的 bound 都收得下——`fn go[T: Conv[int]]` 與 `struct Holder[T: Conv[int]]` 都建得
> 起來——所以那是**一個**位置,不是「任何地方」。

```refused E9001
spec Same[T] {
 fn same(o: T) -> bool
}

spec Ix[K: Same[int]] {
 fn at(k: K) -> int
}

fn main() {
 print 1
}
```

一個**實作**（型別滿足某 spec）本身不帶可見性標記：coherence 要求一組 `(型別, spec)`（含參數）到處都解析到同一個實作，
因此實作既不能被藏、也不能被複製——它的作用範圍恰好是「型別與 spec 同時可見之處」。
實作是為**已宣告的型別**(具體或泛型)寫的,spec 的實作也可以寫在內建 scalar 上——`Box[T]` 可以實作 `Iterator`。

目標帶著型別引數的 `impl`,在那個目標是**已宣告的**泛型型別時是可用的:`impl Atomic[int]` 與
`impl Show for Box[int]` 就是對那些特化的實作,以型別自己帶著的應用名字為鍵。同一個 template 上的兩個,是兩個
實作、不是一個——那正是「以裸名字為鍵」原本讓它不可能的事。

**內建容器**目標則不是,而這是語言的答案、不是缺口:_E2099 an `impl` on `list[int]` — a built-in container
is not a declared type, so there is no name to key an implementation by_。一個 `list[int]` 根本沒有名字——它是
一個容器加上元素型別——而實作是以名字為鍵的。想讓一個 list 滿足某個 spec 的程式,把它放進一個 `struct`,
再實作那個 `struct`:

```zerg
spec Size {
    fn size() -> int
}

struct Ints {
    pub xs: list[int]
}

impl Size for Ints {
    fn size() -> int {
        return this.xs.len()
    }
}

fn main() {
    print Ints([1, 2, 3]).size()
}
```

內建型別上的 **inherent** `impl` 同樣永久拒收——_E3171 an inherent `impl` on the built-in type `int` — an
inherent impl belongs with its type_。那正是下面的 orphan 規則少了兩個 owner:沒有任何 spec 的模組能擁有
inherent impl,而型別的主人是語言本身。

內建 scalar 上的 **spec** `impl` 則建好了:spec 是這個程式的,而 coherence 要求的就是這個。`codec` 的
`impl Encode for int` 就是一例,`int.decode(src)` 與 `x.encode(out)` 呼叫到的正是它。scalar 經由這樣的 impl
滿足 bound,所以 `Box[int]` 滿足 `T: Encode`。

帶著**自己**型別參數的 `impl` 建好了,而那正是 `GRAMMAR#impl-decl` 把參數放在那裡的用途:
`impl[T] Show for Box[T]` 是**一個**實作,代表它的目標的每一次實例化,並且如同泛型 `fn` 依每次呼叫特化那樣、依每次
實例化被具現出來。inherent 的 `impl[T] Box[T]` 是同一個形狀、只是沒有 spec。旁邊再放一個具體的 `impl Box[int]`,
實作只有那一個實例化才有的東西,兩者不會相撞:它們是兩個不同型別的實作。

參數的 **bound** 在兩種形狀中都同樣被保留:`N` 沒有 `Show` 時,`impl[T: Show] Box[T]` 就不是 `Box[N]` 的實作,
所以它的方法與 associated fn 都不在那裡,要求其中之一的使用——`Box(N(1)).get()` 或 `Box.make(N(1))`——會因該
bound 被拒收(_E4010_),即使那個本體從未用到它。

這種 impl 的 **associated fn** 經由不帶參數的型別取用——`Box.make(3)`——impl 的參數如同泛型 `fn` 的參數,
由呼叫解出,所以 `Box.make(3)` 就是 `Box[int]` 的 `make`。也可以經由寫出引數的實例化取用——`Box[int].make(3)`、
`Pair[int, str].make(1, "a")`（[`GRAMMAR#type-call`](../../GRAMMAR)）——它在讀呼叫之前就決定了每個參數。fn 在簽名與
本體中都沒寫到的參數沒有東西要決定——`fn one() -> int` 在每個 `T` 之下都是同一個本體。寫到了卻沒有任何引數
能決定的參數,取自答案落地的位置,所以 `b: Box[int] = Box.empty()` 就是 `Box[int]` 的 `empty`;沒有位置時
則被拒收(_E4009_)。

以 bound 為條件、涵蓋「所有滿足某 spec 的型別」的 **blanket 實作不提供**,以保持解析可判定;也**沒有「所有型別都
有」的實作**,包含上面那個 per-type opt-in 的 `Eq`。

**一個方法以它的名字為鍵,而當名字本身不唯一時,再加上宣告它的那個 spec。** 一個型別的方法共用同一個命名空間——spec
宣告的與 inherent 的一視同仁——所以第二個 `impl X for A` 仍然是 _E4025 `A` declares … twice_。兩個**不同的** spec
剛好宣告了同名方法時並不相撞:`impl Show for P` 旁邊放 `impl Tag for P`、兩者各有一個 `label`,是兩個實作,它們的兩個
`label` 以 spec 分辨,正如 `impl Ix[int]` 與 `impl Ix[str]` 以它的**引數**分辨——那也是[型別](types.zh-TW.md)拿到第二個
`Into` 的原因。一次使用指的是哪一個,由下面 `#[obj]` 那節的收窄規則決定。

> **[not yet]** 有三種相撞仍然是同一個名字。旁邊有一個同名的 **inherent** 方法是 _E4025 `P` declares `label`
> twice_,正如下面那條規則所要求的;與 `Eq`、`Ord` 或 `Hash` 相撞也是——運算子是依名字降階到它們的成員的——任一個
> impl 帶有自己的型別參數時也是。
>
> 鍵的一個鄰居也還沒建好。**orphan** 那一半往內落了一層——一個 `impl` 屬於 spec 的模組或型別的模組,因為模組是
> 這個實作唯一有的範圍,而且沒有 package 層可供這條規則伸到。

## `#[obj]`——把一個 spec 的方法當成值持有

`#[obj]` 就是你想要**異質集合**時寫的東西:標在 spec 上,它生出一個 companion **函式值 struct**——一個方法
一個欄位——加上一個**泛型包裝**,把任何實作者變成它。那個 struct 就是一個 existential 的**開放編碼**(見上),
所以一個 `spec` 被當**型別**用,就是同一件事、只是改由 compiler 來寫。兩者都建好了;差別在代價、以及裝得下
什麼——object 是一個裝著函式值、捕捉了實作者的 struct,box 是一個指標加旁邊一張表。

```zerg
#[obj]
spec Draw { fn draw() -> str }
```

就是:

```zerg
struct DrawObj { pub draw: fn () -> str }
fn draw_obj[T: Draw](v: T) -> DrawObj {
    return DrawObj(fn () -> str { return v.draw() })
}
```

分成兩段 fence 而不是一段,因為它們是同一組宣告的兩種寫法、不是一支同時裝著兩者的程式:寫在一起是
_E3078 `DrawObj` is declared twice_。

**開放性來自包裝點**,不是來自執行期的任何東西:`draw_obj` 針對每個實作者 monomorphize,回來的東西只有一個
型別。所以 `list[DrawObj]` 是異質的,而且**沒有 vtable、沒有任何值帶 header、也沒有 downcast**——你可以呼叫
spec 宣告的東西,不能問裡面裝的是什麼。需要問的時候,答案是 `enum` 加 `match`。

有三種形狀會被**拒絕**,判準與委派式 `derive` 相同——**那個改寫存不存在**:

- **`mut fn`**:被包起來的值是複本,寫穿它會改到沒有人讀得到的東西。這裡的 object 是不可變的;
- 收 **`This`** 的方法:它需要 object 已經忘掉的那個型別——那個形狀是 `enum` 上的 `#[derive(S)]` 在做的;
- **不是 spec** 的東西:沒有方法可以持有。

因為 spec 是 nominal，兩個各自獨立宣告的 spec 可能撞用同一個 method 名。型別仍可同時實作兩者、並各別當其一使用——
歧義只存在於「同一個值必須**同時**滿足兩者」之處（`T: X + Y` 的 bound、型別為 `X + Y` 的值、或對同時實作兩者的值
做裸 `x.foo()`）。Zerg 在編譯期**拒絕它**、而不引入 fully-qualified 呼叫語法來消歧——你把靜態脈絡收窄到單一 spec
來解（單 spec 的 `[T: X]` bound、spec-typed 值、或寫在兩個 impl 其中之一裡面的 body）；要讓一個 method 被多個
spec 共用，就讓它們**源自同一個共享 spec**。裸 `x.foo()` 與 `[T: X + Y]` bound 都得到 _E3154 `foo` on a P is declared
by more than one spec implementation, and this call says which by nothing_。spec 可跨 package 邊界實作到什麼
程度、以及 coherence 如何維持全域唯一，見 [Module、Package 與 Program](../runtime/package.zh-TW.md)。

**在具體值上解析出的名字必須恰指一個 method**——同一條反歧義規則,現在落在具體呼叫。**inherent method 不得與型別
所實作的任何 spec method 撞名**:在 impl 處 compile error。想給型別「自己版本的 spec method」,就**override** 它
(dispatch 仍 canonical);inherent method 是給「*不屬於*任何 spec 的行為」用的,所以撞名是誤用、不是要去排優先序。

**一個 spec 可以要求 super-spec。** 在 spec 名字之後，`: Bound` 指名每個 implementer **也**必須實作的一或多個
spec——`spec Ord: Eq` 讓 `impl Ord` 也要求 `impl Eq`，而 `+` 連接則要求多個（`spec Sorted: Ord + Hash`）。
super-spec 做兩件事：它是**前提**（不先實作 `Eq` 就無法實作 `Ord`），並把 super-spec 的 method **放進 `This` 的可視
範圍**、可用在該 spec 自己的 default body 裡——於是 `Ord` 的 provided body 可以在 `this` 上呼叫 `Eq` 的 method。這
正是扁平模型不得不放棄的**跨 spec default-body 重用**。super-spec 與**用處**的 bound 不同：需要同時具備多種能力、是在
**呼叫處**以組合 bound 說出——`[T: Ord + Hash]`，`+` 讀作「而且」——而 super-spec 是把一個真正的實作相依性 baked 進
spec 本身。一個只是被共用、而非被相依的能力，仍可自成一個 spec、在 bound 裡與其他並列。

## 解析帶參數的 spec（Resolving a parameterized spec）

**帶參數**的 spec 把它的參數摺進實作身分裡，所以一個型別可以同時實作多個——一個序列 `Seq[T]` 同時實作 `Indexable[int, T]`
（取元素）與 `Indexable[Range, list[T]]`（切片），各自把輸出型別放在第二個參數：

```text
spec Indexable[K, V] {
    fn index(k: K) -> V
}
impl[T] Indexable[int, T]         for Seq[T] { fn index(i: int)   -> T       { … } }
impl[T] Indexable[Range, list[T]] for Seq[T] { fn index(r: Range) -> list[T] { … } }
```

因為參數 `K` 出現在 method 簽名裡，一次使用 `xs[k]` **依 `k` 的型別靜態解析**——編譯器以「為 untyped literal 定型」的
同一套機制，挑出 `K` 相符的那個唯一 impl。三種結果，**沒有預設退路**：

- **恰好一個** impl 與引數型別相符 → 解析完成、免標註；
- **零個** → 普通型別錯誤；
- **兩個以上**（僅當引數是能吻合多個 `K` 的 untyped literal 時）→ **硬編譯錯、要你標註**。它**絕不**降級成警告、也不由
  預設挑一個：不像未覆蓋的 `match`（其退路是響亮的 `MatchError`），一個解析錯的 impl**沒有安全退路**——會默默跑錯的碼。

不同的具體參數彼此永不重疊，所以解析是明確定義的；唯一的問題只是「多個都命中時，這次指的是哪一個」。concrete-bound
泛型直接指名參數（`[X: Indexable[int]]`）、或當場綁定它（`[X: Indexable[K]]` 綁定 `K`），所以 **bound 永遠不歧義**
——只有「對一個有多個實作的值做裸使用」才會。要在**執行期**、而非依引數型別做選擇，就改用 `enum`。

一個帶參數的 spec 可以在**好幾個**引數上被實作。`impl Ix[int] for C` 與 `impl Ix[str] for C` 兩者都宣告得出來:
method 是以它的名字**加上它的 spec 的引數**為鍵的(`ast.spec_key`),所以那兩個 `ix` 正是被那個本來就該區分它們的
引數分辨開來。上面那組 `Indexable[int, T]` / `Indexable[Range, list[T]]` 因此宣告得出來,第二個 `Into` 也是。

> **[not yet]** 沒有答案的是**裸呼叫**:`c.ix(5)` 得到的是 _E3154 `ix` on a C is declared by more than one
> spec implementation, and this call says which by nothing_。在泛型程式碼裡由 bound 固定目標;在它之外
> 沒有東西可讀,而本節描述的那三種結果解析,正是要來回答這個問題的。

```refused E3154
spec Ix[K] {
 fn ix(k: K) -> int
}

struct C {
 pub n: int
}

impl Ix[int] for C {
 fn ix(k: int) -> int {
  return this.n + k
 }
}

impl Ix[str] for C {
 fn ix(k: str) -> int {
  return this.n
 }
}

fn main() {
 print C(10).ix(5)
}
```

## 型別測試（Type tests）——`is`

existential 藏起值、但沒藏起**身分**——就是上面介紹過的 `x is T` 測試。它不是 downcast、也不為語言添加任何
reinterpret（見 [型別轉換](types.zh-TW.md)）。`T` 必須實作 `x` 所定型的那個 spec，否則測試靜態上不可能、會被拒；
對一個具體型別**已知**（非 existential）的值，答案是編譯期常數。

因為 `is` 永不交出具體值，它只能驅動**控制流、不是資料存取**：你可以就「它是不是 `T`」分支，但要讀 `T` 自己的欄位，
你必須**一開始就握著具體型別**、從未 box 它。它就是個普通 `bool`——用在 `if`、搭 `not` / `and` / `or`、或當 `match`
guard——不需要任何新的 pattern 形式。它的主要用途是對**被抹除的錯誤**依型別分派
(見 [Null-safety 與錯誤處理](../code/errors.zh-TW.md))。

上面那句話的三半都已經建起來了。**error kind** 比較的是 `Err` 攜帶的 tag;**裝箱的值**比較的是它被裝箱時
對上的那張見證表,也就是它本來就帶著的 dispatch 身分;其他每一個運算元都有已知的具體型別,於是那個測試就是本節
所定的那個編譯期常數。強 `type X = Y` 在這裡是**它自己的**身分:`m is Meters` 與 `m is int` 不是同一個問題。
一個沒有實作該 spec 的型別從來就不會在那個 box 裡,所以那是編譯期的 `false`,而不是去比對一張沒有任何程式
擁有的表。

一個**指不出可比對型別**的名字會被拒收、而不是被回答:一個 `spec`、一個需要引數的名字(`list`、`Result`)、
一個內建別名(`bytearray`),以及一個 error-carrier 建構子(`Left`)——每一個都是
_E9078 NotImplemented: `is P` — an `is` test compares the operand's own type against a named one here, and
`P` names no type to put on the right of it; GRAMMAR#cmp-expr takes any `type-name`, so this is a narrower
test than the grammar writes_。這道拒收,正是讓 `xs is list` 不會對一個**確實是** list 的值,自信地回答
`false` 的那一道。

## Method、`this` / `This` 與 default body

一個 **method** 是帶 **receiver** 的函式——被呼叫的那個實例，名為 **`this`**；receiver 自身的型別是 **`This`**。
`This` 在「具體型別尚未知」處指「**實作它的那個型別**」——同型別的運算元（`fn less(other: This) -> bool`）、或
**associated function** 的結果（`fn This.zero() -> This`，也就是 constructor——它沒有 receiver，所以也沒有 `this`）——並在每個實作裡
解析成具體型別。**帶參數**的 spec 的參數（`Indexable[K, V]`）是**另一件事**：一個自由選的型別——每個 impl 固定
一次、摺進 (型別, spec) 身分裡；沒有第三種由 implementer 選的型別（見下節）；
唯有 `This` 是被逼定的 self-type，永非選擇。

spec 的 method 分兩種：

- **required**——只有簽名、無 body；每個 implementer 都必須供給。
- **provided**——簽名**帶 default body**，用 required（及其他 spec）method 作用在 `this` 上定義、碰不到 field。
  implementer **沿用**它、或以特化版**覆寫**（例如更快的 `contains`）；覆寫仍須維持慣常語意，且 `(型別, spec)` 的
  實作無論如何都保持 canonical。

**associated fn 寫成 `fn This.name`**,spec 與供給它的 impl 都這樣寫。單寫 `fn zero() -> This` 仍是方法——spec
可以要求一個不理會 receiver 的方法——而簽名沒有 body 可供分辨,所以由這個標記決定。它經由型別取用:`Cents.zero()`,
或在受該 spec 約束的程式碼裡寫 `T.zero()`,這正是單態化的 `T` 的用處。成員 body 裡的 `This.other()` 指實作者自己的
那一個;associated fn 可以是 required,也可以是 provided。

```zerg
spec Zero {
 fn This.zero() -> This
}

struct Cents {
 pub v: int
}

impl Zero for Cents {
 fn This.zero() -> Cents {
  return Cents(0)
 }
}

fn zero_like[T: Zero](x: T) -> T {
 return T.zero()
}

fn main() {
 print zero_like(Cents(7)).v
}
```

這些拒絕都由標記推得。impl 與 spec 必須對成員種類意見一致(_E3016_);enum 的 variant 也一樣,因為它的名字會被同一個
`E.zero` 取用。`mut fn This.f` 沒有 receiver 可改(_E2090_),讀 `this` 的 body 沒有實例可讀(_E2091_)。inherent
`impl` 不寫標記,因為那裡由 body 決定(_E2089_)。`#[obj]` 持有值的方法,delegating derive 把呼叫交給 variant 的
payload,沒有 receiver 時兩者都無從運作(_E3162_、_E3161_)。

沒有引數提到的型別參數,在答案落地的位置解出([型別系統](type-system.zh-TW.md#一個型別如何被決定)):
`fn mk[T: Zero]() -> T` 以 `a: A = mk()` 呼叫就是 `mk[A]`,而 `a := mk()` 沒有位置指出是哪個型別,
在呼叫處是 _E4009_。

provided body 的 field-blind 是在**寫下它的 spec 上**被檢查的：在那裡讀 `this.n` 會拿到
_E3138 `Greet.hello` reads `this.n`, and a spec is field-blind_。錯在 spec 而不在任何一個 implementer——這個 body
對每個型別都是錯的，包含剛好帶著 `n` 的那個——所以它只被報一次，而且就算還沒有任何型別實作這個 spec 也會被報。

**一個 `spec` 成員永遠不是 `unsafe` 的。** `GRAMMAR` 推導出 `fn-sig ::= 'unsafe'? 'mut'? 'fn' …`，所以這個形式
寫得出來；它被**帶著理由**拒絕，而不是擱在未建置狀態：_E4111 a `spec` member is never `unsafe`_。這兩個字是
不同種類的陳述。`unsafe` 說的是**誰簽字**——編譯器不做保證，由某個人負責（見 [FFI](../runtime/ffi.zh-TW.md)）。
`spec` 說的是**一個方法做什麼**。實作怎麼守住自己這一側——一次外部呼叫、一次 raw load——是實作自己的事，在它
發生的地方用 `unsafe { … }` 簽掉，而不是公告在介面上。

**所以實作也不得供給一個 unsafe 的方法**——_E4112_，位置在 `impl` 上。這是同一條規則從另一端讀，而它必須落在
**宣告處**，理由是 **box**：在具體型別上、或經由 bound 呼叫時標記看得見，呼叫者規則找得到它；但 box 會抹除型別，
witness table 會直接放著那個 unsafe 函式。安全程式碼曾經就這樣呼叫到它、印出答案，而**沒有任何診斷**。一個實作
不得承諾得比它所供給的介面更少;要求才是呼叫者讀的東西,而讀它的人根本看不到那個具體型別。

一個在分組裡的 **inherent** 方法不受影響:它沒有供給任何契約,也就沒有東西可以違背。至於**完全不**開啟任何
成員的東西——`spec` 內文裡的 `unsafe { … }` 也在其中——仍然拿到 `E2036`。

於是一個只有 1 個 required method 的 spec，能免費給 implementer 一堆衍生 method——`Iterator` 由 `next` 衍生
`map`、`filter`、`count`……——而「spec bound 就是完整介面」這條規則便讓它們**全部**（required 與 provided）都能對
被 bound 的 `T` 呼叫。這些 provided default 都是**行為性**的——寫在 method 上、不碰 fields；另一個由 compiler
讀取型別結構來生成 impl 的**結構性**層，見 [Derive 與預設行為](derive.zh-TW.md) 參考。

一個 method 或 function 可帶**自己的型別參數**、疊加在 receiver 上面：`map[U](this, f: fn(T) -> U)` 在 spec 的
`T` 與 receiver 的 `This` 之外再加一個 `U`，每個具體組合各 **monomorphize** 一份。provided method 也能泛型——這
正是讓 adapter 能改變 element 型別（`T` → `U`）的關鍵。

**dispatch 一致。** 每個 spec method，不論 required 或 provided，都解析到該型別的 **canonical impl**——有覆寫用
覆寫、否則用 default。所以一個 default body 呼叫另一個 spec method 時，會叫到型別的覆寫（用 `next` 定義的 default
`count`，會用被覆寫的 `next`）；**default 沒有靜態分派的例外**，而機制就是上面已經定義過的那一套。這對**直接在
具體值上呼叫**也成立:`c.provided()` 有覆寫就跑該型別
的**覆寫**、否則跑 spec 的 **default body**——不需要裝箱,所以 provided method 並不侷限於動態分派那條路徑。

## Associated type 與 associated value

spec 承載**行為,別的都不承載**。它不宣告 **associated type**——由每個 impl 填入的型別 `type Item`,投影成
`This.Item`——也不宣告 **associated value**——每個 impl 供給的編譯期常數,`BITS: int` 要求、`BITS := 32` 供給。
兩者都不是這裡的成員種類,也都不是文法 derive 得出的語法:**皆被具名拒絕**。associated type 是由 **impl** 選定的
輸出,所以要檢查一處 `This.Item` 的使用,必須先拿到 impl 才知道那個運算式的型別——型別往回流進推導。參數化的
spec 把同一件事往前講:associated type 是每個 impl 一個輸出,參數則是每個引數一個 impl(`Indexable[K, V]`,見上)。

> **[not yet]** 兩半都是**按名字拒絕**，都不是等著被建的形式：在 `impl` 裡寫一個是 _E9015 NotImplemented: an
> associated type binding `type … = …` in an `impl`_，從 **spec** 上投影一個是 _E9028 NotImplemented: an
> associated type projection `It.Item` — GRAMMAR lets a spec name a type its implementer supplies_。改從一個
> 被 bound 的參數上投影——`fn take[T: It](x: T) -> T.Item`——答案是 `E3069 undefined name`T``，那是一個沒學到
> 那個參數的型別位置，不是這條規則。`impl`裡剩下的東西根本
> 不是項目，而且它說出這件事、不承諾任何東西：
> _E2077`…`is not an`impl` item — GRAMMAR#impl-item derives a method, an associated value and an
> associated type\_。

**unsafe 的方法**不在其中,而且它不是用標記拼出來的:哪裡都沒有 `unsafe fn`
（[`GRAMMAR#fn-decl`](../../GRAMMAR)）。一個方法之所以 unsafe,是因為它的 `impl` 待在 module 層級的
`unsafe { … }` 分組裡,那是 [`GRAMMAR#unsafe-item`](../../GRAMMAR) 推導得出的——而呼叫者規則仍在它一直以來的
同一處讀它:從安全程式碼呼叫一個,就是 _E3083_。

代價落在**單一輸出的協定**上。`Iterable[T]` 可以在不同 `T` 上有多個 impl,固定的 `Item` 不行,所以釘死元素型別
的是 **coherence**——每個型別至多一個這種 impl,而 compiler 對其他每一組 (型別, spec) 本來就在檢查它。

每個 impl 一份的**常數**寫成普通的**型別常數**（見下）——一個型別給自己的值,沒有 spec 要求它。

## 型別常數（Type constants）

**型別常數**是每個型別一份的編譯期值,宣告在該型別的 `impl` 內、寫成 **`val-bind`**——`NAME := <const-expr>`
——以 `Type.NAME` 讀取（型別內部用 `This.NAME`）。它的初始化式是**常數運算式**——字面量、其他常數,或它們摺疊後的
算術——由編譯器在**編譯期代換**,不執行任何程式碼、也沒有副作用（摺疊是隱含的,與 `const` 關鍵字無關,後者只標記
shadow-proof 綁定）。因為建構就是一次普通的**呼叫**,一個型別可以給自己正規值:`ORIGIN := Point(x: 0, y: 0)`,
以 `Point.ORIGIN` 取用。身為編譯期常數,`int` 型的那種**可用於任何需要編譯期常數的位置**——包含固定陣列長度
（`[byte; Buffer.SIZE]`,見 [Collection](../code/collections.zh-TW.md)）。可見性用一般的 `pub` / private。

它與離開本章的 **associated value** 共用一條 production,而兩者的差別正是它留下來的理由:型別常數**不指向任何
spec**。它是一個型別給自己的值,沒有 spec 要求它,**也沒有 spec 能要求它**——一個想要求它的 spec 就又回到「由
impl 選定的輸出」。必須**摺疊**的值用常數形式,必須**執行**的用 associated fn（`fn max() -> This`）。

它**已經建好了**。`impl` 內的 `NAME := 32` 宣告一個以 `Type.NAME` 讀取、而永遠不以裸 `NAME` 讀取的常數——正是
這一點讓兩個型別可以各有一個 `LIMIT`,而一個 module 常數同時坐在旁邊。讀一個型別沒有的關聯值是
_E4089 `P` has no associated value `NOPE`_,而那句話取代的是一次外漏:在它之前,型別名字會被降階成一個**值**,
所以 `P.NOPE` 變成對一個型別取成員,由 `cc` 對著產生出來的程式碼抱怨。

這個拼法與 **associated fn** 共用,由 impl 的宣告區分兩者:impl 宣告 `name := …` 時,`Type.name` 是這個常數;
宣告 `fn name` 時,它是作為值的那個 fn（[函式](../code/functions.zh-TW.md)）。_E4089_ 是兩者都沒宣告的型別。

## 內建 spec（Built-in specs）

每個內建行為都是一個 spec、**靠實作（或 derive）它才取得**——沒有自動實作的頂層 spec、也沒有隱式的。通用的結構性
操作（`copy`、`del`、傳參、存起來、送進 channel）屬於**記憶體模型**、不屬於任何 spec bound（見
[值與記憶體](memory.zh-TW.md)）;其中 `copy` 對每個型別都被強制、永不缺席。`debug` / `display`——開發者取向與給人看
的文字渲染,`display` 預設為 `debug`——屬於 [Formatting & Text](../runtime/format.zh-TW.md);複合值結構化渲染,identity
則被指名拒絕。其餘一切都是型別 **opt-in** 的 spec、由泛型 bound 把關:

- **`Eq`**——結構化相等,驅動 `==` / `!=`,靠 `#[derive(Eq)]` 或手寫 `impl Eq` 取得;channel 或 `fn` 欄位以 identity
  比較。它**同時要求** `eq` 與 `ne`——只給其中一個的 impl 會得到
  _E3017 `P` does not implement `ne`, which `Eq` requires_——因為 `!=` 是被分派的,不是靠對 `==` 取反導出的。
  一個**沒有 `Eq` impl 的型別不能被比較**——對它用 `==` 是編譯錯誤、絕非靜默的結構化 default。

  一個**無名形式**——`list`、`map`、`set`、tuple、array——沒有宣告可以 derive，程式也寫不出什麼給它，所以它靠
  〈型別〉的「由組成部分繼承」規則取得 `Eq`：恰在它每個部分都有時。兩個 `list[int]` 的 `xs == ys` 能比，
  `list[N]` 在 `N` 滿足時滿足 `T: Eq` bound，而它的 `!=` 就是取反——無名形式沒有寫下可以分派的 `ne`。

Zerg **不設兩值之間的 instance-identity 測試**：copy-by-value 下值的副本本就是不同 instance、且無 aliasing，
「同一個 instance？」只對 channel 有意義——太 narrow、不值得一個運算子。相等在型別 opt-in 之處是**結構性**的 `Eq`。
**`is`** 關鍵字問的是另一件事——existential 上的**型別身分**測試 `x is T`（見型別測試）——「這裡 box 的是哪個具體
型別？」，而非「這兩個是不是同一個值？」。

> **[not yet]** 本節所描述的內建 spec 裡,編譯器宣告的是:上面的 **`Eq`**、下面的 **`Ord`** 與 **`Hash`**、
> bitwise 的 **`BitAnd`**、**`BitOr`**、**`BitXor`**、**`Not`**、**`Shl`** 與 **`Shr`**、
> **`Into[T]`**（見 [型別轉換](types.zh-TW.md#into--一個普通的轉換-spec)）、**`New[A]`**
> （見 [型別轉換](types.zh-TW.md#new--checked-建構式)）與 **`Iterator[T]`**（見下方迭代）。`Error`、`Iterable`、
> sealed 的 `Ref`,以及其餘的運算子 spec——`Add`、`Sub`、`Mul`、`Div`——根本不以宣告的形式存在,所以它們指名不了:
> `impl Add for P` 報 _error: E3013 no spec named `Add`_,也就是「沒有人寫過這個 spec」的普通訊息。沒有 `Ord` 的
> 型別是被運算子、而不是被 spec 擋下:`P(1) < P(2)` 報的是 _E3044 operator `<` orders two
> numbers or two strs, and these are P and P_,它指名的是運算元型別,對缺席的 `Ord` 隻字未提。其中好幾個所描述的**行為**是
> 內建的、不經那個 spec 也到得了——`str` 的 `+` 串接、`Err` 所指的錯誤分類以及它回答的 `message()` / `unwrap()`、`chan`
> 的 refcounted 關閉——但它們由編譯器擁有,使用者型別加入不了——不論那個型別上有沒有 `#[derive(Eq)]`。從這裡到本章結束的每
> 一句,都是對著這個缺口所寫的規範。

其餘的 spec 同樣是 **opt-in**——實作（或 derive）該 spec 才取得能力；泛型 bound 以它把關：

- **`Ord`**——一個與 `Eq` 一致的 **total** order,由**單一必需的 `less`**(`<`)定義、並要求 `Eq` 為 super-spec
  (`spec Ord: Eq`);`<=` `>` `>=` 與 sort 都由它配 `Eq` 導出,而 `min` / `max` / `clamp` 是建在 `Ord` bound 上的普通
  stdlib helper——**沒有三路 `Ordering`** 值,只有 `less` 與 `Eq`。`str` 依 **code point 字典序**排序(＝ byte 序,因其
  UTF-8 有效——非 locale collation,那是另一個 stdlib 功能);`float` 同時退出 `Ord` 與 `Hash`(理由見下)。
- **`Hash`**——`map` / `set` 的 key。方法是 `fn hash() -> uint`：`eq` 成立時，兩次 `hash()` 答出同一個
  `uint`，反方向不要求。`str` 不可變、是天然的 key。`float` 仍退出，見下。key 除了 `Hash` 還需要 `Eq`——
  `spec Hash` 不指名 super-spec，所以這一對是在 key 所在之處要求的（見 [集合](../code/collections.zh-TW.md)）。
  底下兩個相等的 `Point` 是同一個元素，所以程式印出 `2`。

```zerg
#[derive(Eq)]
struct Point {
 pub x: int
}

impl Hash for Point {
 fn hash() -> uint {
  return uint(this.x)
 }
}

fn main() {
 print set([Point(1), Point(1), Point(2)]).len()
}
```

- **`Iterator`** / **`Iterable`**——迭代協定（見下方 **迭代**）。
- **`Error`（`Err`）**——錯誤層：`message() -> str`、`unwrap() -> Err?`（底層 cause、無則 `nil`）、
  `code() -> byte?`（可選小碼）。
- **`Add` / `Sub` / `Mul` / `Div` / … 與 bitwise `BitAnd` / `BitOr` / `BitXor` / `Not` / `Shl` /
  `Shr`**——值運算子（`+ - * / %`、`& | ^ ~ << >>`、indexing…）：運算子多載，見下。`str` 實作 `Add`，所以 `+` 會
  **串接**成新字串（見 [Collection](../code/collections.zh-TW.md)）。每個 bitwise spec 要求一個以其小寫命名的方法：
  `fn bitand(o: This) -> This`，`bitor` 與 `bitxor` 同理；位移則以 `int` 接收距離：`fn shl(n: int) -> This` 與 `shr`。
  前綴的 `~` 是 `Not` 的 `fn bitnot() -> This`：和兄弟們一樣帶 `bit`，因為 `not` 是關鍵字。
- **`Into[T]`**——轉換 spec:型別宣告它能轉成什麼,泛型程式碼以它為 bound;轉換永遠**寫出來**、絕不由
  position 套用。它**不出貨任何內建 impl**——數字之間的轉換是 `T(x)`,轉成文字是 `str(x)`,而後者不需要 bound,
  因為 `display` 是語言給的**渲染**、不是型別去實作的 spec。那跟「每個型別都有答案」不是同一句話:**channel**、**函式值**
  與 **nil** 根本沒有渲染,而複合值與 `enum` 會結構化渲染（見
  [Format](../runtime/format.zh-TW.md)）。另見 [型別轉換](types.zh-TW.md#into--一個普通的轉換-spec)。
- **`New[A]`**——checked 建構式:`fn This.new(a: A) -> Result[This]`。實作它的型別可以由一個 `A` 建出:
  `T.new(a)` 回答結果,在自己的檔案之外 `T(a)` 則是 `T.new(a)!`;此時逐欄建構式被封在那個檔案裡。每個 scalar
  都有內建的 `new`,也就是加上 `guard` 的轉換(`int.new(s)` 就是 `guard { int(s) }`),程式不能再加一個
  (_E3170_)。見 [型別轉換](types.zh-TW.md#new--checked-建構式)。

**`Ref`——copy-by-ref（sealed）。** 與上面每個 spec 不同，實作它不加行為——它改變值的**表徵（representation）**。`Ref`
型別是 **reference-counted**：複製是對共享計數 ++、而非深拷貝，它的 `drop(this)` 在最後一個持有者的 scope 退出時
**跑一次**。編譯器提供計數與 by-ref 複製；只有 `drop` 的內容由使用者寫。`Ref` 是 **sealed** 的——唯二實作者是內建的
**`chan`**（其 `drop` 即 close）與 stdlib 的 **`Ref[T]`** 資源盒（見 [值與記憶體](memory.zh-TW.md)）。
一般程式碼**使用 `Ref[T]`、
絕不實作 `Ref`**——所以「這個值是否以 reference 共享？」始終有明確答案：只有 `chan` 與 `Ref[T]` 是。

**運算子 desugar 到 spec**，所以 user type 可以靠實作對應 spec 來多載值運算子——`==` / `!=` 已經走 `Eq` 的 `eq` /
`ne`，`<` 走 `Ord`，`& | ^ ~ << >>` 走 bitwise spec，所以下面的程式印出 `5`。
多載必須維持**慣常**語意（`+` 不是加法就是濫用，違背 `small and crisp`）。**邏輯運算子都是關鍵字**——`not`
（一元），以及**會短路的** `and` / `or`——只作用於 `bool`、回傳 `bool`（不吃 truthiness；要判斷就 `bool(x)`）：`and`
在左側為 `false` 時跳過右側、`or` 在左側為 `true` 時跳過右側；logical xor 就是 `a != b`（**沒有** `xor` 關鍵字——它
無法短路，是普通運算、不是關鍵字）。這些、以及 null-safety 運算子（`?`、`??`、`?.`、`!`），都是**固定構造——永不
可多載**；bitwise 符號（`& | ^ ~`，見 [整數運算](types.zh-TW.md)）永不與它們撞臉。

```zerg
struct Mask {
 pub bits: uint
}

impl BitOr for Mask {
 fn bitor(o: This) -> This {
  return Mask(this.bits | o.bits)
 }
}

impl Shl for Mask {
 fn shl(n: int) -> This {
  return Mask(this.bits << n)
 }
}

fn main() {
 print (Mask(1) << 2 | Mask(1)).bits
}
```

`float` 退出 `Ord` 與 `Hash`——`NaN` 破壞全序與 `equal ⇒ same hash`——所以 `float` 永遠不是排序集合的元素、也不是
key，而一個**含** `float` 的複合型別會透明地繼承這點：一個 **derive 出的 `Eq`** 用 `==` 比那個欄位，所以對
`NaN` **非自反**，該型別也**得不到** `Ord`/`Hash`。要讓這種型別當 key 或可排序，作者得**顯式實作**、並處理
`float` 的兩個陷阱：`Hash` 需要一個**自反**的 `eq` 並 canonicalize **`±0.0`**（相等、故兩次 `hash()` 必須答出
同一個 `uint`）；`Ord` 需要一個 **total order**（IEEE `totalOrder`，`NaN` 排到端點）。一個 stdlib 的
total-order／hashable `float` wrapper 延後。

**迭代。** 一個 **`Iterator[T]`** 有 `mut fn next() -> T?`——下一個元素,或在結束時回 `nil`。串流中途的失敗是被
**raise** 的,所以它絕不會被讀成結束、也絕不被靜默吞掉。這正是 channel 的 receive 已經做的切分
（[並行](../code/coroutine.zh-TW.md)）,也是實作者寫得出來的那一種:`StopIteration` 不可建構（_E4063_）。一個
**`Iterable[T]`** 有 `iter()`、產生一個全新的 `Iterator[T]`。元素型別由 **coherence** 釘死、而不是由某種成員種類:
一個型別至多宣告**一個** `Iterator[T]` impl,所以 `for x in X` 只有**一個**元素型別——它把 `x: T` 綁到每個元素、
在 `nil` 結束,而 raise 像任何 raise 一樣離開迴圈。**channel 就是一個 `Iterator[T]`**:`ch.next()` 就是 `<-ch`,
`for v in ch` 會 drain 它,在乾淨關閉時結束、並把 producer 的崩潰重新 raise。**`list` 是一個 `Iterable[T]`**:
`xs.iter()` 回答一個走訪它的全新迭代器,而寫在 list 上的 adapter 是問那個迭代器的,所以 `xs.map(f)` 就是
`xs.iter().map(f)`。

`Iterator` 從 `next` 提供它的 **lazy adapters**。`map`、`filter`、`take` 與 `zip` 各回傳一個**具體 adapter 型別**
——`map` 回傳身為 `Iterator[R]` 的 `Map[This, T, R]`,存著來源與 closure——所以整條鏈全程 **monomorphize**、不
box,在有人要元素之前什麼都不執行。`fold` 與 `count` 消耗一個迭代器,`collect` 則把剩下的收進一個 `list[T]`。下面
的程式手動驅動 `next()`、用 `for` 走一條 adapter 鏈、再 fold 一個:它印出 `1` 到 `3`,接著 `4` 與 `9`,最後
`14`。`for mut x in X` 把每個元素綁成就地的 `mut`——僅當 `X` 為 `mut`。

```zerg
struct Count {
    pub n: int
    pub max: int
}

impl Iterator[int] for Count {
    mut fn next() -> int? {
        return nil if this.n >= this.max

        this.n = this.n + 1
        return this.n
    }
}

fn main() {
    mut c := Count(0, 3)
    for {
        v := c.next() ?? break
        print v
    }
    for sq in Count(0, 3).map(fn(x: int) -> int { return x * x }).filter(fn(x: int) -> bool { return x > 1 }) {
        print sq
    }
    print [1, 2, 3].map(fn(x: int) -> int { return x * x }).fold(0, fn(a: int, b: int) -> int { return a + b })
}
```

> **[not yet]** `for … in` 走訪的其餘接收者上的 `iter()` 沒有建置:`map`、`str` 與 channel 回答 _E9107
> NotImplemented: the method `iter` on a chan[int] — `for v in x` walks this value directly, and that is the
> loop an iterator would be handed to_。`Iterable[T]` 沒有被宣告,所以程式不能為自己的型別實作它;實作
> `Iterator[T]` 的型別直接由 `for` 走訪。讀者遇到其他名字時的那個代碼是**接收者**的:一個沒有任何型別宣告過
> 的名字,是由接收者最後屬於哪個型別族的那個 fallback 回答的,而 `list`、`map`、`Err` 與載體各自都有一個。
> `E3131` 是**沒有**任何型別族的接收者的答案——一個 `int`、一個 `str`、一個 `struct`。
