# Zerg 值與記憶體（Values & Memory）

一個值如何被擁有、複製與釋放——scope ownership、copy-by-value、`mut`、`del` / `defer`,以及逃出 scope 的
`Ref[T]`。屬於 [語言參考](../language.zh-TW.md) 的一部分。亦有 [English](memory.md) 版本。

無 garbage collector、無 pointer 語法。每個值都是 **scope-owned**（離開 scope 即釋放），且預設以**值傳遞**。
copy-by-value 是語意；編譯器會在安全時省略複製：

**指派會把舊的值還回去。** 寫過一個 binding 或一個欄位，會釋放它原本持有的東西，而新值在釋放**之前**就先被
建好——`s = s + x` 與 `xs = [xs[0], xs[2]]` 都會讀到它們正要取代的東西，所以順序是規則的一部分、不是最佳化。
`for … in` 會複製它所走訪的集合，並在每一條離開路徑上釋放那份複本，`break` 與 abort 都算。

`make mem-check` 逐一量這些：同一支程式跑 5 輪與 200 輪，存活的配置數必須相等，所以每輪留下的值會顯示為一個
會成長的差值。

- **單一執行流程**——immutable 的值可隱形地改以 by-ref 傳遞；mutable 的則 fallback 為複製。
- **跨 coroutine**——一律複製：無共享可變狀態、無 data race；要把修改反映回去是呼叫端的責任（例如透過 channel）。
- **取值 / 回傳**——unwrap（`?`、`!`）、`match`、`return` 都是複製出來；來源永不失效。move 只是來源之後死掉時的
  隱形最佳化。

**spec 定型的位置會配置**,而且它是第一個會配置的 wrap。其他每一個都是免費的:`x: int? = 5` 在值旁邊放一個 tag,
而 `Left(v)` 與 `Right(e)` 選一個 `Either` 的邊——每一個都是一個帶著 tag 的複合字面量,哪裡都沒有配置。spec 定型的位置沒有地方放一個它不知道大小的值,所以
`sk: Sink = Stderr()` 會建一個**計數 cell**——`[ header | 見證表 | payload ]`——而那個位置交出去的是指向它的指標。

那個 cell 是一個**值**,不是一個 handle。給它第二個名字就是第二個 cell:複製會透過表跑 payload 自己的 copy,所以
`b := a` 之後透過 `b` 的改寫不會動到 `a`(`spec_box_is_a_value`)。共享是寫出來的、不是推出來的——那是 `Ref[T]` 的
工作。而 cell 會在擁有它的作用域結束時被還回去,和 `list` 或 `str` 一樣:傳值的參數會釋放呼叫方拷貝進來的那份,
`list[Sink]` 則連同 buffer 釋放每一個元素。

遞迴與自我參照型別不需要 pointer——直接宣告欄位(例如 `Node?`,或 `enum Expr { Num(int); Add(Expr, Expr) }`),
編譯器把那個自我參照的槽**自動裝箱在一個 refcounted cell 之後**。因此遞迴值的複製是**按參照**(refcount 共享),不是
深拷貝:複製只令該 cell 的計數遞增、而非複製整條鏈,鏈則在最後持有者的 scope 結束時釋放。

釋放是精確的。cell 的 drop 就是那個 enum 自己的 drop,binding 在宣告處登記它,而指派會在**具現化新值之後**才把舊值
還回去。以計數 allocator 實測:200 輪各建一條 2000 節點的 `enum L { Nil; Cons(int, L) }` 再丟掉,結束時存活的配置數
與 5 輪完全相同(`make mem-check`)。

