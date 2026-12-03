# Zerg 控制流與模式比對（Control Flow & Pattern Matching）

三個控制構造——`if` / `for` statement 與 `match` expression——以及它們解構的 pattern。屬於
[語言參考](../language.zh-TW.md) 的一部分。亦有 [English](control-flow.md) 版本。

## 控制流（Control flow）

全部控制流就三個構造，依「產出什麼」區分：**`match`** 是產出一個**值**的 **expression**（模式比對）；**`for`** 是為
副作用而跑的 **statement**；**`if`** 則**兩者皆是**——既是 statement，也（在帶強制結尾 `else` 時）是 expression。**區塊**
（block）本身就是一個 expression，其值是**最後一個 statement 的值**，所以以 expression 收尾的分支會把該值帶出來。

**區塊自己就到得了值的位置**：`x := { y := 1  y + 1 }`、當作引數的區塊、`return` 之後的區塊。它的值是最後一個
statement 的值——expression statement 交出它的 expression，其他任何 statement、以及空區塊，都交出 `nil`。lexer 插入的
`;` 只**分隔** statement，並不像某些語言的結尾 `;` 那樣把值丟掉。決定一個 `{` 開的是區塊還是 **map literal** 的是那個
`:`（見[型別](../core/types.zh-TW.md)與 `GRAMMAR#map-lit`），這也正是空 map 寫成 `{:}`、而沒有 `:` 的大括號永遠是區塊
的理由。

在**一個 statement 的開頭**，同樣的大括號是一個區塊 **statement**、其值被丟棄；而在 `if` / `for` / `with` / `match`
的 head 開頭以 `{` 起始的運算式必須加括號（`E2047`）。

**`if`**——作為 **statement** 時，`if cond { … }`（可接 `else` / `else if`）為副作用而跑、不產出值；條件是 `bool`
而且**沒有 truthiness**,所以放一個 optional 進去會得到 _E3052 the condition of an `if` … must be bool, and this one
is int? — bind it with `if v := x { … }`, which also hands over what it holds_。帶**強制結尾 `else`** 時它反而是
**expression**（`if-expr`，一個 `primary`）：它產出**被選中分支
的區塊值**，且**每個分支必須產出相同型別**（`x := if hot { warm() } else { cool() }`）。在 statement 位置以 statement
形式為準，所以到達 `:=`、`return`、或引數的是那個值形式。**綁定形式** `if x := expr { … }`(if-let)只在 `expr`
**存在**時跑區塊——一個持有值的 optional、一個收到值的 `<-ch`(一個 `Left`)——並把**解包後的值**綁成 `x`、**僅在
then 區塊內**:`x` 不在 `else` 的作用域、也不在 `if` 之後。它是「值存在」測試的單臂 `match` 語法糖(`if v := <-ch
{ use(v) }` 只在 `Left` 時觸發),並在 **`if` 能出現的任何位置**都可用——作為 statement、作為運算式(帶尾隨 `else`)、
以及作為被回傳的 if 運算式(`return if x := opt { use(x) } else { fallback }`)。它也載得住 non-POD 的
`str?`——解包後的 `str` 僅綁在 then 區塊內。

**每個分支必須產出相同型別**,而兩個構造用同一句話說它——_E3020 an `if` expression answers ONE type, and its
branches give int and float_,與 `match` 的 `E3021` 並排。`nil` 分支是例外,而它其實不算例外:它沒有型別可以不一致,所以
`x: int? = if c { 1 } else { nil }` 是一個 carrier,一邊拿值、一邊拿缺席。其他每個分支都自帶型別,literal 也不
例外——一個分支不是它兄弟的 typed position,就像一個 match arm 不是下一個 arm 的一樣。空的 `[]` 或 `{:}`
沒有型別可帶,所以當分支或 arm 時它是 _E3034 this expression gives the empty list `[]`, which has no type of
its own_(或 _the empty map `{:}`_)——先把它綁到一個寫了型別的名字,再產出那個名字。

