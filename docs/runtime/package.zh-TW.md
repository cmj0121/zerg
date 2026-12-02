# Zerg Module、Package 與 Program

Zerg 原始碼如何組織、建置與啟動。本文建立在 [語言參考](../language.zh-TW.md) 的可見性、記憶體、spec 與錯誤模型之上。
亦有 [English](package.md) 版本。

## 四層

原始碼分成四個巢狀的角色——從整個 program 一路往下到單一 file——各自只管一件事：

| 層          | 是什麼                            | 劃分的邊界                                 |
| ----------- | --------------------------------- | ------------------------------------------ |
| **program** | 以含 `main` 的 entry 檔為根的建置 | 一次執行——依賴圖的根                       |
| **package** | 一棵 module 樹                    | **散布 / 相依 / 版本** 與**對外 API** 單位 |
| **module**  | 一個持有 `mod.zg` 的目錄          | **編譯**與**循環**單位，以及**表面**       |
| **file**    | 一個 module 的來源檔              | **私有**與**命名空間**單位                 |

**檔案是私有與命名的單位**（#57）。`pub` 的意思是*這個檔案的 importer 可以指名它*，而 sibling 的名字只透過
`import` 抵達——沒有任何檔案會因為待在某個目錄裡就身處某個命名空間。**module** 畫的是另外三條邊界：它作為一個
整體被編譯、它的檔案可以**互相**指名（兩個 module 不行），而它匯出的東西就是它的 `mod.zg` re-export 的東西。

把封裝／命名（`file`、`module`）與散布／API（`package`）分開，正是讓 `pub` 有精確意義的原因。