> **[implementation-defined]** **一個值能被釋放到多深。** 釋放不在 C stack 上遞迴:編譯器產生的每一次釋放,都把它
> 還回去的東西照遞迴拆解會用的順序排空,不論那個值多深或多寬。複製一個很深的值、對它做衍生的 `==` 或 `Hash`,
> 以及印出它,也都不會遞迴。複製是共享:`list` 或 `map` 的 buffer 是 copy-on-write,自動裝箱的 cell 以 refcount
> 共享。衍生的 `==` 或 `Hash`,以及 `print`、f-string 的洞、`str()` 與 `.debug()`,都用自己的 stack 走訪一個
> 會觸及自身的型別。仍在 C stack 上遞迴的,是順著值遞迴的程式碼:手寫的 `eq`、`hash`,或其他在一個部分上呼叫
> 自己的 method 或函式,以及衍生的 `Ord`、`Encode` 或 `Decode` 寫出的本體。它們都受 stack 限制,碰到界限是一次
> 一般的 `StackOverflowError`([錯誤處理](../code/errors.zh-TW.md))。
>
> 釋放只剩一個界限,因為**使用者寫的 `drop` 動作**是唯一跑 Zerg 程式碼、也唯一可能 abort 的 drop,所以只有它
> 會巢狀:在它裡面做的釋放會在它的下一行之前完成。**一條這種動作的鏈**——payload 裡握著下一個同類 `Ref` 的
> `Ref(x, f)`——會讓每一節的動作都跑在前一節的動作裡面,深度由 stack 決定。碰到它是一次一般的 abort
> `StackOverflowError`,在放不下的那一節裡 raise,包住放掉那條鏈之 scope 的 `guard` 接得住它
> ([錯誤處理](../code/errors.zh-TW.md))。它仍是一次完整的拆解:溢位的 unwind 所釋放的 `Ref`、`list`、`map` 或
> channel 會先排進佇列、不在原地 drop,它們的 drop 在 unwind 落地時才跑——落在接住它的 `guard` 上、在看到
> `guard` 的值之前,或在沒有任何東西接住時,於 `StackOverflowError` 那一行印出之後、行程以狀態 1 結束之前——所以
> 不論鏈只經過 `Ref` 還是經過容器,都沒有任何一節的儲存空間洩漏。每一節的 `drop` 動作都恰好開始一次:溢位在
> 入口擋下的那一節在 unwind 落地時開始,已經開始後才被中斷的那一節則像任何被 abort 的程式碼一樣被放棄(它的 `defer`
> 仍會跑),不會再開始一次。這個順序看得見:unwind 排進佇列的 `drop` 動作與
> 元素的 drop,會在它還要跑的每一個 `defer` 之後才跑,不與它們交錯。這些動作跑的時候溢位仍在 unwind、用的是它
> 較小的保留空間,所以在其中再溢位一次是具名的 fault,而不是 `guard` 接得住的 abort
> ([錯誤處理](../code/errors.zh-TW.md))。鏈的深度仍由 stack 決定,所以深到那個程度的資源,該用一個依位置索引的
> `Ref` 的 `list`,而不是一條鏈。
>
> **[implementation-defined]** 一個值**怎麼**被拆掉是這個實作的事、不是語言的事:顯式的 worklist 是一種做法,遞迴
> free 是另一種,而程式除了「第二種在多深的時候把 stack 用完」之外分辨不出它們。規範釘住的是 drop 的順序、那個界限
> 與那個診斷,那才是讀者要寫出待在界限內的結構所需要的。

---

**一個 `struct` 的佈局就是它的宣告。** 欄位照**宣告序**排、值 **inline** 嵌在它的擁有者裡（除了上述遞迴 auto-boxing
之外沒有間接），而且編譯器**絕不重排**——所以一個 Zerg `struct` _就是_ 一個 C `struct`、field-for-field、自然對齊
配標準 padding。這是 transpile 到 C 掉出來的，也正是為什麼 struct **預設就 FFI-ready**（見 [FFI](../runtime/ffi.zh-TW.md)）：
沒有另一套「最佳化」佈局可以 opt-out，所以 Zerg 不需要 `repr(C)` 標記。（sum type 的 payload 同樣 inline；只有它
discriminant 的確切 C 編碼是一個 deferred 的 FFI 細節。）沒有更緊的控制：**packed** 與
**alignment** decorator 已被刪除，因為沒有程式以 byte 指名佈局，而 wire 格式是 `Encode` / `Decode` impl
（見 [Decorators](decorators.zh-TW.md)）。