那個 `nil` 分支降階成**缺席**:填入 carrier 的動作被分配到各個分支上,每一種拼法各自進入 carrier,所以 `c` 為假時
`x: int? = if c { 1 } else { nil }` 是空的——`x ?? 99` 回答 `99`。過去它把整個三元式當成單一個 present payload 包
起來,`nil` 於是變成 present carrier 裡的一個零,缺席就這樣不見了、而且任何階段都沒有回報;鏡像的寫法(`nil` 在
**then** 分支)則是直接被拒絕——一種拼法會抱怨,另一種靜默答錯。

`if` 外面沒有 `T?` 位置時,`nil` 分支只有在另一個分支本身就是 optional 時才是那份缺席:
`y := if c { pick() } else { nil }` 是一個 `T?`。在其他任何型別旁邊(`Result[T]` 也一樣),它沒有型別可當,所以
`y := if c { 3 } else { nil }` 是 _E3020 … its branches give int and nil_,`match` 的 `nil` arm 也同樣是 _E3021_。

---

綁定形式在**運算式位置**也已建置:`return if x := opt { use(x) } else { fallback }` 在 `opt` 存在時產出
`use(x)`、否則產出 `fallback`;`x` 只在 then 分支裡有效,一型規則是 `if` 的那一條(_E3020_)。它就是它讀起來的那個
`match`——對 `T?`(接收 `<-ch` 也是一個)是 `nil` 之後的一個裸名字,對 `Result[T]` 是 `_` 之前的 `Left(v)`——而
回答 `nil` 的分支填入 carrier 的方式和一般 `if` 相同:`o` 缺席時 `x: int? = if v := o { v } else { nil }` 是空的。
**`else if` 串**跨兩種開頭都成立:`x := if a { 1 } else if v := o { v } else { 3 }`。

**多個語句**的分支已建置:它就是 `{ … }` 本來就是的那個區塊運算式,所以它的值是最後一個語句的值、它的區域變數
隨它結束,而且只有被取用的那一支會執行。

> **[not yet]** 分支也帶著區塊的限制:值的型別編譯器叫不出名字的分支是 _E9069 NotImplemented: … whose value
> has no type this compiler can name — give the block's last expression a call, a literal or a typed binding_。