> **[not yet]** **package 這一層在本工具鏈中不存在**。沒有 manifest、沒有版本宣告、沒有解析器、也沒有相依下載：
> 一次建置就是一個 entry 檔，加上它的 import 在磁碟上碰得到的那些 module。下文凡是提到 package 的部分——版本、
> package DAG、單一版本選擇、以位置定義的 package-public、以及倚賴圖無環的 orphan rule——描述的都是還沒有任何
> 實作的一層。`import "name"` 在磁碟上找不到對應物時是一個硬性的建置錯誤、不是靜默——_E5002 cannot resolve
> import `name` under any source root_——而且早在它被 lex 之前就報出來。
>
> **一個公開名字不是全程式唯一的。** 兩個 module 各自宣告 `pub fn helper` 是可以的,規格說它們是兩個不同的
> 名字——這一頁刻意拒絕全域註冊表,所以根本沒有一個「讓公開名字唯一」的單位。過去會撞的只有 C 符號,而修法是
> 停止扣住一個早就存在的 tag:兩個 module 各自宣告的**私有**名字一直是靠 module tag 分開的——它在「程式的
> module 名字排序後」的位置。用排序而不是首見順序,是因為那個名字每次跑都必須一樣。公開的現在拿到同一個 tag
> (`examples/1g/pubname`,#92)。

**做選擇的是帶限定的呼叫。** `a.helper()` 把 module 說了出來,所以讀可見性的那一列與發出的符號都是
**命名空間**的。過去每個呼叫點問的都是**呼叫端**的 module——那對私有名字是對的,裸呼叫一定指呼叫端自己那一個
——而那正是公開撞名分不開的原因。

同一個目錄下的兩份宣告是另一條規則：不論分成幾個檔案，它們是**同一個** module，沒有 module tag 能把它們分開。
兩個私有的由它們的**檔案**分開，見下文；兩個 `pub` 的是同一個公開名字提供了兩次，限定呼叫無從選擇，所以被拒絕——
_E4077 `a.zg` and `b.zg` both define `work`_。那個問題會**先**問。

> 今天沒有任何東西能從 C 指名一個 `pub` 符號,這正是這個 tag 現在可以自由套用的原因:[FFI](ffi.zh-TW.md) 把
> 整條 export 邊標為未建,`--emit lib` 只寫 object、不產生 header,也沒有任何東西回報 header 會帶哪些宣告。
> 等那條邊落地時,它會一併帶來那一頁已經保留的 **link-name 覆寫**,而那才是外部呼叫端需要的退出機制。

### Program 與 entry point

**program 是一次建置**，不是某種特殊的 package。你把 compiler 指向一個 **entry 檔**——`zerg build --emit bin entry.zg`——它就以
這個檔為根展開建置，沿著它的 import 走遍整張依賴 DAG。

- entry 檔名**不是保留字**；由建置指令指定。語言要求的是**內容**：entry 檔必須定義一個頂層 **`main`** entry
  function——它的形貌（輸入與結果）重用已定義的模型，就在下方。
- `main` 沒標 `pub`，所以永遠不可被 import——「program 不可被依賴」這個性質免費就有了，不需要特殊的 _binary package_
  種類。**每個 package 都是可被 import 的 library。**
- **多個執行檔**只是多個 entry 檔，各自有自己的 `main`，各自把 compiler 指過去建置。
- 讓 `main` 保持薄薄的接線層是**慣例**、不是規則——你想重用或測試的邏輯本來就必須放進可 import 的 package，這自然
  把 `main` 清空。

`main` 的形狀複用了既已定義的模型：

- **輸入。** 命令列參數——程式自己的介面——以**參數**進入。天生唯讀的 OS 環境事實（環境變數、時鐘、亂數）透過
  stdlib 取得、不進簽名；它們不是可變的全域狀態。
- **結果。** `main` 回傳 `Result[nil]`，所以退出複用錯誤模型：`Left` 以 `0` 退出，`Right(err)` 把 `err` 以
  `Kind: message` 印到 stderr 並以 `1` 退出，未被攔截的 **abort** 則 unwind main stack、在 stderr 留下自己的
  一行後同樣以 `1` 退出。退出能分辨的是成功與失敗——狀態 `0` 對上狀態 `1` 加一則訊息——僅止於此：從 `main`
  回傳的 `Right` 走的是 abort 所用的同一個 root handler，所以兩者是同一個狀態、同一行 stderr，`Kind:` 前綴也
  分不出它們（runtime fault 與被 force 的 `Err` 用同一個形狀回報，`raise "msg"` 則是一行裸訊息）。`?` 可以
  直接用在 `main` 裡。

### Program 生命週期與頂層初始化

`main` 的 body 是**整個 program 的根 scope**:它一回傳,底下所有 scope-owned 的東西就會被釋放,而且不再有任何
coroutine 被排程——park 住的不會被恢復,排隊中的不會被啟動。一條已經在別的 worker 上**跑著**的 coroutine 不會被停
下,因為沒有東西會搶佔它,所以行程活得比 `main` 久,久到那條 coroutine 自己 park 或 return 為止(沒有 join——要是某個
coroutine 必須先跑完,就用 channel 觀察到它完成、再讓 main 退;見
[Coroutines 與 Channels](../code/coroutine.zh-TW.md))。

`main` 之外只住著**不可變的頂層狀態**——常數、函式、型別與 spec——在 `main` 執行前備妥。

這句話講的是**什麼東西在哪裡跑**，所以它同時決定了一個 grammar 允許、而本節從來沒說過的形式：**寫在頂層的
statement**。`GRAMMAR#program` 推導得出它——`program ::= stmt-list` 就是 Zerg 的 **script mode**，而 grammar 正是
用 `nop` 程式為這個語言開場——所以它是合法語法，編譯器會把它整句讀完。但**編譯出來**的程式沒有任何一刻可以跑它：
執行從 `main` 開始，上面的一切都是在那之前備妥的狀態。因此它會被**具名拒絕、並帶位置**，而且是由 build 而不是由
parse 拒絕——跟一個沒有 `fn main` 的程式走同一條分界（[Conformance](../conformance.zh-TW.md)）——即 _E3087 `print`
opens a statement at the top level, and a compiled program has nowhere to run it_。`nop` 是唯一的例外，而且其實
不算例外：它什麼都不做、也不產出值，所以「什麼都不跑」就是跑完了它。

頂層常數以**依賴序**初始化——一個常數在任何讀它的常數之前就緒——即 reads-from 圖的拓撲序；它們之間要是形成循環，
就是 compile error。當該圖使兩個常數彼此無序（互不讀取）時，平手以**決定性**方式打破：先依**canonical module
名稱**、再依 module 內的**原始碼順序**。這整套排序成立——所以移動一行 import 不會重排任何東西，而
[`1g/initorder`](../../examples/1g/initorder) 正是那個把兩行 import 寫成反序來說明這件事的範例。

對**直接**的讀取而言,這兩件事都已經實作。初始化式指名一個宣告在它**後面**的常數時,拿到的是那個值、不是零
——`const A: int = B + 1` 寫在 `const B: int = 10` 上面,得到 `A == 11`——而循環是一個具名拒絕:
_E4068 these constants depend on each other and none can be given a value first_。

一個**穿過呼叫**的讀取跟其他讀取一樣是一條邊：`const A: str = mk()` 寫在 `const B: str = "x"` 上面、而
`mk()` 讀 `B`，`A` 會拿到 `B` 被宣告成的那個值。這曾是這條排序規則唯一的 silent-wrong——`A` 持有零值而且
沒有任何診斷——已由 #14 關閉。

一個 module 也可定義 **`init()`** 函式(**可多個**)——它一次性的 setup。每一個在它所屬的 module **第一次被 import
時恰好跑一次**,在 **`main` 的第一個敘述之前**。跨 module 是**相依序**(一個 module 的 imports 先備妥,然後才輪到它
自己);module 內是**宣告(FIFO)順序**。另一個 module 再 import 同一個,不會再跑。程式沒有 import 的 module 不會跑。
`init()` 承載多步或有副作用的啟動——開資源、註冊、seed——而不是把它藏進 constant 的 initializer,並備妥該 module 的
immutable 狀態。

**在被 import 時,不是首次使用時。** 第一次呼叫進 module 沒有一道 guard:建置解析到的 import 會在 `main` 之前備妥,
包含一個程式從未呼叫其名字的 module。建置沒有走到的 module 不會被備妥。把它做成惰性的,代價是每一個 module 的每一次
使用都要一道 guard,換回來的只有「某人 import 了卻沒有呼叫的 module」的啟動成本——而一次解析了那個 import 的建置,
在其他每一個意義上都已經付過了。在 import 時跑真正的代價,是啟動時的工作不能任意昂貴,而那件事的答案不是把 `init()`
延後,是在裡面少做一點。

仍**沒有可變全域**:共享的可變狀態以值傳遞或走 channel,絕不透過 module 層級的變數——頂層 binding 在 module 層級
`unsafe { … }` 分組外不得為 `mut`,而在分組**裡面**的那個是 **module-private** 的,永遠不是 `pub`(見可見性)。

若某個 `init()` **abort**,程式就結束。那次 abort 發生在主 stack 上、在 `main` 的 body 之前,所以沒有任何使用點可以
把它 `guard` 起來,也沒有後續的使用可以再度 abort:「恰好一次」自明地成立,因為沒有東西跑了兩次;而半初始化的 module
永遠搆不到,因為什麼都還搆不到。一個必須可回復地失敗的 module,應該從一個由程式呼叫的函式回傳 `Result`——那是既有的
錯誤模型,不是第二個。

### Package

**package** 是一棵 module 樹，也是**散布、相依與版本**的單位——你發佈、依賴、釘版本的那個東西。package 形成一張
**依賴 DAG**（directed acyclic graph，有向無環圖——相依永不繞回）：package 之間的循環會被拒絕。

一次建置在整張圖裡對每個 package **只選一個版本**——同一個 package 絕不會在一個 program 裡出現兩種版本——因此一個
package 的型別在全程式裡保有單一身分。

> 以上全部都到不了，而這不是第二個 `[not yet]`：帶著這份缺席的是「四層」底下那個標記。沒有 package，就沒有
> 版本、package 之間沒有圖，也沒有東西可選。

### Coherence 與 orphan rule

一個 `spec` 的實作是**全域唯一**的：整個 program 裡，任何一組 `(型別, spec)` 只有一個正規實作。這由 **orphan rule**
在地強制——一個實作必須住在**定義該型別的 package**、或**定義該 spec 的 package**。

這仍讓你能**替 import 進來的型別加上新行為**：定義你自己的 spec、為那個外來型別實作它——spec 是你擁有的，orphan
rule 就滿足了。給別人的型別加一項能力是**一等、日常的動作**，不是變通。這條規則唯一擋掉的組合是**外來型別 × 外來
spec**——替別人的型別實作別人的 spec、兩者你都不擁有；這種較罕見的情況，就用你自己擁有的 **newtype**（單欄位
struct：建構把它包起來，要拿回內裡走寫出來的 accessor——沒有東西會自己 cast）把型別包一層，在包裝上實作該 spec。

coherence **不需要全域註冊表**——orphan rule 加上**無環**的 package 圖就保證了它。要 author 一組 `(型別, spec)` 的
實作，一個 package 必須能同時指名兩者；而因為依賴圖是 DAG，兩個擁有者 package 中至多只有一個能依賴（因而指名）
另一個，任何第三方 package 也無法在不擁有其一的情況下同時指名兩者。所以該實作要是存在，就由構造保證唯一。單一版本
選擇正是讓「一型別、一實作」有明確定義的前提。

orphan rule 有被強制,而且是以 module、而不是以上文推理所依據的 package 為單位:第三個 module 寫 `impl Spec
for T`、spec 與型別都不擁有時,會被 _E2037 `impl Speak for Dog` is in neither's module — a spec and a type
belong to whoever declared them, and an impl belongs with one of the two_ 拒絕,且帶位置。同一次建置中兩個
`impl` 給同一型別同一個方法名也會被拒絕,那是壓平命名空間自己看得到的那件較窄的事。

### Module

**一個 module 就是一個目錄**；裡面的檔案是編譯它的切片。每個檔案各自是命名空間與私有單位（見四層）：一個檔案
import 兄弟檔案才拿得到它的 `pub` 名字，兄弟檔案的私有名字則完全拿不到（見可見性）。

import path 是一個**前綴**加一個**套件路徑**（`GRAMMAR#import-path`、
[`GRAMMAR#package-path`](../../GRAMMAR)）。套件路徑是由套件名組成的目錄路徑；
**前綴決定它在哪個根之下**展開，而**磁碟上有什麼，永遠不會改變它在哪個根之下**：

| 寫法                      | 根                                | 落在磁碟上                                     |
| ------------------------- | --------------------------------- | ---------------------------------------------- |
| `import "io"`             | 標準函式庫                        | `<stdlib>/io.zg` 或 `<stdlib>/io/`             |
| `import "net/http"`       | 標準函式庫                        | `<stdlib>/net/http.zg` 或 `<stdlib>/net/http/` |
| `import "./http"`         | 本專案，在 **entry 檔的目錄**之下 | `<entry>/http.zg` 或 `<entry>/http/`           |
| `import "github.com/a/b"` | 遠端套件                          | **[not yet]** —— 已保留，並具名拒收            |

三個根用同一條規則展開套件路徑，所以佈局規則只有一條、不是三條。分類器是**名字文法的推論**、不是它旁邊的另一條
規則：一個 [`GRAMMAR#package-name`](../../GRAMMAR) 是 `[a-z][a-z0-9_]*`，不能含 `.`，所以第一段含點的東西不可能是套件名，只能是 host。

**讀一個 import 就知道它指的是三者中的哪一個。** 新增、刪除或改名一個檔案，只能改變一個 import 是否**解析得到**
——永遠不會改變它指的是哪一類東西。這就是為什麼一個叫 `io.zg` 的檔案，再也搶不走旁邊每個檔案的標準函式庫 `io`。

有兩種形狀是不合法、而不是解析不到，兩者的拒收都是關於那個字串。`..` 或開頭的 `/` 是往專案外搆。同一個路徑的
第二種拼法——`.//x`、`x/`、`x/./y`——是被拒收而不是被正規化，因為把兩種拼法正規化成同一個 module，會讓 module
的身分變成算出來的而不是寫下來的；大寫落在 `package-name` 之外也是鄰近的理由，好讓會摺疊大小寫的檔案系統無法
決定一支程式建不建得起來。module 的最後一段會被綁成識別字，所以它不能是保留字。

一個名字同時解析到 `<name>.zg` 與 `<name>/` 時，**那裡沒有 module**：這一對是被拒收而不是被排序，因為任何靜默的
優先序都是讀者總有一天要問的問題。

`./` 的根是 entry 檔的目錄、而不是寫下 import 的那個檔案，所以一個 module 不管寫在哪裡都只有一種拼法——
`import "./zerg"` 從 entry 檔、從往下兩層的目錄，指的都是同一個 module。代價是搬遷：一棵帶著自己所 import 的
module 的樹，搬走時它自己的 import 需要改。

巢狀是**扁平的**：把一個目錄放在另一個底下，只是讓 import path 變長——**沒有階層式私有**，內層 module 對外層並無
特殊存取權。**module 之間的 import 循環會被拒絕**——一個在還走在下去的路上就又出現的 module，它的 `init()`
區塊與 module 常數沒有任何順序可以被備妥，而那個拒絕指名的是這個環、不是走到它的那段路。被兩個 module 各自
import 的同一個 module 也不是環——它只會被載入一次。

一個檔案 import **它自己所屬的 module** 根本不是環，而是它自己的一條拒絕：_E5015 `./greet` is the module this
file is already part of_。它有完全正常的順序；那個 import 只是沒有意義，因為一個檔案本來就屬於它的
module，要抵達兄弟檔案就 import 那個檔案。環所帶的那句建議——把相互遞迴的宣告放進同一個 module——正是寫下這個 import
的人已經做到的事。

所以相互遞迴的型別與函式住在**同一個 module**——而這不痛，因為 module 是檔案之間可以互相 import 的多檔案目錄：
一個 `ast` module 可以把 `Expr`、`Stmt` 分放在不同檔案、彼此 import 對方，編譯器 forward-declare、auto-boxing 讓遞迴有
有限 layout，與自我參照型別完全相同。當兩個分屬**不同關注點**的型別互相回指，這條禁令是個推力——用 **id 引用**打破
循環（通常是更好的設計），而不是把它們併一起（package 圖是 DAG 也是同一道理：互相依賴的 package 必須合為一個）。

無論佈局如何，唯一必須無環的是**頂層常數初始化**（見 Program 生命週期與頂層初始化）：那裡的循環沒有合法順序、是
compile error。一個型別指名另一個型別**從來不是**這種循環——只有初始器會遞迴地依賴自身值的常數才是。

與 entry 檔並列的檔案，抵達方式和其他每一個檔案一樣:`import "./beside"`,然後 `beside.helper()`。裸著指名
它是 _E3114_，它會說要拼成 `beside.helper`（沒有 import 時則是 _E4016 undefined function `helper`_）——
那不是 entry 開的例外,而是規則本身,因為 #57 之後沒有任何檔案會
因為待在某個目錄裡就身處某個命名空間。

**單一檔案就是一個 module**，凡是目錄能當 module 的位置它都能——`import "./sib"` 在旁邊有一個 `sib.zg` 時會
解析到那一個檔案與它的 `pub` 名字，而標準函式庫就是一個扁平目錄裡的這種 module。它從前是 import 路徑
第二種未載於文件的形狀、可以用裸名抵達、因而能夠遮蔽；改成要具名索取，才讓它變得平常。

### 可見性——如何把宣告公開

每個宣告都從 **module-private** 起步。`pub` 是唯一的可見性標記，而且只有一個意思——**露給這個 package 的其餘部分**
——它本身**永遠**到不了世界。所以有三個範圍、卻只有一個關鍵字：

- **module-private**（預設）——只在宣告它的**檔案**內可見（檔案是私有單位，見四層），以及它所屬 module 的測試：
  兄弟檔案和另一個 module 一樣碰不到它。
- **package-internal**——一個 `pub` 宣告；同 package 的其他 module 可指名它。
- **package-public**——不是標記、而是一個**位置**：一個 package 的對外 API，就等於它 **root module**（package
  module 樹的頂層目錄）的 `pub` 表面。宣告唯有出現在那裡，才能被依賴者看到。

要把內層型別露給依賴者，就由 root module **re-export** 它——把一個 package-internal 的名字、或整個 module，拉上
root 自己的公開表面。re-export 是建立 package 公開表面的唯一機制：root 不點名，任何東西都出不了 package，因此重整內層
module 永不擾動對外契約。宣告不能比它所指名的型別更外露——一個 package-public 的函式不能收受或回傳一個
**本身不在公開表面上**的型別（無論是 module-private、還是 package-internal 但從未被 re-export），因為依賴者
根本無法指名那個型別。一個型別的 **`pub` method 會隨它一起走**：一旦型別抵達公開表面，它的 `pub` method 也能
被依賴者呼叫——method 上的可見性讀法與 function 完全相同。

**module 指名得到的每一種宣告都已強制。** 指名另一個 module 的 module-private **函式**是編譯錯誤，
而且帶位置——裸呼叫與具名空間的 `lib.helper()` 兩種形狀都擋——讀取它的 module-private **常數**也一樣，
同樣兩種形狀：裸名的 `FLOOR` 與具名空間的 `lib.FLOOR`。module-private 的**型別**以同樣方式被拒絕，不論寫成裸名
（`s: Secret`、`Secret(…)` 建構）或透過命名空間（`lib.Secret`）；module-private 的**欄位**在讀與寫兩邊都被拒絕，
那正是「私有欄位必須帶預設值」那條規則的另一半。而上文那句規範本身也是一條規則：**一個 `pub` 宣告指名了不是
`pub` 的型別**會在**宣告處**被拒絕，所以 `pub fn` 不能回傳、不能收下、也不能用 `pub` 欄位持有一個相依端根本
拼不出來的型別。

兩處都成立時，兩個 finding 都會回報——外洩的匯出，以及伸手進去的讀取——因為那是兩個檔案裡的兩個錯誤，一則訊息
指不到兩個地方。匯出是有辦法修的那一方：寫下 `pub` 的 module 決定把型別交出去，也只有它能把型別標成 `pub` 或
不再回傳它；讀取私有欄位的相依端兩件事都做不到。

公開名字也不會撞：兩個 module 各自宣告 `pub fn pick`，以 `a.pick` 與 `b.pick` 抵達，都能建置，也各自回答自己的
值。模組常數同樣以 module 為單位：兩個 module 各自宣告私有的 `const LIMIT`，各自讀到自己的。

同一個 module 的兩個**檔案**都宣告的私有名字也不會撞。私有的一般函式與私有的模組常數屬於宣告它的檔案，和私有的
泛型、struct、enum 與 `type` 一樣：兩個檔案各自宣告私有的 `helper` 或 `const LIMIT`，宣告的就是兩個，每個檔案的
裸 `helper(…)` 或 `LIMIT` 都指向自己那一個。一個 `pub` 的和一個私有的同名並排也能建置，從外面寫 `m.helper` 指的是
`pub` 那一個（`examples/1g/filefns`、`examples/1g/fileconsts`）。會撞的是同一個 module 裡兩個同名的 `pub`——
_E4077_，也就是上文的同目錄規則。

那個 module 的第三個檔案裸寫這個名字，兩個都碰不到，因為兄弟檔案的名字只經由 import 抵達。若有一個宣告它的檔案把它
標成 `pub`，錯誤會指出那個檔案並說明如何 import 它——函式是 _E3114_，常數是 _E3116_。若每個宣告它的檔案都讓它保持
私有，那個建議行不通，錯誤便是 _E3001_，指出排序後的第一個宣告檔案；用排序，是為了每次執行都指向同一個檔案。
把函式當成值來取，是同一個裸名字。`f := helper` 在呼叫會是 _E3001_ 之處也是 _E3001_，在呼叫會是 _E3114_
之處也是 _E3114_。

兩個**被 import 的** module 都宣告的裸名字會被拒絕，而不是挑一個：_E3114 `helper` is declared in `x.zg` and
`y.zg`, and a bare name cannot choose between them_ 說出兩種拼法，`x.helper` 與 `y.helper`；常數則由 _E3116_
說同樣的話。`spawn helper()`、`defer helper()` 與 `g := helper` 是同一個裸名字，也是同一個錯誤。

**一個**被 import 的 module 宣告的裸函式或常數也會被拒絕，因為 import 綁定的只是一個命名空間（#394）。寫了
`import "./aa"` 之後，裸的 `f()` 是 _E3114 `f` is declared in another module, and a file names what it uses —
spell it `aa.f`_，裸的 `LIMIT` 則是指名 `aa.LIMIT` 的 _E3116_。拼法是這個檔案綁定的那一個，所以
`import "./aa" as bb` 得到的是 `bb.f`；re-export 它的 module 會借出自己的名字，兩者都沒綁定的檔案則得到該
module 自己的最後一段名字。呼叫、讀取、當作值的函式、`spawn` 或 `defer` 的 callee、常數的初始器與陣列長度
都受這條規則管。私有的仍是 _E3001_，如上。

私有型別也受同一條規則管。兩個檔案各自不加 `pub` 宣告同名的 struct、enum 或 `type`，宣告的是兩個型別，每個檔案的
建構、欄位讀取、pattern 與 method 都指向自己那一個。會被拒絕的是：一個檔案宣告了自己的 `P`，又在型別位置寫了
另一個 module 的 `sink.P`——型別位置會丟掉限定詞，兩者會拼成同一個名字，那就是 _E3158_。

另一個 module 宣告的公開型別，要用這個檔案為那個 module 繫上的 namespace 來拼。`aa` 公開了 `struct P`
時，`P(x: 1)` 與 `p: P` 是 _E3115_，錯誤會指出 `aa.P`；import 寫了 `as` 時，用的是那個名字。目錄 module 以
`import "./shape"` 匯入時是 `shape.Point`，取的是 import 的名字而不是檔名。加上限定詞的拼法可以建置。
兄弟檔案的公開型別仍是同一個 _E3115_ 的另一句：它指出那個檔案，並說明要寫 `import "./two"`。

impl 的 spec 維持裸名字。文法要求 spec 是裸的 type-name，所以 `impl Tag for A` 指名的是另一個 module 公開的
spec，而那正是這條 import 存在的拼法。

私有的**泛型**函式也一樣。template 屬於它的檔案：兩個檔案各自宣告私有的 `fn least[T]`，宣告的是兩個
template，不論它們是兩個 module 還是同一個 module 的兩個檔案；裸呼叫 `least(…)` 指的是自己檔案那一個，每個
instance 也各自是一個 C 符號（`examples/1g/generics`）。兩個 module 同名的公開泛型經由各自的限定詞抵達，與兩個
一般函式一樣。同一個 module 裡的兩個 `pub` 泛型，在限定詞指名的是 module 時，是一個公開名字出現兩次：從外面寫
`lib.least` 是 _E4077_。兄弟檔案的限定詞指名的是那個檔案，跟 `two.helper` 一樣。`two.least` 是 `two.zg` 的
template，私有的那一個是 _E3001_，並指出那個檔案（`examples/1g/sibgeneric`）。

例外是 `pub` 型別的私有**方法**：另一個 module 目前叫得到它。那是編譯器的缺口而不是語言的規則，`zerg lint` 也因此
以整支程式來判斷這種方法（[lint](../tooling/lint.zh-TW.md)）。

規則比較的是**這個 module 被哪一條 import path 抵達**——由 loader 回答、在解析出這個 module 的地方記下來，之後
按名字讀回。它不是從「檔案放在哪」算出來的：並排的 `./a` 與 `./b` 是兩個 module，標準函式庫就是一個扁平目錄裡
的一群。

> 被比較的邊界是 **module** 邊界,因為上面那個 package 層並不存在、無法成為另一邊。所以就編譯器
> 而言,**package-internal** 與 **package-public** 是同一層:一個 `pub` 宣告,凡是 import 它的 module 都指名
> 得到,沒有任何東西把它收窄到某個 package 的 root 表面。這和「四層」底下那個 marker 說的是同一個缺席,只是
> 讀在「收窄本來會被量測」的那個位置——不是第二個事實,也不是編譯器和一個已建的層意見不合。re-export
> (`import pub`)建得出一個表面;但還沒有任何規則要求一個名字必須在某個表面上。

唯一連 `pub` 都不能寫的宣告是**可變全域**——module 層級 `unsafe { … }` 分組裡的 `mut` binding，文法本身就把它定成
module-private（`GRAMMAR` group 12）。一個分組是某個 module 與它自己作者之間的協議，`pub` 會把那份協議開放給每一個
import 它的人。兩個代碼從兩側守住同一條規則：_E3056 the top-level binding `x` may not be `mut` outside a
module-level `unsafe { … }` group_，以及 _E4046 the mutable global `x` may not be `pub`_。要對外開放，就寫一個讀它
的 `pub fn`——`src/stdlib/log.zg` 是這棵樹的示範，也是出貨 stdlib 裡唯一這樣的分組。

### 匯入與引用

引用另一個宣告一律**顯式**——無 wildcard、無遞迴傳遞（import 一個 package 只給你它的公開表面，絕不給你它自己
import 的那些 package），也沒有 ambient import。每個名字要嘛是宣告的、import 的，要嘛是 toolchain **built-in**——
primitive 關鍵字與 prelude（見 Prelude 與 std）。要 import 什麼，取決於距離：

- **同一 module**（同目錄）——import 兄弟**檔案**（`import "./a"`，然後 `a.helper()`）；只有它的 `pub` 名字會
  抵達，同一個 module 的兩個檔案可以互相 import。
- **同 package 的其他 module**——import 那個 sibling module，即可指名它的 package-internal（`pub`）宣告。其中一個
  具名函式是**一等值**、不只是呼叫目標:`f := other.helper` 綁定它、`f(x)` 呼叫它(見 [函式與閉包](../code/functions.zh-TW.md))。
- **別的 package**——import 該 package，只看得到它 root 的公開表面；相依套件的內層 module **不可達**，依賴者只拿得到
  那個公開表面。

**四個前綴、四個根,而且沒有搜尋順序。** 讀一個 import 就知道它從哪來,而磁碟上的任何東西都改變不了那件事 ——
一個檔案出現或搬走,只能改變它**解不解析得到**。

| 寫法                      | 在哪裡找                            |
| ------------------------- | ----------------------------------- |
| `import "io"`             | 標準函式庫                          |
| `import "/http"`          | 本 package 的根 —— entry 檔所在之處 |
| `import "./http"`         | 寫下這個 import 的檔案旁邊          |
| `import "github.com/a/b"` | 遠端 package —— 形狀保留,具名拒收   |

兩個本地前綴在一個檔案不在根上時就分開了,而那正是它們的用途:`/` 讓深處的檔案指名上層的模組,不必寫
`./../..`;`./` 指名鄰居的方式,能在整個資料夾被搬走之後仍然成立。import path 從來不是檔案系統路徑 —— `/x` 是
package 根底下的 `x`,不是 `/usr/x`。

因為每個相依都被寫下來，import graph 是顯式的——這正是 module 與 package **循環得以被拒絕**的前提。

> **狀態。** 這些小節描述的表面今日已接好：**字串路徑 import**（`import "util/text"`）、**括號 import
> 群組**（`import ( … )`）、**`as` 改名**（`import "a/text" as at`，綁的是整個命名空間——它的函式與它的 module
> 常數一樣可達），以及**一層 `import pub` re-export** 到 root module 的公開表面。（re-export 只有一層：
> `import pub` 把所命名的 module 露到本 module 表面；它不會遞迴地 re-export 那個 module 自己 re-export 的東西。）
>
> import 所引入的**綁定**已被強制：受詞前綴必須是這次建置裡某個 `import` 真的綁過的命名空間，所以憑空捏造的
> `bogus.f()`、或把路徑片段當成名字用（`import "util/text"` 之下寫 `util.f()`）都會被當成未定義的名字拒絕，並附
> 位置；兩個綁定相撞的 import，以及被某個頂層宣告先佔走的綁定，同樣被拒絕，而 `as` 就是這兩者的解法。
>
> **「無遞迴傳遞」已被強制。** 一個綁定屬於**寫下該 `import` 的那個檔案**——所以一個檔案叫得出來的命名空間,
> 就是**它自己**綁過的那些,包含它自己的 `as` 別名,既不含鄰居的、也不含別的 module 的。綁定不與同目錄的兄弟
> 共享:一個檔案寫了 `import "strings"`,不會讓它旁邊那個檔案的作用域裡多出 `strings`。
>
> **surface 則是 module 的**,而這是兩個不同的問題:`import pub` 寫在一個 module 的**任何一個檔案**裡,都會把
> 被指名的 module 放上**那個 module** 的 surface —— 那是依賴者看得見的東西。
>
> 指名一個本檔案從未 import 的 module 是帶位置的編譯錯誤，
> 而且在每一個寫得出 module 名的位置都擋：呼叫、成員讀取、`spawn` / `defer` 的 callee、建構、variant 讀取，以及
> **型別**位置——註記 `c: lib.Counter` 與簽章 `fn take(c: lib.Counter)` 一樣擋。import graph 決定的既是什麼被編進
> 建置、也是建置內部什麼名字叫得出來；而這兩個答案還要跟第三種分開：一個憑空的前綴（`bogus.f()`）在任何地方都
> 不指名任何東西，它仍然是**未定義的名字**——叫讀者去為一個根本不存在的 module 補一行 import，會比原本那個洞
> 還糟。
>
> 這個三分的答案在**型別位置**同樣成立：`c: bogus.Counter` 得到的是 _undefined name `bogus`_，與運算式那一側
> 同一個發現，而不是一個被默默丟掉、只留下最後一段的 qualifier。
>
> 而且成員是**在前綴所指的那個 module 裡**查的。同時 import 了 `a` 與 `b` 時，`b.helper()` 是
> _E3084 module `b` has no `helper`_，不管 `a` 宣告得多大聲——函式、module 常數、當作建構子用的型別，以及型別
> 位置，四條路都問這一題。`pub` 是另一個問題，對**宣告**該成員的 module 檢查，這也是為什麼一個私有成員被拒絕
> 時，訊息指名的是它真正的擁有者，而不是程式寫下的那個 module。
>
> **[not yet]** 跨 module 的函式只是**呼叫目標**：`other.helper(x)` 可用，而 `f := other.helper` 會回報該 module 沒有
> 這個成員——本節承諾的一等值到 module 邊界就停住了。那句話對該 module 也**不是真的** —— 它有那個名字,而且同一支
> 程式裡 module **常數**讀得出值 —— 所以不論那個能力何時落地,這個拒絕都欠一句關於「值形式」而不是關於「成員」的
> 話(#69)。
> 它是 _E9106 NotImplemented: module `m` declares the function `f`, and a module's function is not a value
> here_。
>
> **[not yet]** **遠端**套件在 import 就被拒絕:一個指名主機的路徑是 _E9105 NotImplemented: a remote package
> — the path names a host, and resolving one needs a package layer this compiler has not built_。它解析標準
> 函式庫與這個專案,沒有別的。

### Prelude 與 std（The prelude & std）

**prelude 不是被 import 的**——它的名字是 **built into the toolchain**，從一開始就綁在每個 module 裡，正如 primitive
關鍵字。它裝的是語言本身倚賴的東西：運算子 desugar 的目標型別（`Either`、`Result`、`T?`、`nil`）、built-in spec
（`Eq`、`Ord`、`Hash`、`Error`、`Iterator`／`Iterable`、`Ref`，以及運算子 spec——見
[Spec 與 Generics](../core/specs.zh-TW.md)），外加少數泛用型別——`list`、`map`、`set` 容器
（見 [Collection](../code/collections.zh-TW.md)）與 `Ref[T]` 資源盒。`display` / `debug` 根本不在裡面：它們是內建的
值渲染、不是 spec method（見 [格式化](format.zh-TW.md)）。primitives——`bool`、`int`、`str`……——與 `chan`、以及
`defer`／`print` 構造同樣是 grammar 與 runtime，不是被 import 的名字。

prelude 名字是**保留字**——宣告不得 shadow 或重宣告它——所以那些 desugar 到它的運算子永遠不會被從語言底下抽走。
**一個名字在工具鏈綁定它的那一天才被保留**，在那之前不是:在沒有任何東西宣告 `Ord` 的時候,就用 `Ord` 去擋住程式
自己的 `spec Ord`,等於為一個不存在的功能佔住名字——這讓讀者付出代價,而語言什麼也沒買到。所以保留集合是隨著
prelude 成長,而不是描述它:今天被綁定的是 `int`、`byte`、`bytearray`、`runearray`、`list`、`map`、`Either`、
`Result`、`Err`、`Left`、`Right`、`Eq` 與 `Into`,每一個都在宣告處帶著位置被拒絕——_E2061 `list` is a prelude
name — a built-in container type — and cannot name a struct_——而本頁承諾、但還沒有任何東西宣告的那些名字
(`Ord`、`Hash`、`Error`、`Iterator`、`Iterable`、`Ref`、`set`)會在被綁定的那天加入。

有兩個位置取的是這個集合的不同一半,而分開它們的是**呼叫**。型別宣告的名字落在所有 prelude 名字被綁定的那個命名
空間裡,所以它們都不能命名 `struct`、`enum`、`spec` 或 `type`。函式的名字則落在只有**呼叫叫得出來**的那些名字所在
之處——callee 寫成 `int`、`byte`、`bytearray` 或 `list` 會被讀成轉換,寫成 `Either`、`Result`、`Err`、`Eq`、
`Into`、`Left` 或 `Right` 會被讀成建構,兩者都發生在去找使用者符號之前——而 `map` 不在其中,因為 `map[…](…)` 不是
建構式,這個名字沒有可被取走的值形式。因此 `fn map(xs, f)` 合法,函式位置上其他每一個 prelude 名字都不合法。

有兩個位置完全在規則之外。**方法**名字屬於它的型別、不屬於程式,所以 `impl P { fn set(v: int) }` 合法。而
**binding**——區域的,或 module 常數,在 parser 裡是同一個形式——可以取 prelude 名字:在一個 scope 內遮蔽它,第一次
使用就是一個大聲的錯誤,而那正是宣告所不是的。

其餘一切都是**標準函式庫**——一個普通 package，只有一點不同：**std 隨 toolchain 出貨**，所以它的版本就是編譯器的
版本、你從不把它列為相依。它像一般 package 一樣顯式 import：`io`、`math`、更多 collection，以及讀取唯讀 OS 狀態的
ambient-OS 函式（`env`、時鐘、亂數）。

因為 prelude 是 built-in、而不是隱式 import，「無 ambient import」就毫無例外地成立。

> **[not yet]** prelude 承諾的 built-in spec 中，只有 **`Eq`**、**`Ord`**、**`Hash`** 與 **`Into[T]`** 存在。
> `Error`、`Iterator` / `Iterable`、`Ref` 與運算子 spec 都沒有宣告，所以 `impl Error for P` 會回報程式中沒有任何
> 東西以那個名字宣告過 spec。`set` 與 `Ref[T]` 同樣不存在——現有的容器就是 `list` 與 `map`。

### 測試與可見性（Testing & visibility）

測試就是普通程式碼、套同一套可見性規則——隱私**沒有測試專用後門**。這決定了測試該放哪：

- **白箱**——要驗一個 module 的 `module-private` 內部，就把測試放進**該 module 的一個檔案**；共享命名空間，它直接
  看得到內部，免 import、無特殊存取。
- **黑箱**——要驗某個 API，就 import 它：sibling module 看得到 package-internal（`pub`）表面，而一個依賴此 package
  的獨立 package 看到的正是 package-public 表面——真正的外部視角。

白箱擺法在目錄的**兩種形狀**下都成立，因為 test build 解析一個測試檔屬於哪個 package，用的就是解析 import 的規則：
**先具體、後一般**。`module_at` 先回答單一的 `<name>.zg` 檔、再回答目錄，所以一個 `.zg` 檔放在鄰居旁邊，它本身就是
一個 module——`src/stdlib` 正是這樣，一個扁平目錄裡彼此獨立的 module。因此放在那裡的 `strings_test.zg` 就是
`strings.zg` 一個檔案的測試，package 就是這一對；而一個沒有同名鄰居可指的測試檔，仍然屬於**目錄**，一如既往。

代價是：在一個**本身就是單一 module** 的目錄裡，名字對上該 module 某個檔案的 `*_test.zg` 只會拿到那個檔案——`a.zg`
與 `b.zg` 同目錄時，`a_test.zg` 看不到 `b.zg`。這是一個大聲的失敗（在用到該名字那一行報未宣告），不會是安靜的；解法
是把測試檔以 module 為名，而不是以它其中一個檔案為名。換來的是這條規則**單調**：新增一個測試檔，永遠不會改變另一個
package 是用哪些檔案建起來的。

測試檔由 **build 工具依慣例**辨識（例如 `*_test.zg` 檔名），只在 test build 納入、normal build 一律排除——所以即使
測試檔放在 root module、即使標了 `pub`，也留在對外 API 之外（見下方「排除」）。一如 entry 檔，語言本身不賦予檔名
任何意義，是工具賦予的。

### `zerg test`

`zerg test <path>` 會走訪一條路徑找出底下的 package，把每個都編譯——它自己的原始碼、它的測試檔，加上一個產生出來
的 driver，所以白箱測試不需要 import 也不需要 `pub` 就摸得到 module 的內部——然後跑它找到的每一個 `#[test]`，以
`ok` / `FAIL` / `SKIP` / `STUCK` / `CRASH` 依檔案分組回報，skip 與 timeout 與 pass、fail 分開計數；只要有任何一項
不成立就以非零結束。

**package 就是測試檔所指名的那個 module**，依上面「先具體、後一般」那條規則，再加上該目錄自己的
`fixtures_test.zg`（若有）與 driver。因此同一個目錄可以放好幾個 package，各有自己的 driver、自己的行程。

**而一個「本身就是某個 module」的測試 package，就是那個 module。** `src/stdlib/strings_test.zg` 形成的 package
是用 `strings.zg` 建的，所以同一支程式裡任何其他地方的 `import "strings"`，解析到的是**這個 package 的原始碼**，
而不是把該 module 的檔案再載入一次。沒有這條規則，那個 module 會在程式裡出現兩次，建置會停在
_E4073 `get` is declared twice in this file_，指著一份沒有人動過的原始碼。沒有任何刻意的安排才到得了它：一份 suite
會 import `testing`，`testing` 透過 `log` 輸出一則 note，而 `log` 用 `json` 編碼——所以 `testing` 依賴閉包裡的那些
stdlib module，恰好就是有 suite 的那幾個。這與「一個 module 無論被幾個人 import 都只載入一次」是同一套機制，不是
額外栓在 loader 上的一條測試檔專屬規則。

**路徑可以是單一 `.zg` 檔**，此時跑的是**那個檔案所在的 package**——祖先從該檔案的目錄算起，與直接給目錄時一致。
單獨建置那個測試檔等於什麼都沒建，所以檔案是用來**選一個 package**，而不是給一份檔案清單；要挑單一測試，工具是
`--only`。

**結束碼分得出「搜了但什麼都沒找到」。** `0` 跑到的測試全部通過或跳過、`1` 有測試失敗或逾時、`2` 這個命令執行不了
（路徑不存在、`--only` 什麼都沒對到、fixture 參數解析不到東西）、`3` 搜尋跑完了而搜到的範圍裡沒有測試。`3` 沒有併進
`2`，因為讀者下一步不同：`2` 是改命令列、`3` 是去看那棵樹。搜不到東西時 stderr 也會說，但光一句話會讓 CI 那一行
永遠是綠的，而讀 CI 那一行的是一支 shell。

**`#[test]` 寫在哪裡就在哪裡被找到**，不限於 `*_test.zg`——所以一個目錄裡唯一的 `#[test]` 就算寫在普通 module 檔
裡，它也是一個測試 package，而 `zerg lint` 仍然會警告（**L601**）這樣的測試會**跟著出貨**
（見 [Decorator](../core/decorators.zh-TW.md)）。它不新增任何 package **形狀**——一個落單的 `#[test]` 所屬的
package，就是原本就會編到它所在檔案的那一個——所以上面那條單調規則不受影響。

裡面的那個主張也一樣會出貨，並得到第二個 finding：`*_test.zg` 之外的 `assert` 會拿到 **L602**。沒有任何旗標能把
它剝掉，所以寫在出貨程式碼裡的一個主張，可以讓一支正在執行的程式 abort——而它不是作者本來想要的那個檢查的較弱版本，
是**較不具體**的版本：它只說得出「這個主張是假的」。`raise ValueError("xs must be non-empty") if xs.len() == 0`
兩件事都說得出來。

**`#[test]` 不回傳任何東西**（見 [Decorator](../core/decorators.zh-TW.md)），而拒絕一個宣告出來的回傳型別發生在
編譯任何東西之前：`#[test] fn t() -> bool { return false }` 曾經被回報成 `ok`。它是被拒絕而不是被 lint，因為 lint
以 0 結束，而那一輪會繼續說 `ok`。

**`--only <name>`** 只跑名字**開頭是** `<name>` 的測試——完整名字選一個測試，字首選一整族。它在產生任何東西之前就
套用，所以沒被選到的測試不會被編、它的 fixture 也不會被建。一個什麼都沒選到的過濾器以 `2` 結束，而不是回報一輪
綠色的「什麼都沒有」。

**`--timeout <seconds>`** 是一個測試在被放棄等待前可以跑多久，預設 `60`。超過的測試回報 `STUCK` 並單獨計數，而這
一輪會繼續往下跑：逾時不是一個沒通過的斷言，因為什麼都還沒被決定。沒有它，卡住的測試與慢的測試無從分辨，而卡住的
那個會把整輪拖著走，直到 CI 自己的 timeout 砍掉這份工作、且沒有任何東西說得出是哪個測試幹的。

**測試行程也從外面被同一個時限管住**，為的是把行程一起拖走、而不只是晚回來的測試。一個測試行程每跑一個測試可以花
一次 `--timeout`，替它們周圍的 fixture 再多一次，另加 `PROC_GRACE` 秒（在 `cmd/test.zg` 裡）讓行程啟動與結束——比每個
測試的時限寬鬆，所以那個時限還報得出來的測試，就由它來報。超過時限的行程連同它啟動的每個行程一起被砍掉，而它
留下沒有結果的測試回報 `STUCK`。測試行程的輸入是空的，並且自己領一個行程群組，所以中斷（Ctrl-C）送到的是執行器，由它
砍掉每個還在跑的這種群組並以 130 結束。

**`--jobs <n>`** 是同時跑幾個 package 的測試行程，預設 `4`。每個 package 都在任何一個開跑之前就規劃並建好，所以
建置失敗會在任何測試跑之前停下這一輪。每個 package 把結果與輸出寫進自己的檔案，執行器**依序**回報各 package，
並把每個 package 印出的東西重播在它的報告正上方：整輪讀起來與同一棵樹一次跑一個完全相同，而 `--jobs 1` 就是
那一輪。一個行程的時限從它啟動時算起。

**兩條路徑，而報告會說是哪一條。** 一個測試在一個行程裡、以 **coroutine** 的身分、包在 `guard` 內執行——這能接住
一個不成立的斷言，也能接住一次沒被接住的 abort。coroutine 接不住的，是一個把**行程**結束掉的測試：沒被任何檢查接住的
stack overflow（見[錯誤處理](../code/errors.zh-TW.md)），或 `os.exit`。所以在這一輪結束時仍然沒有結果的測試，
會**各自用一個行程**重跑——剛好就是剩下的那些，因為結果只在函式體回傳之後才寫下——這才把那次死亡歸給造成它的測試。
發生時報告會在一行 `NOTE` 上說明；一輪安靜換了策略的執行，是一輪沒有人能解讀其結果的執行。

#### 一個測試宣告它需要什麼

`#[test]` 的參數、以及 `#[fixture]` 的參數，都依 [Decorator](../core/decorators.zh-TW.md) 所述的規則解析——
`testing.Context` 依型別、fixture 依名字、`fn (T)` 這個 continuation 宣告 fixture 產出什麼。留給本章的是 runner
拿它們做了什麼。context 以**值**傳入，而真正重要的東西本來就共享：它唯一的欄位是一個 channel，而 channel 是 `Ref`
值，所以複本共享它；它帶了什麼在 [標準函式庫](stdlib.zh-TW.md)。一個主張是 `assert cond` 這個關鍵字
（[Grammar](../surface/grammar.zh-TW.md)，group 8），它自己寫出訊息，不需要 context 給它任何東西。teardown 是
`defer`，語言自己的慣用法，所以 runner 不必為它準備任何東西。

```text
#[fixture]
fn db(use: fn (Conn)) {
    c := connect("postgres://tmp/test")
    defer c.close()
    use(c)
}

#[test]
fn test_query(db: Conn, ctx: testing.Context) { … }
```

框架**以巢狀組合**——`db(fn (c) { … schema(c, fn (s) { … }) })`——所以相依順序、teardown 順序（內層的 `defer` 先
觸發）與「只在需要時才建」全都是「呼叫寫在哪裡」的結果。執行期沒有拓撲排序、沒有 teardown 登記簿，而沒有任何測試
會經過的那一層根本不會被產生出來。

**所有東西都在任何東西執行之前解析完。** 指不到任何 fixture 的參數、型別不是該 fixture 產出物的參數，以及 fixture
之間的**環**，都會帶**位置**回報，而且是整棵樹一次報完，然後這一輪以 `2` 結束、什麼都沒執行。

**一個建不起來的 fixture 會讓每一個需要它的測試失敗**——`FAIL test_query`，底下附 _fixture `db` could not be
built: …_，而這一輪以非零結束：一個根本沒能跑的測試，絕不可以看起來像通過了。如果那次 raise 是在它底下每個測試都
已經各自有了答案之後才到的，壞掉的就是 **teardown**，於是失敗記在那個 fixture 上，而不是記在任何人的測試上。

#### fixture 住在哪裡，以及誰繼承得到

一個 fixture 服務**它自己那個目錄**的測試。要一併服務**底下**目錄的，放進 **`fixtures_test.zg`**——祖先唯一能往下
貢獻的那個檔案，而且是往下貢獻給**每一層**、不只下一層。這就是 pytest 的 `conftest.py` 模型，而這個固定檔名有兩層
承重：一個普通的 `*_test.zg` 是它所屬 module 的檔案、會讀那個 module 的私有名字，把它帶進下面的目錄就是把它放進
那些名字不存在的 scope；另外，祖先自己的測試否則會在每個後代目錄各跑一次。祖先是從 `zerg test` **被給定的**那個
路徑算起。

被繼承的檔案在這一輪期間會被**複製進該 package**，因為 module 就是一個**目錄**——與那個產生出來的 driver 寫在那裡
是同一個理由。複製是逐位元組的，所以裡面的診斷會指到正確的行。因此一個 package 無法**遮蔽**一個繼承來的 fixture：
同一個 scope 裡一個名字兩份宣告，會被當作它本來就是的那種碰撞而拒絕。

**scope 是 package，不是 session。** `pkg/sub` 與 `pkg/sub2` 各自建一份繼承來的 fixture 的**自己的**實例，因為各是
一個 driver、一個行程——就是 pytest 的 `scope="package"`。session scope 是刻意不要的，而且本來也到不了：`E9081` 拒絕
兩個 module 都定義同一個 `pub` 名字，所以一個橫跨整棵樹的 driver 根本建不起來，而一個活的值也不會跨過行程邊界。
同理，當某個測試把行程結束掉、剩下的以一個行程一個測試重跑時，那些行程各自只進入它被指派的那個測試所在的那些層。

那個產生出來的 driver、以及繼承 fixture 檔案的複本，在**被讀取之後立刻**從磁碟上移除，早於建置能 emit、編譯、連結
或回報任何東西——所以一輪失敗的執行，留下的原始碼目錄與它來的時候一模一樣。這在最看不見的地方最重要：編譯器是靠
**列出** `src/stdlib` 來解析標準函式庫的，而留在那裡的一個 driver 就是之後每一次建置都會讀到的檔案。

#### module 的範例

一個 package 的 module 除了要通過它的測試，也要通過它的 `##` 範例。在 package 自己的報告之後，`zerg test` 以
[`zerg doc --check`](../tooling/doc.zh-TW.md) 的方式執行它們——一個 module 一支程式，由 `zerg build` 建置，輸出
與 ` ```output ` fence 比對——並把結果當成多一個測試回報，名為 `examples of <module>`，列在第一個範例所在的檔案
底下。錯的範例是 `FAIL`，finding 列在其下，這一輪以 `1` 結束；超過 `--timeout` 的是 `STUCK`。沒有範例的 module
不會多出任何東西。

範例跟著走訪找到的 package 走，所以一個沒有自己測試的 module 不會被碰到；那些要用 `zerg doc --check`。帶著
`--only` 的一輪是按名字挑測試，而範例沒有名字，所以一個也不跑。

#### Benchmark

**`#[bench]`** 是 `zerg test` 會**量測**的函式（[Decorators](../core/decorators.zh-TW.md)），而且只在
**`--bench`** 之下：沒有它，一輪就只是測試，benchmark 跟著它的 package 一起編譯、但從不被呼叫。它**不帶參數**、
也不宣告回傳型別——它被裸呼叫，量測需要幾次就呼叫幾次——兩者任一都會在任何東西執行之前帶位置被拒絕，就像
`#[test]` 的回傳型別一樣。`--only` 用挑測試的同一條字首規則挑 benchmark。

**Benchmark 在所有測試之後、一次一個地執行**，各自在它 package 自己的 binary 裡。在其他 package 的測試共用機器
時量到的數字量的是機器，所以不論 `--jobs` 怎麼設，在每個測試行程結束之前沒有任何 benchmark 會開始。一個
benchmark 被呼叫 `n` 次，`n` 一路增加到一輪迴圈持續一秒為止，回報時帶著花了幾次執行與一次的時間：

```text
pkg/lib/lib_test.zg
  bench bench_sum              2485531 runs  484.97 ns/op
```

raise 的 benchmark——`assert` 也算——是 `FAIL` 並附上原因，這一輪以 `1` 結束；超過行程上限（每個 benchmark
一份 `--timeout`）的是 `STUCK`。在 `--bench` 之下的一輪最後多一行：它量測了幾個 benchmark。

#### 排除

一般建置一個 `*_test.zg` 都不編——檔名在讀取 module 目錄的地方比對，兩個編譯器都是——所以測試宣告的任何東西都到不了
出貨產物、也不會加入 module 的表面，而它重複的名字或一個根本不能 parse 的檔案，對一般建置毫無代價。指名它的某個宣告
會得到 _E3084 module `lib` has no `only_in_test`_，指名那個檔案則是 _E5011 `lib/lib_test` names a test file, and a
normal build compiles none_，兩者都帶位置。E3084 不會進一步說「有個測試檔宣告了它」：那個事實屬於 loader，而回報的
規則在 checker 裡。

測試檔從任何地方都 import 不得，包含另一個測試檔——白箱測試共享它所屬 module 的命名空間、完全不需要 import 就摸得到
內部，這正是為什麼 `zerg test` 是「多編幾個檔案」的問題，而不是「放寬某條可見性規則」的問題。

> **[not yet]** 上述之外還有一件事：**同時跑同一個 package 的兩個測試**
> ——package 之間依 `--jobs` 同時跑，但一個 package 裡的測試是循序的，`ctx.parallel()` 還沒建，等它落地時，
> 共用同一個 fixture 的測試將共用同一份實例。
>
> 對兩個容器的主張在已經建好的部分裡：`assert xs == ys` 會比較兩個 list、map、set 或 tuple，不相等時把兩邊
> 都回報出來。`assert (xs == ys)` 是同一個測試，只回報原始碼文字而不帶值，適合運算元長到讀不下去的主張。

### Target 條件式檔案

平台與架構差異用**同一套方式**處理——在**檔案層級、由 build 工具依慣例**——而不是語言內的 `#ifdef` / `cfg` 構造
（那會讓程式碎裂、違背 `small and crisp`）。一個 module 保留**各 target 的檔案**（像 `_linux` / `_darwin` 的名稱後
綴，與 `_test` 慣例並列），build 只納入符合所選 target 的那些；語言本身維持 **target-agnostic**、不賦予檔名任何意義。
確切的 target 命名與匹配方案屬 build 工具細節，**延後**。

> **[not yet]** 沒有任何後綴被辨識。module 目錄裡每個 `.zg` 都會被編進建置，`plat_linux.zg` 與 `plat_darwin.zg`
> 各自宣告 `pub fn plat` 的 module 會以碰撞被拒，_E4077 both define `plat`_——這比挑錯一個要清楚。兩個私有的
> 能建置，各屬自己的檔案，卻沒有任何東西替目標挑出一個；那仍然不是這個功能。