mutability 屬於**實例（instance）**——也就是 binding——不是型別或任何欄位：`mut x := …` 讓整個建構出的實例
可變（每個欄位），`x := …` 則保持不可變；欄位只帶可見性（`pub` 或 private）。Zerg 沒有通用 reference；程式之間
只能透過以下方式共享儲存：

- **Mutable-ref 參數**（`mut &` 參數）——唯一「語意上真的 by-ref」：被呼叫端就地改呼叫端（`mut`）的變數。它受限於
  這次呼叫——值的位置（欄位、`return`、送 channel）都是**複製當下的值**，只能往下傳給另一個 `mut &` 參數，且不能跨
  `spawn`。**兩個 `mut &` 引數永不共享同一塊儲存**——這是被呼叫端倚賴的保證：靜態別名（`f(x, x)`）是
  **compile error**，而編譯器無法證明之處（`f(xs[i], xs[j])` 且 runtime `i == j`）該次呼叫會
  **abort**（`AliasError`）。檢查只插在「`mut &` 引數可能動態別名」的呼叫點。`mut fn` 的 receiver 也是該次呼叫的
  `mut &` 位置之一，所以 `p.take(p)` 是同一個編譯錯誤。
- **Channel**——在 coroutine 之間以 by ref 共享，僅用於通訊。

同一個 `list` 或陣列的兩個元素,靠索引區分。兩個整數字面值在編譯期就決定:`two(xs[0], xs[1])` 不加檢查就建得
起來,`two(xs[1], xs[1])` 則是 _E3025 `xs` is given to two `mut &` parameters of `two` in one call_。兩個各自是
字面值或**不可變**名字的索引,會在呼叫之前比較,相遇時以 `AliasError` abort。其他取自同一個變數的一對——可變的
索引、會呼叫東西的索引、一個 field 與它的 struct——仍是 `E3025`:檢查會把索引再求值一次,而一個會變的名字可能
給出不同的答案。

**求值順序是左到右。** 函式引數、運算子的運算元、以及 `list`／`map` literal 或 `set(...)` constructor 的元素都
**依原始碼順序**求值、deterministic——所以副作用（一個 `mut &` 引數、一次 abort）的次序可預測，不像 C 的引數
求值順序是 unspecified。

二元運算元、呼叫的引數、方法呼叫的 receiver 與引數、以及 struct 建構的欄位，凡順序可觀察處皆已**排序**：第一個
之後只要有任何運算元可能執行程式碼，整份清單就會依原始碼順序求值進 temporary。不可能執行程式碼的運算元——literal,
或單純的名稱讀取——留在原處，所以常見的 `f(g())` 與 `x + 1` 完全未變。**短路**運算子——`and`、`or`、`??`、`?.`,
以及 `?` unwrap——是更強意義的左到右：當左邊已決定結果時，右邊被**跳過**。

**enum variant 的 payload**(`E.V(f(1), g(2))`)以及透過**函式值**的呼叫,適用同一條規則 —— 它們是最後兩種把運算
元交給單一 C 構造、沿用 C 答案的形式,而 [`1g/evalorder`](../../examples/1g/evalorder) 就是釘住它們的案例。有兩個
位置**刻意不**排序,兩個編譯器皆然:內建的 intrinsic 與內建的錯誤建構式。它們都無法被「不知道自己是由哪個 C 編譯器
建出來」的程式分辨,而這條界線在兩邊畫在同一個位置,因為 `make oracle` 會比對它們。

把某個運算元讀**不只一次**的形式，適用同一條規則，只有觸發條件不同。`v in lo..hi` 就是那一個：成員測試是界限比較，
所以它在每個界都指名 `v`——而上面那種 run 之所以能豁免第一個運算元，是因為沒有東西排在它前面，這一個不能，因為 `v`
的第二次讀取排在兩個界之後。所以 subject 只被求值**一次**、在任一界之前，兩個界再依原始碼順序接在它後面：
`f() in 1..10` 剛好呼叫 `f()` 一次。