**`for`**——唯一的迴圈關鍵字、三種形式：**`for { … }`** 無窮（用 `break` / `return` 離開）、
**`for x in it { … }`** 走訪 `it: Iterable`，每一輪以 **copy** 綁定 `x`（**`for mut x`** 就地綁定，僅當 `it` 為
`mut`；迭代協定——`StopIteration` 乾淨結束、其他 error re-raise——見 [迭代](../core/specs.zh-TW.md)）、以及 **`for cond { … }`**
即 **while** 形式——當 `cond`（一個 `bool`）成立時反覆執行。**沒有 `while` 關鍵字**（裸 `for cond` 就是 while 迴圈）、
也**沒有 C 式三段 `for`**。無窮形式、while 形式、以及 `for x in it` 走訪一個 **range**、一個 **`list`**、一個
**`map`**（綁每個 **key**）都可用。走訪一個 **`str`** 會綁每個 **`rune`**——是 code point 而不是 byte;
要走 byte 就用 `bytearray(s)`。**開放** range 會無止盡地往上數:`for i in n..` 靠 `break`、`return` 或
raise 離開，而跨過最大 `int` 的那一步會 raise `OverflowError`。**`for mut x`** 在 `list` 或陣列上把每個元素
**就地**綁定（[集合](collections.zh-TW.md#迭代與變動)）。用
**`v in range`** 測試成員關係（`x in 0..n` → `bool`）可用，而有號整數的 range 也是一個**值**——可以綁定、傳遞、
回傳，並像寫在原地的那個一樣被走訪與測試。

`float`、`uint` 或 `str` 的 range 也是值：可以綁定、傳遞、回傳與測試，而 `1..2.5` 是 float 的 range。它不能被
走訪，因為只有整數有下一個成員：對它寫 `for x in r` 是 _E3075 … range[str] is not iterable — a range is walked
by counting, and str has no next member_。

range 的上界從來不是 `nil`:`1..nil` 與 `1..=nil` 不論寫在哪裡都是 _E3136 `nil` is not an
upper bound_——開放 range 寫成 `1..`,`..` 後面什麼都沒有，而 `..=` 一定要有界限。

成員關係用 C 自己的運算子比較純量的上下界，用位元組比較 `str` 的上下界，所以 `"c" in "a".."z"` 是 true，
`"Z" in "a".."z"` 是 false。

> **[not yet]** 上下界是聚合型別的 range 是 _E9062 NotImplemented: `in` over a range of P — a range's members
> are found by comparing its bounds, and P is not a type this compiler compares that way_，不論寫在原地或當成
> 值：它的順序是它的 `Ord`，那是上下界測試不會做的呼叫。一個根本不是 set 的 set——`3 in 5`——讀起來一樣、答案
> 卻不一樣：它是 `E3119`，而且沒有任何東西在等著它。

**`break` / `continue`** 作用於**最內層的 `for`**；**沒有 label**（要跳出外層就把內層抽成函式再 `return`）。語法糖
**`break if cond`** / **`continue if cond`** 完全等於 `if cond { break }` / `if cond { continue }`。同一個
後綴 `if` 也載得住 `return` 與 `raise`：

```text
for {
    line := <-input ?? break       # 收到 channel 關閉為止
    continue if line == ""         # 跳過空行
    break if line == "quit"        # 遇到 sentinel 就停

    handle(line)
}
```

**`return`**帶同一個後綴 `if`：**`return expr if cond`** 是 `if cond { return expr }` 的語法糖（**`return if cond`**
則是不帶值的提早退出）——條件為**假**時控制**落穿**（fall through）繼續往下（`return MAX if v > MAX`）。留意消歧義：
條件後接一個**區塊**的前導 `if` 反而是**被 return 出去的 if-expression**（`return if c { a } else { b }` 產出一個值）；
conditional-return 的 `if` 取的是**裸條件、沒有區塊**。

`for` 是 statement——不產出值；要組結果就鏈一個 iterator adapter（`map` / `filter` / `fold`）或 append 進另一個
collection（[Collections](collections.zh-TW.md)），不要 break-with-value。

> **[not yet]** iterator adapter 尚未建置：`xs.map(f)` 是 _E9056 NotImplemented: the list method `map` — this
> compiler has `len` and `append`_,同一句話也回答 _NotImplemented: the list method `filter`_ 與
> _NotImplemented: the list method `fold`_。所以這個階段要把結果帶出迴圈，唯一的辦法是 append 進另一個
> collection。三個名字各自寫出來而不是用一個 `…` 帶過,因為 `E9056` 是靠一份名字清單分家的,而
> `make method-gaps` 會讀這些標記來把它釘住。

## 模式比對（Pattern matching）

`match` 是一個 **expression**：它用 **arm**（`pattern => result`，arm 分隔符 `=>` 刻意與引入函式回傳型別的 `->`
區分）逐一試一個值，跑第一個命中的、產出它的 result。arm 的 body 是一個**運算式**（`GRAMMAR#match-arm`），而區塊
**就是**運算式——所以 `pattern => { … }` 可以裝好幾個 statement 並且照樣產出值，它的值就是該區塊最後一個 statement
的值。arm 的整個 body **不能**是一個 statement,因為那樣 arm 就沒有東西可以產出了:`1 => print "one"` 是
_E2073 `print` is a statement, and an expression is wanted here_(arm 裡的 `return` 也是同一則),
而一次 reassignment 或一次 send 是 _E2092_,訊息會指名它遇到的是哪一種。加上大括號,arm 就有了一個會產出值的區塊。
每個 arm 產出**相同型別**(_E3021 a `match` answers ONE type, and its arms give … and …_),所以 `match` 是個值,可
用於 `:=`、`return`、或引數——產出 `nil` 的 arm 讀來就是普通 statement。覆蓋是**必需**的——漏掉某個 case 的
`match` 是 _E4019 non-exhaustive match: missing variant …_（所以**新增一個 dependent 的 `match` 未處理的
`enum` variant 會讓建置失敗**，在編譯期抓到、而非默默放過）。帶 guard 或 range 的 arm（見下）**不**計入覆蓋——編譯器
無法證明 guard 成立——所以該 case 仍需要一個**無 guard** 的 arm 或結尾的 **`_`**。既然每個值都已被靜態覆蓋，
沒有 `match` 會在執行期失敗，也沒有一個會 raise `MatchError` 這個種類（[錯誤](errors.zh-TW.md)）；
而**多餘**的 arm（已被前面 arm 覆蓋者）是 warning。

> 一個已被前面 arm 覆蓋的 arm 會被報出來，而兩半分別由兩個工具報。**catch-all** 後面再接任何 arm 是編譯錯誤
> ——_E4032 this catch-all arm makes the following arms unreachable_——因為 binding 或 `_` 吞下每一個值，後面
> 的必然是死的。**重複**的 pattern，也就是同一個 literal 或同一個 variant 寫了兩次，是 `zerg lint` 的 _L108_：
> 那是值得指名、但不值得為它擋下整個 build 的錯誤。**帶 guard** 的 arm 什麼都不覆蓋，兩條規則都不算它，因為
> guard 可能不成立。反方向的覆蓋，也就是沒有任何 arm 處理的 case，是有檢查的，而且是 error。

一個 **pattern** 是下列之一：**帶 payload 綁定的 variant**（`Left(v)`）——以 **copy** 綁定，一如 `?`/`return`、來源
永不失效；**literal**（`0`、`"y"`、`true`、或負數 literal）——以值比對；**nested** pattern（`Left(Some(v))`）；
或**萬用 `_`**，比對任何值、不綁定。這些連同下面的 **product pattern**、一個 **list pattern**
（`[a, b]`、`[a, ..]`、`[a, .., z]`）、以及一個 **range** arm（`1..=2 =>`，以 containment 比對）都會觸發。
list 先以**長度**比對——指名每個元素的 pattern 用 `==`，帶 `..` 的用 `>=`——而 `..` 的位置決定其餘：在它之前的
元素在自己的索引上，在它之後的則是距**尾端**那麼遠。**具名**的 rest（`[h, ..t]`）把 pattern 沒指名的元素依序綁成
一個與 subject 同型別的新 list——跟每個綁定一樣是 copy——並在 arm 結束時交還。只有 `[..]` 是 catch-all。一個 **or-pattern**（`A | B =>`，
以及綁定形式 `A(x) | B(x) =>`）也會觸發：它的降階是兩側條件的 **or**，而讓它成為一種形式的規則是**兩側綁同樣的
名字**——arm 的 body 只有一個，所以只有一側供應的名字是一個「有時候才在」的名字（_E4088_）。有綁定時，那個名字
讀的是**當時匹配的那一側**；而只要有一側涵蓋一切，整個就涵蓋一切：`_ | A` 就是多寫了幾個字的 `_`。

**`str` literal** 的 arm 比的是**文字**,走的是 expression 的 `==` 所用的同一個 `strcmp`。它曾被降階成**指標**
比較,所以 `match s { "y" => 1  _ => -1 }` 在 `s == "y"` 時回答 `-1`——而且無聲,因為結尾的 `_` 吸收掉每一次落空,
且兩個相等的 literal 不保證共用儲存。

variant 的 **payload** 每個位置都收一個 pattern（GRAMMAR#variant-pat）：`Node(Leaf(a), _)`、`Circle(0)`、
`Click(P{x: 0, y})`。payload 在 tag 之後測試，所以一個位置的測試讀的是 tag 剛指名的那個 variant；payload 裡的
**名字**照原樣綁住欄位——`T?` 欄位就綁成 `T?`。constructor pattern 不論放在哪裡，都拿它所在位置的型別來檢查
（_E4018_、_E4065_、_E4074_）。**exhaustiveness 不看 payload 裡面**：只有當每個 payload 位置都比對一切時，arm
才算涵蓋它的 variant，所以 `Circle(0)` 與 `Circle(r)` 一起涵蓋 `Circle` 只靠後者；若要靠幾個巢狀 arm 合起來
涵蓋一個 variant，就用 `_` 寫明。

```text
msg := match ev {
    Event.Click(p)  => render(p)
    Event.Scroll(d) => scroll(d)
    _               => nil
}
```

`match` 的 **pattern** 永不窺看 existential 的真實型別——spec 當型別用是單向抹除、無 downcast——它只解構 variant、比對
值，如此而已；它對 existential 唯一允許的，是布林的 **`is`** 測試（見 [Spec 與 Generics](../core/specs.zh-TW.md)），用作**條件**、絕不作為交回
具體值的綁定。一個 **product pattern** 能**依欄位**解構一個 `struct`（`Div{q, r}`）、或**依位置**解構一個 tuple（`(a, b)`），每一
部分以 copy 綁定；它在 `match` arm 與普通的 `:=` 綁定（`(q, r) := divmod(x, y)`，也就是多重回傳被消費的方式）都可用；
**tuple pattern 在 `match` arm 裡已經建好了**,而且會巢狀:元素本身就是 pattern,所以 `((a, b), c)` 與
`((1, b), c)` 都是 arm,而元素全部都是綁定的 pattern 就是一個 **catch-all**——不必寫 `_`。它的元數是型別的事實,
也照事實檢查——_E4082 a tuple pattern names 3 element(s) and a (int, int) has 2_、
_E4083 a tuple pattern matches a tuple_。**struct pattern 在那裡也建好了**,而「指名欄位」正是它比位置式的
形狀多問三個問題的原因:它指名的型別必須就是那個值的型別——那個名字是**斷言**而不是引用,所以在一個 `P` 上寫
`Q{x}` 是 _E4085_——它指名的每個欄位都必須存在（_E4086_）,而沒有 `..` 時它要指名**全部**（_E4087_,並說出少了
哪一個）。最後那一條正是 opt-in 的用意:struct 新增一個欄位時,先前寫下的 pattern 應該被指名破壞。**在 `:=`
綁定位置**,同一個形狀就是同樣這三件事:[`GRAMMAR#struct-pat`](../../GRAMMAR) 只導出一條產生式、擺在兩個位置,
所以在一個 `P` 上寫 `Q{x} := p` 拿到的就是 arm 拿到的那個 _E4085_——**target** 是什麼、它和 pattern 差在哪,見
[Pattern](patterns.zh-TW.md)。**guard 條件**可用:一個 arm 可在 pattern 之後帶一個
**`if expr`**（`Left(v) if v > 0`），它也必須成立該 arm 才觸發；guard 看得到 pattern 的**綁定**，而在 `A | B if c`
上（待 or-pattern 落地——見上）涵蓋**整個 or-pattern**。帶 guard 的 arm **不**計入 exhaustiveness，所以帶 guard 的
case 仍需要一個無 guard 的 arm 或 `_`。一個 **range arm**（`200..300 =>`、`400..=499 =>`、`500.. =>`）是 match 專屬的
語法糖，等同 `_ if _ in <range>`——它以**range 包含關係**比對（不是值相等）、**不綁定**任何值、同樣不計入覆蓋（要綁值
就寫 `x if x in <range>`）。它的 **bound 是編譯期常數**:一個 literal，或一個常數的**名字**
（[`GRAMMAR#range-bound`](../../GRAMMAR)），也就是任何初始式編譯器折得動的 `:=` 或 `const` 綁定——所以 `LO..HI`
與 `MID..=HI` 讀起來就是它們指的那些數字，而由其他常數搭出來的 bound（`const MID := LO + 50`）與直接寫死的一樣好。
一個**不是**常數的名字——執行期才讀到的值、`mut` 綁定——會報在要它的那個 arm 上，而不是報在該綁定自己那行；而
**呼叫**根本不是 bound，因為該產生式導不出呼叫，所以 `f()..300` 由 parser 擋下。
