# Zerg Collection

Zerg 的內建容器——**`list`**、**`map`**、**`set`**，外加定長的 **`[T; N]`** 陣列——每個角色只一個 canonical
型別，不弄變體動物園。它們就是普通的 **scope-owned 值**，建立在 [語言參考](../language.zh-TW.md) 之上。也有
[English](collections.md) 版本。

| 型別        | 角色                 | 元素／key 需求       | iteration 順序 | 狀態 |
| ----------- | -------------------- | -------------------- | -------------- | ---- |
| `list[T]`   | 一個**有序序列**     | 任意 `T`（無 bound） | 索引序         |      |
| `map[K, V]` | 一張**關聯**表       | `K: Eq + Hash`       | **插入**序     |      |
| `set[T]`    | 一個**唯一成員**集合 | `T: Eq + Hash`       | **插入**序     |      |
| `[T; N]`    | 一個**定長陣列**     | 任意 `T`（無 bound） | 索引序         |      |

上表的 `map` key 需求是預期的那一種；這個階段 key——以及 **set 的成員**，那是同一個問題——僅限 **`int`** 或 **`str`**
（見下方 [key](#keyeq-免費hash-顯式)）。

**set 沒有字面值**：`{1}` 沒辦法跟只有一個語句的 block 分辨，所以它經由**建構子**建出來——`set([1, 2])` 從一個 list，
以及寫在[有型別的位置](../core/types.zh-TW.md#有型別的位置typed-positions)的 `set()`，由那個型別說明它裝什麼
（`s: set[int] = set()`、`return set()`）。寫在沒有東西說明的地方，`set()` 是 _E4100_。
它就是一個沒有人寫值的 `map`：同樣的雜湊、同樣的插入序、同樣的值語意，而它印出來是 `{1, 2}`。

更豐富的形狀都是組合出來的，不是新的內建型別。`list[byte]` 是原始位元組序列（可索引、可含 NUL）；`str` 還是獨立的
immutable primitive（見下）。

## 是值，不是 reference

collection 是 **scope-owned 值**：**copy-by-value**（compiler 安全時 elide 或 move）、scope 一結束就釋放、**無
aliasing**——複製會讓持有者拿到**自己的**元素、並對它持有的任何 **reference-counted** 元素做 **retain**
（refcount-bump）：一個
`chan`、一個 `Ref[T]`、一個 `str`、或一個遞迴型別的裝箱 tail。這正是那條記憶體規則——值型別的部分被複製、
reference-counted 的部分被共享（見 [值與記憶體](../core/memory.zh-TW.md#複製語意-vs-參照語意)）。不會有「兩個名字共用一個
容器」這種事：要共享來讀就用不可變傳參，要共享來改就用 `mut &` param；經 channel 傳送的 collection 跟其他 payload
一樣，都是用複製的。

## 可變性——一個 per-binding 的 knob

可變性是普通的 **per-instance** 軸：**單一 knob** 同時解鎖「改內容」與「重指名字」——Rust `let mut` / Swift `var`
的模型，不是把「變數」和「元素」拆開。

- **`mut xs`**——可**改元素**（`xs[i] = v`）、**增長／縮短**（append、insert、remove），以及**重指**
  （`xs = other`）。改元素與增長都是 `mut this` method，就像 struct 的 mutator。
- **plain `xs`**——**完全凍結**：固定的是*內容*，但它的長度仍是 heap 上的 runtime 值。（你還是可以用 `:=`
  re-declare 這個名字——**新** binding、舊的被 `del`——絕對不是變更。）要一個在**編譯期**就固定、且 inline 排布的
  固定*大小*，改用 `[T; N]` 陣列（見下）。

所以同一種 `list` 型別，既是凍結序列（plain）也是可增長 vector（`mut`）；**只有 `mut` collection 能改它的元素**。

> **[not yet]** 上面點名的增長 method 裡只有 `append` 建置了：`insert` 與 `remove` 在 `list` 與 `map` 上都會被
> 指名拒絕，而且兩種容器各自回答自己的代碼——`list` 上是 _E9056 NotImplemented: the list method `insert` — this
> compiler has `len`, `append` and `get`_ 與 _NotImplemented: the list method `remove`_,`map` 上是
> _E9100 NotImplemented: the container method `insert`_ 與 _E9100 NotImplemented: the container method `remove`_。所以一個
> collection 只能從尾端增長、完全不能縮短。每個名字都是引用而非描述,因為每個容器的代碼都是靠一份名字清單
> 分成兩半——`E9056` 與 `E9100` 都一樣，一半是即將到來的形式、另一半是語言沒有的 method——而
> `make method-gaps` 會讀這些標記來把兩份清單都釘住：在這裡被承諾、在那裡卻缺席的 method 會被永久拒絕,
> 而在那裡列了、這裡卻沒承諾的，是編譯器單方面在承諾一個形式。

```text
xs := [1, 2, 3]            # 凍結：xs.append(4) 與 xs[0] = 9 都是錯誤
mut ys := [1, 2, 3]
ys.append(4)               # 增長 · ys[0] = 9  # 改 · ys = [2, 4]  # 重指
```

## key——`Eq` 免費、`Hash` 顯式

`list[T]` 接受**任意** `T`（只需每個值都有的結構操作）。`map` 的 key／`set` 的元素同時需要**相等性**與 **`Hash`**
——key 以 `==` 比較並雜湊。兩者都不是自動的：相等性經 **`derive(Eq)`**（或手寫 `impl Eq`）opt-in，而 **`Hash` 同樣
顯式**——型別經 `derive(Hash)` 或手寫取得——讓「什麼能當 key」是 opt-in、`safe by default` 的決定。作者要負起
compiler 無法檢查的契約：**equal ⇒ same hash**。因為 key 是用凍結快照 **copy-in** 進去的，所以就算是 `mut`
collection 也能拿來當 key。

**`struct`** 或 **`enum`** 透過它自己的 `Eq` 與 `Hash`(derive 或手寫)當 key:`eq` 判為相等的兩個 key 是同一個
entry。缺其一的是 _E4119 a map key of type P — a key is compared with `Eq` and found with `Hash`, and `P` has no
`Hash`_,程式以 `#[derive(Eq, Hash)]` 補上。

整數（`int`、`uint`、`byte`、`rune`）、`bool` 與 `str` 透過語言內建的 `Hash` 當 key，而 **tuple** 在每個部分都是 key
時也是：`{(1, "a"): 3}` 是 `map[(int, str), int]`，`set([(1, 2)])` 是 `set[(int, int)]`。裝著沒有 `Hash` 的部分的
tuple 會因為那個部分被拒絕，用的是那個部分自己的代碼。

> **狀態。** 預期規則的其餘部分——**任何 `Eq + Hash` 型別**皆可當 key——是 **[not yet]**:typedef 或容器是 _E9052
> NotImplemented: a map key of type … — it needs `Hash`, and this compiler has one for an integer, a `bool`, a `str`,
> a tuple of those and a declared struct or enum that implements it_。**`float`** key 是另一個答案,而且不是
> `[not yet]` 那一種:[Derive 與預設行為](../core/derive.zh-TW.md) 在任何 `float` 欄位上都拒絕 `Hash`,所以它沒有
> 退場的那一天——_E4079 a map key of type float — a key needs `Hash`, and a `float` has no equality a hash can agree
> with_。

## 存取——`[]` 斷言、`.get` 檢查

索引比照 `!` / `?` 的「強取 vs 檢查」：

- **`xs[i]` / `m[k]`**——元素**值**；碰到壞索引或缺 key 就 **abort**（`IndexError` / `KeyError`）。壞索引就是 **bug**，
  跟 overflow 一樣。
- **`xs.get(i)` / `m.get(k)`**——檢查路徑 → **`T?`** / **`V?`**，給那種你本來就預期可能不存在的情況用。
- **`x in xs` / `x in s` / `k in m`** → `bool`；在 `mut` collection 上 **`xs[i] = v`** 就地設定。list 是**掃描**、
  map 是**雜湊**——同一個問題、不同的代價——而被找的那個值會像進入任何其他
  [有型別的位置](../core/types.zh-TW.md#有型別的位置typed-positions)一樣去符合元素型別，所以 `72 in bytearray(…)` 是一個 byte。

> **list 是用元素自己的 `==` 掃的**，不論元素是什麼：宣告型別走它的 `Eq`，而容器、tuple 或陣列則
> [靠它的組成部分](#順序與相等性)——所以 `[3] in [[1, 2], [3]]` 是 `true`。被找的那個值站在每次比較的左邊，就像它
> 站在 `in` 的左邊一樣，而且掃到第一個相符就停。元素型別**沒有** `Eq` 是 _E3118_，那個缺口是程式自己用
> `#[derive(Eq)]` 補上的；無名元素若有這樣的部分，被拒絕的是那個部分（_E4020_）。
>
> **[not yet]** `map` 與 `set` 用的是雜湊，而這裡容器沒有 `Hash`：對一個 `map[list[int], V]` 做
> `k in m` 是 _E9052 NotImplemented: a map key of type list[int] — it needs `Hash`_，也就是那個 map 在被建出來
> 的地方本來就會遇到的拒絕。
>
> **這些訊息每一個都說 `in`，沒有一個說 `==`。** `in` 問的規則**就是**相等性規則——所以代碼跟 `a == b` 共用而不是
> 各生一份——但一支寫著 `x in xs` 的程式裡沒有 `==`，訊息引用一個不在檔案裡的運算子，只會讓讀者回去翻自己的檔案找
> 它。解法也隨位置不同：比較一個值的地方可以先 unwrap，而在 `in` 這裡，元素型別不對的那個東西是**集合**。
>
> 語言**根本沒給相等性**的元素是第三個答案,而且是永久的,也是 `==` 自己的答案:一個 **channel** 或一個**函式
> 值**是身分——_E4034 a chan[int] is an identity rather than a value, and the language gives it no
> equality_——而一個**載體**可能什麼都沒裝著可比,_E4038_。`in` 是用 `==` 比較它的元素的,所以 `==` 沒有意思
> 的地方 `in` 就沒有意思,而讀者被告知的就是他們把那個比較寫出來時會遇到的同一個代碼。

```text
first := xs[0]                 # 空的話 abort
name  := m.get(id) ?? "anon"   # 檢查後給預設
```

`get` 在兩者上都已建置。`xs.get(i)` 在 `i` 指得到元素時回答那個元素、指不到時回答空值（負的 `i` 也是），
`m.get(k)` 回答那個值或空值——所以上面那行 `m.get(id) ?? "anon"` 不需要先寫 `k in m` 就能讀一個 map，而且
兩種形式都不會 abort。拿回來的是一份**副本**，程式持有的每個 optional 都是如此。`set` 沒有 `get`：`has`
就是能問它的全部。

### 迴圈證明的檢查

每個 `xs[i]` 都會檢查索引，而在計數迴圈裡，這個檢查可能只是把迴圈條件再說一次。能證明是這樣的地方，編譯器
就把它省略；答案、以及 `IndexError` 在哪一次迭代被丟出，都不會改變。沒有關掉檢查的開關。

這個證明需要以下全部成立：

- 迴圈是 `for i in <literal>..hi`——不含上界的 range，起點是整數 literal，所以 `i` 絕不為負；
- 讀取是 `xs[i]`，`i` 是該迴圈自己的變數，而且是讀不是寫；
- `xs` 是**不可變**的 list——by-value 參數或沒有 `mut` 的 binding——並在迴圈之前就已綁定。迴圈執行中它的
  長度不會改變，因為 list 是值，沒有其他持有者能改變這一個的大小。

當 `hi` 就是 `xs.len()` 本身時，讀取完全不檢查。其他這樣的 list 則在迴圈之前檢查**一次**：長度至少是 `hi`
就執行一份沒有檢查的迴圈；不是的話就執行原本每個檢查都在的迴圈，並在一貫的地方丟出。所以 dot product 不做
逐元素檢查：

```zerg
fn dot(xs: list[int], ys: list[int]) -> int {
    mut s := 0
    for i in 0..xs.len() {
        s = s + xs[i] * ys[i]
    }
    return s
}
```

本體裡還有迴圈的迴圈不會被複製，所以它對第二個 list 的讀取保留檢查。其他情況也都保留：含上界或沒有上界的 range、
`mut` list、`xs[i + 1]`、起點不是 literal。算術不省略：`+`、`-`、`*` 仍會丟出 `OverflowError`。`make elide`
守住這兩半。

## 切片——唯讀子區間

一個**子區間**——`xs.slice(a, b)`，即 `[a, b)` 的元素——是一個普通的**唯讀 `list[T]` 值**、不是 borrow：它絕不寫回
母體，所以**沒有 aliasing**、也不需要 borrow checker，並遵守與任何 collection 相同的 copy-by-value 模型。

切片是一份**快照**：取切片會把 `[a, b)` 的元素複製進一個全新的 buffer，每個元素都照複製它時的方式複製（見 Values &
Memory），所以成本是 O(b − a)。它絕不共用母體的 storage。指向那份 storage 的窗格會讓整個母體在任何一個切片還活著時
都跟著存活，這是讀程式的人看不見的 leak；所以長 list 的短切片只持有自己的元素。複製整個 list（`ys = xs`）才是
copy-on-write 的情況；切片不是。

於是讀取大區域的程式碼**以 offset 讀取**，而不是取切片：lexer 保留來源與一個索引，用 `xs[i]` 掃描（O(1)），交給
helper 的是 list 與一對邊界而不是 `xs[lo..hi]`——傳遞 list 本身是一次 copy-on-write 共享——只在保留一個 token 時才
實體化成 `str`。

**開放結尾**的切片一路取到尾端：`xs[2..]` 就是 `xs[2..xs.len()]`,和其他切片一樣是一個全新的 list,而
`xs[xs.len()..]` 是空的那一個。整個 list 的切片是 `xs[..]`,它是 `xs[0..]` 的**語法糖**，也是 `zerg fmt` 寫出的拼法
（`F412`）;`zerg desugar` 把它寫回長的形式（`D106`）。

> **[not yet]** 尚未建置的是 **method** 那個拼法：`xs.slice(a, b)` 是 _E9056 NotImplemented: the list method
> `slice`_。**`x[a..b]`** slice-index 語法糖
> 已建置且正確——`xs[1..3]` 產出一個全新的兩元素 `list`、`xs[0..=2]` 產出三元素的，各自都是獨立的值——所以在
> method 落地前，子區間就用中括號那個形式寫。上面那個唯讀快照規則是兩者共同的語意。
>
> 沒有**下**界的切片根本不是一種形式：`GRAMMAR#range-expr` 的下界是**必要的**，所以 `xs[..2]` 不是一個等著被建
> 的形式——它是 _E2071 a range with no lower bound — write `xs[0..n]`_（兩側都沒有邊界的 `xs[..]` 是上面的
> 整段切片語法糖，不是這個形式），它同時指出 list
> **pattern** `[a, ..rest]` 是這個編譯器也沒有的另一種形式。
>
> **[not yet]** 增長方法要的是一個**位置**，而 **map index** 正是一個這個編譯器取不到位址的位置：
> `m["a"].append(3)` 是 _E9049 NotImplemented: `append` MUTATES its list, and `a map index` is a value
> rather than a place_。list index 本來就是位置——`xs[0].append(3)` 會就地修改——而這裡沒有任何東西讓 map 的
> 元素有所不同。**slice**、**呼叫結果**與**字面量**則不在等任何東西，因為子範圍是唯讀值，而寫下來的值根本
> 沒有儲存空間：_E4081 `append` MUTATES its list, and `a slice` is a value rather than a place — bind it to
> a name first_。賦值對它的目標問同一個問題：`m["a"].n = 2` 與 `xs[0..1] = [3]` 是 _E3012 cannot store
> through a map index_ 與 _… a slice_——改成設定整個元素（`m["a"] = v`）。

map 用字面量建、不是呼叫它的型別：後綴的 `[ … ]` 是索引，所以 GRAMMAR 不推導對 `map[str, int]` 的呼叫，而
`map[str, int](…)` 是 _E2094 `map[…](…)` is not a constructor — … an empty map is the literal `{:}`_,型別取自它
綁定的對象。

## 順序與相等性

`list` 依索引序走訪；`map`／`set` 依**插入序**——有決定性、不會有 hash 亂序的驚嚇。走訪時**以值讀取每個元素**（可
elide 成唯讀 by-ref）；要就地改就綁 `mut x`（一個 by-ref，要求 collection 是 `mut`）。同一個型別的兩個 collection
用 `==` / `!=` 比較：`list` **依序**比，`map`／`set` **與順序無關**（插入序決定 iteration，永遠不會決定相等）。
每個元素用它自己的 `==` 比，所以 collection 恰在它裝的東西能比時能比：`N` 沒有 `Eq` 的 `list[N]` 是
_E4020 `==` on a list[N], which compares its N: a N has no `Eq`_。兩邊是同一個型別，而 literal 由它自己的元素定型——
對 `list[byte]` 寫 `bs == [1, 2]` 是 `E3046`，`xs == []` 是 `E3034`。

```text
for x in xs { total = total + x }         # 讀取
for mut x in ys { x = x * 2 }             # 就地改
```

## 迭代與變動

在 `for … in xs` 內，`xs` 對**結構性變更凍結**——在迴圈裡 append、insert、remove、grow/shrink、或 rebind 它都是
**compile error**——所以 iterator **永遠不會失效**（無 dangling cursor、無 runtime fail-fast 檢查）。這是一條
**local** 規則——迴圈知道自己走訪的是哪個 collection——所以**不需要 borrow checker，runtime 也零成本**。就地改
某個 **元素**（`for mut x`）還是可以：它不會移動 cursor。

`for mut x in ys` 在 `list` 或陣列上把 `x` 綁到這一輪**元素的槽位**：每一個編輯——賦值、經由 `x` 寫入欄位或索引、
`mut this` 方法、`mut &` 引數——都在發生當下落進 `ys`，所以以 `continue`、`break`、`return`、`?` 或 abort 離開這一輪，
這一輪已改的都保留。它是一次經由 `ys` 的寫入，所以 `ys` 必須是這個 scope 可寫的（_E3006_）；而上面的凍結就是讓槽位
不動的東西——所以 `ys` 必須是以名字、欄位與字面索引拼出的 place，和凍結的拼法一樣（呼叫結果或計算出的索引是
_E3164_）。map、set、`str`、range 與 channel 沒有可綁定的槽位（_E3163_）。value semantics 跨越複製也成立：body 寫了
`zs = ys` 之後再改 `x`，只改到 `ys`。

這道凍結除了裸名之外也看得見**路徑**,而說「這兩個是同一個 collection」的依據,是它們**被寫成同一個樣子**:
`for x in p.xs { p.xs.append(v) }` 與 `for x in xs[0] { xs[0].append(v) }` 都是 `E3089`。那是把本地規則往外多讀一
步,而不是別名分析 —— 值語意讓後者沒有必要:一條寫出來的路徑指名一個位置。索引只有在它是**整數字面值**時才算進拼
法裡:`xs[i]` 會跟另一個 `i` 已經前進過的 `xs[i]` 比對成相等,而拿那個去拒絕,就變成一條關於拼法、而不是關於位置的
規則。

**把被走訪的 collection 交給一個 `mut &` 參數也會被拒絕**,而那是唯一一種離開迴圈本體的寫法:`mut &` 就是呼叫端自
己那塊儲存的一個可寫名字,所以 `for x in xs { grow(xs, x) }` 不管 `grow` 拿它做什麼,都是一次結構性改動。這條規則
仍然是本地的 —— 它拒絕的是那次**借用**、在呼叫處,而不是去讀被呼叫者。

**裝著被走訪 collection 的東西,跟它一起凍結。** 在 `for x in p.xs` 裡,對 `p` 的一次寫入可以不必寫出 `p.xs` 就把它
長大或換掉,所以那次寫入在它被寫下的地方就是 `E3089` —— 對 holder 取 `mut &`(`grow(p, x)`)、在它身上呼叫 `mut fn`
(`p.grow(x)`)、rebind 它(`p = Box([x, x])`),或是 holder 自己就是 collection 時對它呼叫會變動的 method
(`for x in xs[0] { xs.append([x]) }`)。**裝著**同樣是從拼法讀出來的:被寫的位置,就是被走訪的路徑在某個 `.` 或索引
處截短、而且在同一個綁定裡。所以 `p` 與 `p.inner` 都裝著 `p.inner.xs`,`p` 不裝著 `pq.xs`,而迴圈本體自己宣告的
`p` 是另一個 `p`。讀 `p`、呼叫它的非 `mut` method、以值傳遞它、借出一個兄弟欄位(`bump(p.n)`)、指派一個元素
(`p.xs[0] = 9`)都不是結構性改動,可以編譯。上面的索引規則在這裡同樣成立:`for x in ps[0].xs` 裡的
`grow(ps[i], x)` 可以編譯,而迴圈走的仍是迴圈開始時的那個 list。

想就地轉換的話，用一個內部走訪受控的 `mut` method（`xs.retain(pred)`），或是重建（`xs = xs.filter(pred)`——迴圈後
rebind）。想邊讀 `xs` 邊累積，就 append 到**另一個** collection。

> **[not yet]** 這兩個替代方案都不存在：`xs.retain(pred)` 是 _E9056 NotImplemented: the list method `retain`_,
> `xs.filter(pred)` 是 _NotImplemented: the list method `filter`_，所以一次轉換今天得寫成一個 append 進第二個
> `list` 的 `for`，再在迴圈之後 rebind。

## 定長陣列——`[T; N]`

**`[T; N]`** 是一個**定長陣列**——N 個 `T` 值 **inline** 排布（在 stack 上、或嵌在它所屬的值裡），**無 heap、無
`Ref`**。它的長度 **N 是型別的一部分**、在**編譯期**固定，所以 `[int; 3]` 與 `[int; 4]` 是**不同型別**、兩者間無
隱式轉換。這正是 `list` 做不到的一件事：`list[T]` 是 heap-backed、長度是 runtime 值，而陣列的大小靜態已知、儲存
inline——這也是為什麼對得上 C 的 `T[N]` 欄位（見 [FFI](../runtime/ffi.zh-TW.md)）、以及「layout 要緊時該拿」的是陣列而非
`list`。

N 是一個**編譯期常數**——整數 literal、top-level 或**型別 `const`**（見 [型別常數](../core/specs.zh-TW.md)），
或由它們經算術／位元運算子組合、被 compiler 摺疊（`[int; ROWS * COLS]`）。它絕不是 runtime 值、也絕不是**函式
呼叫**：Zerg 不做一般的編譯期求值，所以 `[int; f(x)]`
是錯誤。

```text
xs: [int; 4] = [1, 2, 3, 4]     # 一個 list literal，由目標型別定型為陣列——長度須為 4
buf := [0; 256]                 # 裸 := ——這是 256 個的 list[int]，不是陣列 [int; 256]
row := [b'\0'; WIDTH]           # WIDTH 是 top-level const——在裸 := 下也是 list
```

陣列是個普通的**值**：copy-by-value 複製全部 N 個元素（bump 所含的任何 `Ref`）、scope 結束釋放、絕不 alias——就是
容器的值模型。其餘一切都從 `list` 已述的規則掉出來：

- **建構**——list literal `[a, b, …]` 是 **context-typed**：預設 `list[T]`，當目標是 `[T; N]` 時才是陣列（長度在
  編譯期查——_E3139 a [int; 3] slot takes 3 element(s) and this literal has 2_）。**fill 形式 `[v; N]`** 做出
  **N 份 `v`**——用來建大集合而不必逐一列出；沒有隱式 zero-fill。在裸 `:=` 下 fill 形式建的是一個 **`list[T]`**，
  不是陣列型別 `[T; N]`。

  每個元素各是一個有型別的位置，所以未定型別的元素會採用它：`xs: [float; 2] = [1, 2]` 存的是 `1.0` 與
  `2.0`。context-typed 的是 **literal**，從來不是 list：list binding、呼叫的結果，以及 arm 為 literal 的
  `match` 或 `if`，都是 `list[T]` 值——arm 不是該 slot 的位置——所以沒有一個放得進陣列 slot
  （_E3033 cannot bind list[int] to a [int; 3] binding_）。

  這個 **count 就是陣列長度那個編譯期常數**——一個 literal、一個初始式摺得出來的名字（module-level 或 local），
  或它們之間的算術：`[0; 256]`、`[0; ROWS * COLS]` 與 `[b'\0'; WIDTH]` 是同一個形式。摺不出來的 count（runtime
  才讀到的值、函式呼叫）是**在 fill 這一行**報錯，而不是在它所指名的 binding 上，因為要編譯期值的是 fill 這一
  行；負數也一樣，因為 count 是「要複製幾份」。

  `v`只求值**一次**，再複製 N 份——這正是「N 份 v 的複本」的意思：元素運算式帶有副作用或可觀察成本的 fill 只會
  跑一次，不是 N 次。第一份之後的每一份都是真正的複本，所以 `str` 或 `list` 的 fill 得到 N 個各自獨立的元素，
  而不是 N 個共用同一份的槽。

- **存取**——`a[i]` by value、bounds-check → `IndexError`，而落在 `[0, N)` 之外的**常數** index 在**編譯期**就被
  抓出（_E3140 `5` is outside [int; 3]_）；`a.get(i) -> T?` 是 checked 路徑。`mut a` 可原地改元素（`a[i] = v`），
  但**永遠不能 grow/shrink**——大小在型別裡（_E3141 an array answers `len`_）；plain `a` 則凍結。

  > **[not yet]** `get` 尚未建置——_E9112 NotImplemented: the array method `get`_——下面的 `slice` 也是。讀一個元素
  > 用 `a[i]`，它的邊界在 runtime 查。

- **長度**——`a.len()` 就是 N，本身是編譯期常數。
- **寫進簽章**——函式透過**值泛型**對長度泛化,`fn sum[N: int](xs: [int; N])`,`N` 由引數推出、呼叫端從不寫它。
  在 body 裡 `N` 就是長度，可以當值，也可以當型別的長度（`ys: [int; N]`）;每個相異長度各是一份特化。

- **指名的長度**——`[T; N]` 裡的 `N` 是一個 **const-expr**,所以它可以是一個名字:`const W: int = 4`,然後
  `[byte; W]`;也可以是這種名字上的算術。它在**整個程式**的範圍內、在任何兩個型別被比較之前就解析掉,這正是
  `[byte; W]` 與 `[byte; 4]` 是**同一個型別**而不是兩個的原因——長度是型別的一部分,而兩個型別相遇的時機,遠早於
  任何有常數表的東西跑起來。**宣告順序無所謂**:那張表是一個 fixpoint,所以 `const B = A * 2` 可以寫在
  `const A = 2` 上面。

  一個名字可以是什麼,恰好就是這次 build **摺得出來**的東西:一個字面量,或者在摺得出來的名字上做算術。一個沒有
  被宣告的名字、以及一個值是 call 的常數,都是 _E3153 an array length names `…`, and no compile-time constant
  this build can FOLD answers to it_。

  > **[not yet]** 透過 **import** 取得的常數,是名字唯一答不出來的那種 const-expr——
  > _E9111 NotImplemented: an array length reached through an import_。長度是在合併後的程式上**按名字**解析的,
  > 所以兩個模組各自宣告 `WIDTH` 會變成同一個 key;要分得開靠的是 module identity,而這個編譯器替一次 call
  > 決定它、不替一個長度決定。

- **迭代／derive／slice**——它實作 `Iterator`／`Iterable`（`for x in a`，以及就地的
  `for mut x in a`），並**逐元素** derive：當元素型別 `T` 具備時，陣列才逐元素 derive `Eq`／`Ord`（以及建置後的
  `Hash`／`Encode`）——兩個同型別陣列於是逐元素比較（與雜湊）。**沒有**任何一律 auto-derive 的 `Object`；相等性只來自
  元素上的 `derive(Eq)`。`a.slice(p, q)` 意圖產出**唯讀 `list[T]`** view——從陣列橋回 list 家族的 COW 通道——但
  `slice` 這個 **method** 是 **[not yet]**——_E9112 NotImplemented: the array method `slice`_（見 [切片](#切片唯讀子區間)）。

  > **[not yet]** **下標**那個寫法未建置的理由是它自己的,而且那是一個關於語言、而非關於這個編譯器的問題:
  > `a[1..3]` 是 _E9117 NotImplemented: a slice of [int; 4] — an array's length is part of its type, so what
  > a slice of one would BE is not yet specified_。一個 `list` 用一個全新的 `list[T]` 回答 range 下標;一個
  > array 的答案會是一個依賴邊界的型別,而還沒有任何地方說過那是什麼型別。先複製進 `list` 再切。

## 字串與位元組

`str` 是**獨立的 immutable primitive**、不是 collection——它以 `rune` 走訪、且**不可索引**。透過
**`bytearray(s)`**（原始位元組、可含 NUL）或 **`runearray(s)`**（code point）橋接。兩者指的是 list 而不是新型別:
**`bytearray` 就是 `list[byte]`**、**`runearray` 就是 `list[rune]`**——處處可與展開寫法互換,**不是** strong
typedef（`type X = Y`,見[型別](../core/types.zh-TW.md)）。這個集合**封閉**於這兩個。反方向:建字串的方式是先
收集進 `list`，再用
**`str(...)`** 轉，
它會**驗證** `str` 的 invariant（從 bytes 來的要是 valid UTF-8、無 embedded NUL）、違反就 **raise**——不信任的輸入就用
`guard { str(bytes) }` 降級成 `Result[str]`（沿用錯誤模型的 checked 路徑，不另設 constructor）。編輯文字永遠會產生
一個**新的** `str`。

`str` 實作 **`Ord`**、**`Hash`**、**`Add`**——收錄在 [Spec 與 Generics](../core/specs.zh-TW.md)（內建 spec）：依 code point
字典序排序、（因為不可變）是天然的 `map`/`set` key、且 `a + b` **串接**成新 `str`。在迴圈裡建字串就用前述
list-collect，別用重複的 `+`（那樣每一步都會複製整個累積字串）。`float` 既不實作 `Ord` 也不實作 `Hash`，所以永遠
不會是排序集合的元素，也永遠不會是 key。（把非文字值渲染成文字——`int` 變 `"42"`、`f"…"` 內插——是
**[Formatting & Text](../runtime/format.zh-TW.md)**，建立在 `display` 上。）

## 待決

上文每一個標了 **[not yet]** 的東西，都與它指名的那個特性一起待決。只有一種形狀是別處都沒有載明的:一個**有序
變體**——以 `Ord`（而非 `Hash`）為 key 的排序 `map`／`set`——如果需求確實成立的話。