**Reference-counted 的值**是 scope-owning 的唯一例外：型別實作 **`Ref`** 的值——內建的 **`chan`**，或 stdlib 的
**`Ref[T]`** 盒——以 **reference** 共享、而非複製。runtime 計數持有者，在**最後**一個持有者的 scope 退出時釋放；
其餘一切純 scope-owned、無 GC/refcount。複製一個值時，會對它（遞迴）包含的每個 `Ref` 值做 refcount++、深拷貝其餘
部分；`Ref` 值永遠共享、絕不被複製。(作為**實作細節**,程式產生的 runtime `str` 值在內部同樣被 refcount、並於最後
使用處釋放——表面沒有改變。)

對**明確的** refcounted 值而言,**refcount 在構造上就是 cycle-complete**,所以不需要循環收集器、也不需要 weak
reference:`Ref[T]` 的 referent 在**盒子建構時就固定**(要指別處就建一個新的 `Ref`),而值 immutable-by-default、又是
bottom-up 建構,沒有辦法讓一個既存的 `Ref` 回頭指向後建的值——參照循環永遠形不成,所以「最後持有者釋放」永遠是完整
的。(唯一的退化個案——`chan` 把指向自己的 reference buffer 進自己——是 programmer error、不是被檢查的個案。)唯一的
例外是上面那個**自動裝箱的遞迴 cell**:因為 `mut` 遞迴欄位可被重新指派成一條 back-edge,循環*可以*在那裡形成——而且
這個階段**不被收集、會洩漏**(一個有界、已載明的 MVP 缺口,是直接允許自我參照型別的代價)。

## 複製語意 vs 參照語意

兩個名字是否共享儲存，由一條界線決定，畫在兩個互斥的類別之間：

- **值型別（value type）**——每個 scalar、一個 `struct`、一個 tuple，以及 heap 容器 `list` 與 `map`——都是
  **被複製**的。scalar、`struct`、tuple 以 inline 複製；`list` 或 `map` 則**逐元素**依同一條規則複製。所以
  值型別的兩個名字**永不 alias**：透過其一寫入，只改變那個持有者自己的 copy。
  `list` 或 `map` 的 buffer 以 **copy-on-write** 實現這個複製 —— 複製時共用它，元素則由**第一個寫入**的持有者複製出來。
  這是**實作細節**：沒有任何程式分辨得出來，因為複製發生在另一個持有者可能看見的任何寫入之前。它換到的是：把
  collection 傳給只讀它的函式、或交給一個 coroutine，成本是一次遞增而不是整個 buffer。
- **Reference-counted 值**——一個 `str`、一個 `chan`、一個 `Ref[T]`，以及**遞迴型別的自動裝箱子節點**——是
  **共享**的：複製會 retain 既有 cell（refcount++）而非複製它，最後持有者才釋放。所以透過**共享遞迴 tail 可達的
  一次變動，會經由該 tail 的每個持有者都看得見**。

carrier 擁有**它當下持有的那一側**,而它的 drop 與 copy 各自為每個擁有東西的側邊帶一條 arm:tag 說 Left 就走
Left 的、說 Right 就走 Right 的。optional 沒有 Right,只拿到 Left 那一條。`Result[T]` 的 Right 是一個 `Err`,那份
儲存屬於 runtime,所以兩條都不需要。

binding 因此可以像其他每一個擁有型別那樣登記 drop:`got := <-c` 在 scope 結束時釋放它的 payload;被當成引數傳遞、
被 return 出去、放在 struct 欄位或 `list[T?]` 元素裡的 carrier 也一樣;還有 `if v := <-c { … }` retain 進 binding
的那個值。以計數 allocator、200 輪對 5 輪實測(`make mem-check`)。

複製一個複合值時，逐欄位套用這條規則——它的值型別部分被複製，而它（遞迴）包含的任何 reference-counted 部分被
retain。因為 `str` immutable、`Ref[T]` 的 referent 在建構時固定，唯一能觀察到共享變動之處，就是一個 **`mut`
遞迴** binding 的自動裝箱 cell：

```text
mut a := [1, 2, 3]                # 值型別
b := a                            # 複製——b 是獨立的 list
a[0] = 9                          # a 是 [9, 2, 3]；b 仍是 [1, 2, 3]——無 alias

struct Node { value: int; next: Node? }
mut n := Node(value: 1, next: Node(value: 2, next: nil))
m := n                            # struct 被複製；它裝箱的 `next` tail 是 refcount-shared
n.next!.value = 99                # 觸及共享的 tail——m.next!.value 也讀到 99
```

### `mut` 是寫入權限，不是穩定性保證

沒有 `mut` 的 binding 不能被程式寫入，但這並不保證它的位元組不會從**外部**改變。heap 上的 list 或 map 沒有外部——
除了程式本身沒有人能寫它——所以兩者在那裡一致。`fs.map` 回答的 list 是檔案的 page，而別的程序可能寫入這個檔案：
它的不可變 binding 會讀到新的位元組，就像唯讀 fd 讀到別人改過的檔案。

- `b := a` 是**共用映射**的複製，所以也看得到這種改變。
- **slice**——`a[x..y]`，或整段的 `a[..]`——會複製位元組。它是快照，也是凍結位元組的唯一方法。
- 經 `mut` binding 的寫入**永遠不會回到檔案**：holder 先取得自己的私有映射，kernel 在每個 page 第一次被寫入時複製它。
- 會**驗證**所讀內容的轉換——`str(bytes)`——先複製再驗證複製品，因此之後的外部寫入無法讓已通過檢查的值失效。
- 持有期間被截短的檔案，會在第一次讀到新結尾之後時 raise `IOError`，`guard {}` 可以捕捉。

## 釋放順序（Drop order）

離開 scope 時，local 依**建構的逆序**釋放——最後建構的最先釋放——於是拆解鏡射建構。順序在
**聚合體內部**也被釘住：一個 `struct` 的欄位與一個 `enum` payload 的槽依**宣告的逆序**釋放。一個
`defer` 在 block 退出時、於**每一條**路徑上執行，**包含 abort-unwind 路徑**；一個 block 內多個 `defer` 以
**後登記先跑（LIFO）**執行，與同一逆序的 scope-owned 釋放及 `Ref` drop 交錯。

一個運算式已經建好、還沒綁到名字上的值，在那條路徑上也會被還回去——跨過後一個運算元而被持有的運算元、
literal 或建構式裡已經建好的部分。呼叫的**引數**也一樣：後面的引數 abort，或經由 `?`、或經由會
return、break、continue 的 `??` 離開時，已經求值的引數會被釋放，method 呼叫的 receiver、以及 `spawn` 或
`defer` 已經存下的引數也是。呼叫一旦進入，它們就屬於被呼叫端，由它的 frame 還回去。

**指派**也是一次釋放：寫過一個擁有東西的 binding 會釋放它原本持有的值，而新值一定在舊值被釋放**之前**就先建好
——`s = s + x` 要讀 `s` 才做得出自己的右手邊。

每一個擁有東西的型別都這麼做，而這個問題就是 `c_drop_fn` 回答的那一個,不是一份「哪些型別」的第二清單。
它從前只有遞迴 `enum` 與 carrier:指派覆蓋一個 `str`、`list`、`map`、tuple、struct 或**被持有的函式** binding
會**丟棄**舊值,寫過去一個**欄位**、以及 `for … in` 走訪一個 **map** 時複製出來的那份集合也一樣。六種形狀、
同一組配對裡缺的同一半,而 `make mem-check` 現在每一種都有案例——`assign_list_literal`、`assign_str`、
`assign_list_value`、`assign_field`、`assign_fn_value`、`forin_map_copy`。

**list literal** 曾有自己的一條路徑,而它輸了兩次:它先把目的地重新初始化、再把元素推進去,於是舊 buffer 被
丟棄,而且一個會讀到自己所取代之物的 literal 讀到的是被清空的 list——`xs = [xs[0], xs[2]]` 讓一支正確的程式
raise _IndexError: index out of range_。它現在建在目的地旁邊再搬進去,就是其他每個擁有型別走的那條
materialise-release-store。

**force-unwrap** 抄出來的那份 payload 也曾在那份清單上,而它量起來是乾淨的:迴圈裡 `p: str? = s` 之後 `q!`,
每輪不留下任何東西(`force_unwrap_copy`)。

> **tuple 在 scope 結束時**本來也在那份名單上,現在不在了。它曾經有 copy helper 而完全沒有 drop,所以
> `t := (1, s)` retain 了那個 `str`、卻沒有任何地方把它還回去;現在它的 `_copy` 旁邊有一份 `_drop`,而
> `make mem-check` 的 `tuple_heap` 會把它數出來。缺的那一半也正是 `(int, str)?` 根本編不起來的原因——
> carrier 是從 drop 那個問題決定要 emit 什麼,它的呼叫端卻是從 copy 那個問題決定要叫什麼名字,於是那個被兩
> 邊答得不一樣的型別,在 C 裡被叫了名字、卻沒有任何地方宣告過它。

**`spawn` 捕獲的值屬於那個 coroutine**,不屬於發起它的 scope:環境為每一個捕獲值取得自己的一份 reference,並把它
**交給** coroutine,由後者的 by-value 參數在函式體返回時還回去。那是每個捕獲值、在每一條退出路徑上各還一次,
包含 abort-unwind 那條。

**一個從來沒跑過的 coroutine 也會還**,而且還的是另一份清單。`main` 一 return 程式就結束,還排在隊上的東西就留在
原地——所以一個 scheduler 始終沒輪到的 `spawn`,沒有任何傳值參數可以把東西交還給它:那塊環境連同一份屬於它自己的
teardown 一起交給 runtime,而 scheduler 在每個 worker 都停下之後跑它一次。兩份 teardown 互斥:函式體的 `defer` 從
它的 trampoline 開始的那一瞬間就擁有那塊環境,而 runtime 在同一瞬間放掉它的指標,所以兩者恰好只有一個會跑。
`make mem-check` 的 `spawn_unstarted` 守著它。

一個**已經開始、而且停泊著**的 coroutine 不屬於這個情形,也不會被釋放:要把它的捕獲值還回去,就得展開一條語言明說
「就地放生」的 stack。

## `Ref[T]`——逃出自身 scope 的資源

`Ref[T]` 建好了。`Ref(x)` 配置那個 cell,`deref(r)` 把 payload 當成值讀回來,複製時 retain、最後一個持有者釋放——
與 `chan`、`str` 和遞迴型別被裝進去的是同一個計數 cell。釋放時跑的是 **payload 自己的**歸還:`Ref[str]` 會釋放它的
字串,`Ref[int]` 什麼都不欠。`Ref` 是 identity,沒有 `==`(`E4034`):請比較 `deref` 讀出的值。

**使用者所寫的 `drop`** 是第二個引數:`Ref(raw, close)`,也就是 [FFI](../runtime/ffi.zh-TW.md) 為 foreign
handle 寫的形式。它是 cell 在最後一個持有者放手時跑的東西,而且它**取代** payload 自己的歸還——盒子帶的是**一個**
drop 動作,而一次配對的 foreign free 正是那個東西。這個動作必須是**具名函式**:cell 只留一個指標,而一個被持有的
函式值旁邊還帶著環境,沒有地方放(_E4097_)。

多數清理只是記憶體，離開 scope 時就自動釋放。若一個**資源的釋放不屬於這種自動釋放**——foreign handle（見
[FFI](../runtime/ffi.zh-TW.md)）、任何必須**恰好關閉一次**者——且它必須**逃出開啟它的 scope**（被 return、存進欄位、送過
channel），就用 **`Ref[T]`** 持有：一個 reference-counted 的資源盒，攜帶該值與一個 `drop` 動作。因為它以 **by-ref** 複製，
每份 copy 都指向**同一個**資源，`drop` 在最後一個持有者的 scope 退出時（或明確 `del`）**跑一次**。這正是裸的
copy-by-value handle 給不了的保證——一個普通 handle 的兩份 copy 會各自試圖釋放那唯一的資源。**唯有資源逃出
scope 時**才用 `Ref[T]`；侷限在單一 scope 的資源要用 `defer`（見下）。

### `mut`管的是自有 field——handle 背後的狀態是 effect

`mut`（以及 `mut fn` 方法）追蹤的是值**自身擁有的 Zerg field** 的變動。`Ref[T]` _背後_ 的狀態——foreign
handle 的內部狀態：OS 檔案的 position、socket、資料庫 cursor——**不屬於 Zerg 值的 bytes**。它屬於那個資源，透過一個
by-ref 複製從不重製、且建構時即固定的 handle 取得。碰它是**未追蹤的 effect**（如同任何 I/O），**不是 mutation**
——因此推進它的方法**不需 `mut`**，其 receiver 可為 **immutable**：一個 immutable `File` 仍可 `read()` 並推進其
cursor，正如 C 的 `const FILE*` 仍可 `fread`。

這是個實際的**建模選擇**。想要你**擁有**的可變狀態 → 放 plain field，用 `mut` binding 上的 `mut fn` 去改
（受追蹤，並適用上述 no-aliasing 保證）；想要一個內部狀態由**外部端擁有**的資源 → 放 `Ref[T]` 之後——immutable
handle 搭配 effectful 方法，免 `mut`。分界問題與 `defer`-vs-`Ref[T]` 相同：**你改的是自己的 bytes，還是伸手去碰
handle 擁有的狀態？** Zerg 對自有 field **沒有 interior mutability**——那個維持 refcount cycle-free 的「預設
immutable、`Ref` 的 referent 建構時固定」，也讓 immutable binding 誠實地保持不可變。

## 重新宣告與遮蔽（Re-declaration & shadowing）

一個名字可以**重新宣告**——在同一個 block 或巢狀 block 皆可——新的 binding 在型別與可變性上都可與舊的不同。
重新宣告的語意是 **declare-del-declare**：先計算右側（因此它可讀到*舊*的 binding），接著把舊 binding `del` 掉
（見下），再把名字重新綁定。

```text
x := read()          # immutable
x := parse(x)        # 右側讀到舊 x；舊 x 被 del；名字重新綁到新值
mut x := x           # 再次遮蔽——這次可變，並以前一份 copy 為初值
```

`const` 不參與這件事：它在兩個方向上都是遮蔽免疫的（[`GRAMMAR`](../../GRAMMAR) 第 4 組），所以重新宣告既不能拿走
`const` 的名字，也不能對任何可見 binding 已持有的名字鑄造一個 `const`——同一個 block 也包括在內。

因為舊 binding 在右側算完的當下就死亡，`x := transform(x)` 不需複製——來源已被證明死亡，move 最佳化即生效、
直接重用舊的儲存。

## `del`——顯式提早釋放

`del name` 在 scope 結束前**撤銷該名字對其儲存的存取權**。釋放儲存只是一個*後果*：唯有被撤銷的正是**擁有權**
存取、且沒有其他 holder 時才發生；否則 `del` 只是提早結束「這個名字（或這次借用）」的存取，儲存仍歸 owner。

| `del` 的對象                   | 你擁有它嗎？ | 效果                                                               |
| ------------------------------ | ------------ | ------------------------------------------------------------------ |
| local、傳值參數、捕獲副本      | 是           | 最後存取 → **釋放儲存**                                            |
| `mut &` 參數（借呼叫端的變數） | 否           | 結束本次呼叫的借用 → **不釋放**；呼叫端保有                        |
| closure body 內的捕獲值        | 否           | 結束**本次 invocation** 的存取 → 不釋放；下次呼叫仍有              |
| channel、`Ref[T]`              | refcounted   | 撤銷名字**並**放掉這個 holder（refcount--）；最後一個跑 **`drop`** |

> **狀態。** 上表最後一列已建好。對 `Ref[T]` 做 `del r` 會在該敘述處放掉這個 holder,所以最後一個 holder 會在
> 那裡、在下一行之前跑 `drop`;`del ch` 放掉這個 binding 對 channel 的參照,最後一個 sender 的 `del` 會關閉
> stream。channel **參數**借用的是呼叫端的參照,所以對它做 `del` 只撤銷名字,不動呼叫端的計數。
>
> ---
>
> `del` 一個**擁有**的值——一個 local `struct`、`list`、或 `map`——會在該敘述處釋放其儲存。宣告處登記的那次
> release 在那裡付清並解除，所以 scope 退出、以及越過它的 abort，都不會再付第二次。**純量**的 `del` 不受影響：
> 沒有儲存要提早釋放，撤銷名字就是這個敘述對它的全部意義。

`del` 永不懸空：撤銷一個借用不可能釋放別的名字所擁有的儲存，而 Zerg 既有規則已擋掉「owner 在 borrower 仍存活時
就釋放」（`mut &` 參數受限於該次呼叫；逃逸的 closure 擁有捕獲的副本）。編譯器靜態就知道每個 `del` 是釋放還是純
撤銷——只有 `Ref` 值（channel 與 `Ref[T]`）帶 runtime refcount。

`del` 是**流程一致的**：一個名字只要在任一路徑上被 `del`，其後**每一條**路徑都視它為已死（不引入 runtime drop
flag）。因此在 `if` 某一分支裡 `del`，匯流之後該名字即不可再用，與其他分支對稱。

迴圈的**下一圈**也是之後的路徑。在迴圈 body 裡 `del` 一個宣告在迴圈之外的名字會被拒絕（_E3168_），除非緊接著是 `return`,或是一個跳出
「名字唯一在其之外的那個迴圈」的 `break`;迴圈自己的變數算在迴圈之內;而 `del` 一個 `for … in` 正在走訪的名字，即使如此也會被拒絕（_E3169_）：迴圈每一步、以及
離開時都會讀它的運算元。

**channel 也不例外。** `del ch` 放掉你的持有*並且*撤銷名字，所以 `ch` 之後就不能用了——後續的 `ch <- v` 或 `<-ch`
都是編譯錯誤（_`ch` is used after del_）。因此它**不是**用來通知「沒有更多值」的方法：要在保留 handle 的情況下結束
一條 stream，用 channel 專屬的敘述 **`close(ch)`**；要靠 scope 結束它，就讓該 binding 的 scope 離開去歸還它所持有
的東西。兩者都在 [Coroutines](../code/coroutine.zh-TW.md)。當你連**名字**也用完了，才用 `del ch`。

## `defer`——在 block 退出時清理

`defer expr` 安排 `expr` 在所在 **block** 退出時執行——**每一條**離開路徑都跑，**包含 abort unwind**。它是「綁在
scope 上的副作用」的 procedural 工具——放鎖、flush buffer、關閉 scope-local 資源——完全不需要型別：

```text
{
    lock.acquire()
    defer lock.release()     # 每一種離開都會跑——正常、提早 return、或 risky() 內部 abort
    risky()
}
```

三者共用一條軸——清理**何時**觸發：`del` **當下**撤銷一個名字；`defer` 在**本 block** 退出時觸發（順序見「釋放
順序」）；`Ref[T]` 的 drop 在**最後一個持有者**退出時觸發。分界只有一個問題——資源會不會逃出它的 scope？
**不會 → `defer`；會 → `Ref[T]`。**

一個 **`with` block** 把這種資源綁進一段語彙區間——而它是那個本來就會這麼做的裸 block 的**純語法** sugar:
`with acquire() as y { … }` 就是 `{ y := acquire(); … }`,而無名的 `with e { … }` 仍然會綁定,綁到一個只有編譯器
會寫的名字上,因為 `e; …` 會讓值死在該敘述而不是 `}`。它**不引入第四種機制**:跑釋放的是上面那條軸線,未變,
而那條軸線本來就涵蓋每一條離開路徑,包括 abort。

一個資源如果它的釋放是**某人必須記得呼叫的方法**,那它根本不是 `with` 的案例——它是一個 `defer`,寫出來,
寫在 `with` 剛剛打開的那個 block 裡。

`with` **已經實作**,而且就是上面那條展開式、沒有別的——它本身不帶任何 teardown。`examples/18_scoped.zg`
就是隨貨附上的示範。
