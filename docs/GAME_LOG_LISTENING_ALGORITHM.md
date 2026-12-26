# Game.log 监听算法说明

## 诊断页「游戏日志识别」的会话结束

Host 从已连接状态开始记录。先按 SC_Default、分片和频道端点核对断线归属。
切换后旧频道的迟到行直接忽略。30076 / DisconnectLight 和 30010 / Nub destroyed
沿用切换期的 30 秒歧义保护，有新活动时取消候选。该保护与下面的历史合并窗口独立。

- 连接状态即时更新。仅在跟随阶段、完成读取且身份校验通过后，才提交待定结束证据。
  同一频道的 Channel Disconnected / Channel Process Disconnection 取首次断线时间，
  从 cause 的正整数和引号内的 reason 提取原因，不保存原文。配对行可补充同码原因。
- Error Popup Opened 的 errorCode=30028 可先到，跨批次暂存。其他弹窗不单独证明离开。
  频道断线后若已重新连接，断线起 30 秒内无频道归属的迟到弹窗随旧记录定稿而丢弃，
  不结束新连接。窗口过后仍可用单独的弹窗补记离开。
  Change Server End 的 IsPersistedInGameMode[0] 表示返回菜单。先到的弹窗或菜单
  在 30 秒内以频道断线为准，后到的同码弹窗和菜单不重复记，也不改写明确原因。
- 窗口从断线时间算起，只有弹窗或菜单时从首次证据算起。满 30 秒或换分片、换频道时
  定稿一条 ServerLeft。没有频道标识的证据不能带入新会话。清空历史后旧候选失效。
- 窗内同时有 SystemQuit / CSystem::Quit 和本机进程监控确认退出（连续消失 10 秒），
  仅记 GameStopped，原因在详情另起一行。仅有退出日志不代替进程确认。
  正常关闭或最终刷盘时，尚未收到进程确认的有效候选按 ServerLeft 写入，清空前的候选仍失效。
- 本地历史及 diagnostics.getLocalEvents 只增加可选 reasonCode 和 reasonKind，
  旧记录缺省时沿用原展示。航行手记不参与合并。

| cause 与 reason 证据 | reasonKind | 简中显示 |
|---|---|---|
| 30028 且有 player inactive | inactive | 挂机时间过长，被服务器断开（30028） |
| 30016 且有 ExitToMenu | menu | 返回主菜单（30016） |
| 30016 且有 Player requested disconnect | requested | 已离开游戏服务器（30016） |
| 其他已确认的断线码，或只有 30028 弹窗 | unknown | 与服务器断开（错误码 N） |
| 只有菜单，无错误码 | 省略 | 已离开游戏服务器 |

## 收集物成就（海拉的 12 张卡）

`RegexLogEventParser.CollectionItems.cs` 认两类完整行，类名必须以 `harvestable_` 开头。以下为脱敏结构示例：

```text
<TS> [Notice] <AttachmentReceived> Player[SyntheticPilot] Attachment[Harvestable_X_1, Harvestable_X, 1] Status[persistent] Port[weapon_attach_hand_left] Elapsed[0.1] [Team_CoreGameplayFeatures][Inventory]
<TS> [Notice] <InventoryManagement> New request[1] Player[SyntheticPilot] Type[Move] SourceInventory[A] TargetInventory[B] ItemClass[[Harvestable_X] [Harvestable_Y] ] StoredEntity[C] … [Team_CoreGameplayFeatures][Inventory]
```

- 拿到左手或右手里算，自己在背包里挪过也算（Move、Stack、Split、Store、Swap、Interaction）。Drop 不算。`<Add Inventory Management Move>` 与 `<InventoryManagement>` 写法相同。
- 一次挪很多样时，游戏会把长行截断并以 `...` 结尾，只认截断前写完整的类名。
- 只收实时行，且已连接、行内玩家就是本人。
- 类名表和别名都在 `CollectionItemPolicy`。暗橄榄石、冰碛棉、食草兽舌的类名没有实机样本，常见写法先列在 `Aliases`，只做整名匹配。服务器只收表内的正式类名，改别名不用改服务器。
- 不在表内的采集物只在本机按账号留下类名（`achievements-collection-names-v1`），不上传。以后改了表或别名，客户端启动后会从这份名单补记，不重读旧日志。文件里只有类名和账号身份的摘要，没有地点和玩家名。约两百个名字，满了以后保留先记下的，新来的丢掉。补记得到的成就不当作刚拿到，走积压提醒：逐张显示，游戏在前台时至少隔 30 秒，同一张只提醒一次。

上传 `POST /app-api/starbridge/v1/achievements/observations/collection-items`，带累计的正式类名，见 [合成合同](../contracts/achievements/collection-items-observation.json)。

## Narrow Escape 死里逃生

以下为脱敏结构示例，时间、名称、编号均为占位。Core 的 `RegexLogEventParser.Escape.cs` 在通用 HUD 规则之前识别两类完整行，不保留原文。

```text
<TS> [Notice] <SHUDEvent_OnNotification> Added notification "Severe Injury Detected - Head - Tier 1 Treatment Required : " [0000] to queue. New queue size: 1
<TS> [Notice] <SHUDEvent_OnNotification> Added notification "检测到重度伤势 - 左臂 - 需要接受 1 级治疗： " [0001] to queue. New queue size: 2
<TS> [Notice] <MED BED HEAL> Actor: SyntheticPilot (Non-Authoritative CLIENT: SyntheticPilot) | [CEntityComponentMedBed::HandleComponentEvent:861] | -> Perform surgery event Success, med bed name: SyntheticBed, vehicle name: none, head: true torso: false leftArm: true rightArm: false leftLeg: true rightLeg: false [Team_ActorFeatures][Actor]
```

- Host 在已连接且本人身份已识别时，只收实时行。HUD 视为本人，只收 Added notification 的 Severe + Tier 1 或重度 + 1 级，支持中英文冒号和可变空格。更新、队列转储和 Next、StartFade、Remove 均忽略。按编号去重，头、躯干、左右臂、左右腿各占一位。
- Actor 必须匹配当前本人 handle。一次成功手术的 true 位与待治集合交集达到三处才产生事件。每次都移除 true 位，保留其他部位，已消费的通知编号不能再次计入。死亡、重生、离线、断开、换 shard、身份切换和会话重置清空部位及编号。
- 已有简中实测，繁体「檢測到重度傷勢」「需要接受 1 級治療」为推断。本机历史仅有单部位 T1 样本，三处同时治愈只有合成夹具。本人 handle 缺失会丢弃事件。未提示的伤势无法得知，缺失伤势通知只会漏计，不会凭手术布尔值补算。

Java 待接入 `POST /app-api/starbridge/v1/achievements/observations/narrow-escape`。沿用碰撞成就的身份校验与单项回执，见 [合成合同](../contracts/achievements/narrow-escape-observation.json)。

```json
{"schemaVersion":1,"handleHash":"<64 lowercase hex>","evidence":"medbed-t1x3"}
```

仅发送以上三项，handleHash 复用 FirstEntryObservation.HashHandle。回执的 earnedAt 必须包含 journey-narrow-escape，只有 newlyEarned 为 true 才庆祝。按账号持久化待传、确认和退避状态。404/405 从五分钟起翻倍，最长六小时。历史补录不生成待传。

## FatalCollision 致命撞击

单行脱敏格式示例（尖括号内为占位符）：

```text
<TS> [Notice] <FatalCollision> Fatal Collision occured for vehicle TEST_Model_F8C_12345 [Part: body, Pos: x: N, y: N, z: N, Zone: <zone>, PlayerPilot: 1] after hitting entity: <name> [Zone: <zone>]. Hit Pos: ..., Distance: N, Relative Vel: ..., Collider [Id: N, Name: <name>, PhysType: N, Entity: <entity>, LocalExtents: ...], LastFrameTime (ms): N [Team_LiveExperience]...
```

专用规则先于通用规则，区分大小写。载具名必须符合 `[A-Za-z0-9_]+_[0-9]+`，最后一段为实例号。标签后只允许一个独立的 `PlayerPilot` 字段，须位于载具方括号内且值恰为 1。载具缺失、格式异常、括号不完整、驾驶字段缺失或重复均拒绝，只记录原因代码。

仅实时、已连接、已识别本地驾驶员且当前采样与账号身份核对通过时记录。按碰撞发生时的本船证据核对完整载具名，型号和实例号都须相同。优先用当前实例，缺失时沿用量子航行的 30 分钟导航及最近实例证据，已撤销的实例不放行。断线、换分线或角色变更时清空证据。

Host 追踪器先用去掉实例号的完整型号匹配本地舰船目录。唯一命中且定位或隐藏标签明确标为地面载具或其他非飞船时拒绝，记录 `code=non-ship-vehicle`。目录未随包提供、型号未知、映射有歧义或类型不明确时，继续按原本船证据规则判断，不以图标缺失或尺寸推断类型。

通过上述筛选后，本船实例未知时仍接受合规日志。已抽样的 20/20 条真实记录均为飞船且均有 `PlayerPilot: 1`。将它解读为“本地玩家正在驾驶”来自样本推断，未经官方文档确认。缺少本船证据时无法独立排除其他驾驶员或目录未识别的地面载具。载具名仅供本地比对，上传仍只有版本、角色名哈希和固定证据类型，服务器确认首次授予后才通知。

换船时，若频道通知先把本船型号改为 B 而旧实例仍是 A，追踪器会在新船的明确驾驶事件（型号与本船一致）到达时清除旧实例；撞船还须与本船型号一致，完整载具名只在控制信号被接受后更新。已知限制：两艘同型号的船互换时型号相同，不触发清除，沿用 FleetState 原规则。

本文档说明 StarBridge 当前的 `Game.log` 监听、解析和状态推理算法。它覆盖本地日志输入、首次回放、实时追踪、正则事件解析、飞船/地点置信度推理、服务器分线识别、网络状态合并和 UI/Overlay 消费链路。

更新时间：2026-07-07

### Flutter Native Host 补充（2026-09-12）

`GameLogIdentityReader` 按完整换行边界增量读取，并严格校验 UTF-8。
真实游戏诊断行可能夹杂非 UTF-8 字节：损坏行不作为身份、服务器、舰船或地点证据，
也不应将整份可读文件归为不可读、反复从头重放。其他完整有效行继续处理，
无需用户重新选择或刷新。若损坏行仍含身份标记 `nickname=` 或退出标记 `SystemQuit`，
当前身份证据保守失效，直到新文件/新进程会话重新建立；不以替换字符猜测身份。
路径/权限/文件句柄安全校验、当前会话时间边界和既有具体规则优先顺序保持不变。

### 游戏关闭时的首次设置（2026-12-02）

超过历史归档的文件数或字节上限时，首次设置单独完整检查已选择的 `Game.log`。必须在该文件中找到唯一一致的历史游戏身份，显示后由用户确认。确认前重新扫描并核对同一文件范围和内容，范围中的日志检查和读取上限照常执行。

检查按完整换行读取，使用严格 UTF-8 解码。包含可能的身份或退出标记的损坏行会阻止确认，其他损坏的诊断行可以忽略。该结果只用于本机游戏名确认，线上身份仍由已有流程验证。

### 账号槽合约读取故障隔离补充（2026-11-05，CX-OWNER-GATE-073）

合约具体规则仍先于一般 HUD 规则，Core 解析器的首匹配顺序不变。合约候选沿用
`<SHUDEvent_OnNotification>`、`<Mission…>`、`<Objective…>`、`<EndMission>`
以及通知续行中的 `MissionId:`；仍按完整 UTF-8 物理行推进游标，通知合并格式不变。

账号槽内，合约解析超时或其他合约步骤异常会中断本批合约读取，调用 tracker 的
`Break(owner)`，并隔离已见及后续跳过行中的 MissionId。后续合约行在本批内不再解析，
但身份、服务器和一般会话观察继续；出错物理行照常消费，下轮不会卡在同一行。
下一轮将既有进行中合约标记 Gap，不把重复接单或漏读后的证据当成完整新合约。
新一轮健康的新合约仍可入账；终局 Outcome/Confirmed 和 outbox 幂等语义保持不变。

成就存储/合约记录失败不阻断独立显示历史；显示历史失败只停止本批历史，
不打断成就完整性判定。合约异常不会清空当前身份、最近身份或已发布会话，
也不会设置识别 storage 错误；真正的归属、设置租约和 Game.log 读取失败仍走既有处理。
命令完成观察后仍更新最近检查时间。归属晚到导致上一轮 storage 时，下一轮先重新验证归属和设置租约，成功后清除旧错误；本轮新错误仍照常报告。历史显示异常不吞掉实际归属检查回调的异常或取消，它们仍中断事务。这里的恢复不扩大身份敏感网络写入资格。

### 合约成就的采样中断（CX-0743-CONTRACT-EVIDENCE-FIX3）

多行接单通知沿用首行的 UTC 时间戳，末行补齐后才生成事件。Host 两次采样间隔超过
10 秒或时钟回拨时，已接单且未结束的合约记为读取中断。当前监听实例保留历次中断前
最后一次采样时间的最大值，提交或清空批次时不重置。合约事件时间早于或等于该值时，
即使在后续批次才拼接完成，也要在判定归属和完整运行资格前标记中断。时间晚于该值的
独立新合约按正常规则判定。日志静默本身不算采样中断。

### 奥里森之围合约成就（CX-ORISON-RULES）

围城没有 CreateMarker 或合约定义。接单通知通常先到，约 0 至 70 秒后才出现
“新的任务：抵达索兰奇平台”。通知可能带标记、分多行，事件时间取首行。
接单标题不参与识别。按同一任务保存首次接单后的死亡和中断信息。实时看到开局通知
或指定最终阶段的任务流状态就识别为围城，任务主为否。重生或再次进入时的重复接单
保留首次接单、开局时间、死亡和所有限制。倒地后获救和重新连接时的出生不算死亡，
同一次死亡和重生只计一次。

解围和守望者要求同一任务的最终阶段 COMPLETED 与本人 EndMission 的
CompletionType[Complete] 都实时读到。以本人结束行计时，普通 MissionEnded 推送和
HUD 目标完成通知均不能代替结算证据。符合条件就提交 Orison_Siege，completeRun 始终为 true。
失败或停用结束跟踪。本人主动放弃后保留任务，清空上次的结算证据，允许同一任务稍后返回。
最多保留最近 64 个尚未返回的已识别放弃任务。待上传记录不参与清理。

驰援按开局通知到本人完成的实际经过时间判断，包含掉线时长，上限 90 分钟。
屹立还要求零死亡。中途加入且从未见到开局，或本人曾放弃后再回来，两项都不计。
同一文件内的断线或退出标记以及游戏进程换日志构成会话边界。间隔从旧会话最后一条
有效日志的时间算到本人首次进入围城主实例或同一任务首次重推接单，以先到的为准。
间隔不超过 10 分钟且离线时没有未解除的倒地状态，两项照常判断。超时或离线时仍倒地，
仅保留驰援资格。采样心跳延迟超过 10 秒但日志完整，不影响围城资格。

应用重启时，只对围城允许当前 Game.log 的回放补充开局、死亡和主动放弃。
回放包含开局，或时间范围覆盖上次保存的任务观察点，就能延续判断。未曾实时见过的开局
也可补入。按已保存的死亡时间和死亡状态去重。若旧文件中的缺段无法覆盖，或合约行
损坏、截断，两项都不计。回放本身不能完成或授予。其他合约继续沿用原有回放限制。

两项都不计时上报 arrivedAt 为空。仅因重连失去屹立资格时保留开局时间，上报死亡数至少为 1。
本机始终保存实际死亡数。服务器按时间及死亡数判断授予和累计进度。

### 本机合约通知（CX-074-CONTRACT-EVENTS-N1B）

容量提示只解析带时间戳的 `<SHUDEvent_OnNotification> Added notification "Contract Not Accepted: Contract Limit Exceeded"`。
不要求 MissionId，事件到达本机合约通知路径后即截断，常规事件日志与共享发布都看不到该类型。
`<MissionEnded>` 和 `<EndMission>` 按第一条可识别的结束证据去重。
读取错误和采样中的跳行会使受影响合约只留通知中心记录。仅在连续会话内看到实时接单时计时，
共享合约还须有接单后新建的第一个可见目标，且初始目标证据没有显示进度已完成。

### 账号槽游玩状态保持补充（CX-074）

实时身份来自当前进程启动时间范围内的完整 UTF-8 日志行。读取到的文件比本轮开始时更长，
只表示本轮尚未追到文件尾。最后一次完整确认起 30 秒内，同一账号槽、进程、物理文件和
已验证 Handle 可以保持游玩状态。自动重新发现沿用这些条件，进程枚举短暂失败时必须仍有
原进程的存活句柄，并继续读取同一文件以检查退出和身份变化。保持期间不刷新确认时刻，
也不为服务器、舰船、位置或合约续证。

进程退出或更换、文件轮换、文件缩短或已读尾部锚点变化、日志报告退出或另一 Handle、
账号槽位或已验证 Handle 变化时，立即撤销原游玩身份。诊断仅记录状态变化和原因类别。

### 本机详细记录的日志字节位置

实时监听和补录使用原始字节计算行起点，支持 LF、CR、CRLF 和文件开头的 UTF-8 BOM。首条含有效时间戳的完整行提供文件摘要，即使时间戳后的诊断文本包含损坏的 UTF-8 字节。行内容摘要排除 BOM 和行终止符，游玩事件仍须通过严格 UTF-8 解码。实时跟随和详细记录补录都等到行终止后才消费该行，原有游玩时长补录仍支持文件末尾无行终止符的记录。

详细记录复用现有解析次序和量子抵达归属。驾驶证据独立记录实例和驾驶日期，船员频道提供船主证据。航段要求现有日志能把抵达归到同一驾驶实例，库存离船、换船、死亡和断线都会中断航段。地点只接受目录可映射的规范编号。

## 1. 一句话概览

### 首次使用身份发现补充（2026-10-11）

`LocalGameIdentityLine` 是 `PlayerOnline` 具体格式的身份专用严格子集，
不更改事件解析器的首匹配规则顺序。它要求完整行、合法且非未来的 ISO 时间、
有效 Handle 和非零数字 `playerGEID`；普通 nickname、聊天 / 队伍 / 舰船提及不充当本人证据。
重复或损坏身份字段保持不确定，不按服务器期望 Handle 反向挑选日志身份。

`LocalIdentityDiscovery` 只读所选安装 / 版本的 Game.log 与相邻 logbackups 顶层日志，
扫描全部允许范围后才判定唯一一致候选；多身份不按最新时间自动归属。
它不回放事件、Presence、位置或统计，不执行历史时长导入。
当前文件中的历史记录也不证明当前会话；新会话门槛须另由 Host 核对进程 / 文件 / 游标证据。

首次使用捕获基线时，Host 以只读权限打开 `Game.log`，并使用 Windows
`FileIdInfo` 返回的非零 128 位文件 ID。读取句柄打开失败返回
`firstUse.log_unreadable`，文件身份不可用返回 `firstUse.log_filesystem_unsupported`。
诊断仅记录失败类别，日志格式、规则顺序及捕获预算保持原有约定。
捕获基线时允许文件追加，游标仍停在本轮开始的长度。身份复核遇到同一文件追加时，
在同一预算内按新长度重读并检查完整行（含退出和冲突身份）；重读三次后仍有追加则返回 `changed`。
身份发现对未完成尾行、不可读成员、无效 UTF-8、超限、取消和内容变化保守失败，
不得与实时 reader 的“跳过无关损坏行继续追踪”恢复策略混同。
句柄固定、最终路径与链接校验、预算和扫描结束内容 / 范围复核见
[首次引导落地记录](STARBRIDGE_FIRST_USE_ONBOARDING_FRONTEND_2026-10-11.md)。

### 独立本机档案监听槽补充（2026-10-11）

`LocalGameLogRuntime` 复用现有 `GameLogSessionTracker` / `RegexLogEventParser` / `FleetState`，
通过 `GameLogRuntime` 的同一采样循环选择本机或账号槽，不新增长期日志监听器。
它只读已明确确认的来源和独立 Handle 档案；监听必须另有明确保存的开启选择，
确认身份不是监听、累计时长、事件记录或共享的同意。
目标进程、当前完整身份及时间匹配才输出本机服务器 / 地点 / 舰船快照；
退出清空实时字段但保留档案，身份冲突撤销激活但不删除或合并其他档案。

这一本机 Adapter 明确选用 reader 的严格入口：固定父目录、最终句柄路径、拒绝硬链接、
128 位文件身份，单文件 64 MiB / 每次增量 16 MiB / 单行 64 KiB；损坏 UTF-8、
半行或无效当前身份不沿用上一份就绪快照。时间精度沿用身份发现的半开区间规则。
账号 reader 的默认兼容入口保持上文 2026-09-12 策略，两者不能混称。
增量读取不是全文件事务快照；完整身份确认仍由有界发现 / 新会话证据 Owner 重新核对。
当前没有注册产品接线；本机槽不产生 SCM 验证、Presence 或游戏成就资格，
也不构成“所有在线工作已暂停”的模式回执。

当前算法不是简单地“读到一行日志就覆盖玩家状态”。它采用一条证据流水线：

```text
Game.log 行
  -> 解析成 FleetEvent
  -> 按事件类型给飞船/地点/在线状态增加或清除证据
  -> 用分数和时间衰减计算置信度
  -> 渲染玩家列表、Overlay、个人面板
  -> 按隐私设置上传 NetworkPlayerSnapshot
  -> 拉取远端快照并再次转成 FleetEvent 合并
```

算法的核心目标是：在 Star Citizen 日志并不总是直接告诉我们“玩家当前在哪艘船、在哪个地点”的情况下，用多种弱信号合并出一个尽量稳定、可解释、可衰减的状态。

## 2. 相关源码地图

| 文件 | 职责 |
| --- | --- |
| `StarBridge.Core/LogWatching/GameLogWatcher.cs` | 通用日志追踪器，负责从上次读取位置继续读取新增行。 |
| `StarBridge.Desktop/GameLogInitialReplayReader.cs` | 桌面端启动时读取日志尾部，恢复近期状态。 |
| `StarBridge.Core/Parsing/RegexLogEventParser.cs` | 正则规则表，把原始日志行转成 `FleetEvent`。 |
| `StarBridge.Core/Parsing/ILogEventParser.cs` | 解析器接口。 |
| `StarBridge.Core/Events/FleetEvent.cs` | 事件数据结构，承载玩家、飞船、地点、证据分等字段。 |
| `StarBridge.Core/Events/FleetEventType.cs` | 支持的事件类型枚举。 |
| `StarBridge.Core/State/FleetState.cs` | 状态机和推理算法，维护玩家状态、证据积分、置信度和衰减。 |
| `StarBridge.Core/State/FleetPlayer.cs` | 单个玩家的当前状态和推理元数据。 |
| `StarBridge.Desktop/MainWindow.xaml.cs` | WPF 主程序中的监听启动、`ApplyLine`、渲染、网络同步和服务器分线辅助解析。 |
| `StarBridge.Desktop/LogFileSelectionGuard.cs` | 校验用户选择的日志必须是可读的 `Game.log`。 |
| `StarBridge.Desktop/IdentityInitialization.cs` | 快速扫描默认 `StarCitizen/LIVE/Game.log`，并判断身份初始化是否完成。 |
| `StarBridge.Desktop/Models/NetworkModels.cs` | 网络同步快照模型，例如 `NetworkPlayerSnapshot` 和 `NetworkFleetSnapshot`。 |

## 3. 总体流程

```mermaid
flowchart TD
    A["选择或扫描 Game.log"] --> B["ValidateGameLogPath"]
    B --> C["ReadTailLines: 启动尾部回放"]
    C --> D["ApplyLine(output:false)"]
    B --> E["GameLogWatcher(replayExistingLines:false)"]
    E --> F["Start: 立即读一次, 然后每 100ms 轮询"]
    F --> G["ReadAvailableLines: 从 _position 读新增行"]
    G --> H["Dispatcher.Invoke ApplyLine(output:true)"]
    D --> I["TryUpdateGameServerFromLine"]
    H --> I
    D --> J["RegexLogEventParser.TryParse"]
    H --> J
    J --> K{"匹配到 FleetEvent?"}
    K -- "否" --> L["只刷新身份/服务器辅助状态"]
    K -- "是" --> M["LocalPlayer 归一到真实玩家名"]
    M --> N["FleetState.Apply"]
    N --> O["RenderState + Refresh UI/Overlay"]
    O --> P["按隐私设置上传本地快照"]
    P --> Q["拉取远端成员/舰队快照"]
    Q --> R["远端快照转成 FleetEvent 再 Apply"]
```

## 4. 日志选择和启动恢复

### 4.1 日志路径校验

桌面端通过 `LogFileSelectionGuard.ValidateGameLogPath` 做前置保护：

1. 路径不能为空。
2. 文件名必须是 `Game.log`。
3. 文件必须存在。
4. 文件必须可以用 `FileShare.ReadWrite | FileShare.Delete` 打开读取。

这保证用户不会误选其他大日志文件，也保证 Star Citizen 正在写日志时应用仍然可以读。

### 4.2 默认日志扫描

`IdentityInitialization.FindDefaultGameLog` 会按固定盘扫描候选路径：

```text
<系统盘>\StarCitizen\LIVE\Game.log
<每个固定磁盘>\StarCitizen\LIVE\Game.log
```

找到多个候选时，按最后修改时间倒序选择最新的一个。这用于“快速扫描 Game.log”。

### 4.3 启动尾部回放

桌面端不在启动时全量读取整份日志，而是读取尾部窗口：

```text
InitialGameLogReplayMaxBytes = 2 MB
InitialGameLogReplayMaxLines = 1500 行
```

`GameLogInitialReplayReader.ReadTailLines` 的策略：

1. 从 `max(0, 文件长度 - maxBytes)` 开始读。
2. 如果不是从文件开头读，则先丢弃第一行，避免从半行中间开始解析。
3. 用固定大小队列保留最后 `maxLines` 行。
4. 返回这些行给 `ApplyLine(output:false)`。

`output:false` 的意思是：用这些历史行恢复状态，但不把每条历史事件都刷到实时输出区，避免启动时刷屏。

### 4.4 实时监听启动

尾部回放完成后，桌面端创建：

```csharp
new GameLogWatcher(logPath, replayExistingLines: false, line =>
{
    Dispatcher.Invoke(() => ApplyLine(line, output: true));
});
```

`replayExistingLines:false` 表示监听器从当前文件末尾开始，只处理之后追加的新行。实时回调切回 WPF Dispatcher，保证 UI 状态更新发生在 UI 线程。

## 5. GameLogWatcher 如何追踪新增行

`GameLogWatcher` 是一个轻量 tailer，核心字段是 `_position`。

### 5.1 初始化

构造时会：

1. 把路径转成绝对路径。
2. 检查路径必须包含目录。
3. 确保目录存在。
4. 如果文件不存在则创建空文件。
5. 根据 `replayExistingLines` 设置初始 `_position`：
   - `true`：从 `0` 开始，回放已有内容。
   - `false`：从当前文件长度开始，只看新增内容。

### 5.2 轮询节奏

`Start()` 会先立即执行一次 `PollLog(null)`，然后启动 `System.Threading.Timer`：

```text
dueTime = 100ms
period  = 100ms
```

也就是大约每 100ms 检查一次文件是否增长。

### 5.3 读取方式

每次轮询时：

1. 如果文件不存在，直接返回。
2. 用 `FileMode.Open`、`FileAccess.Read`、`FileShare.ReadWrite | FileShare.Delete` 打开文件。
3. 如果 `stream.Length < _position`，说明文件被截断或轮换，把 `_position` 重置为 `0`。
4. 如果 `stream.Length == _position`，说明没有新增内容，返回。
5. 把 `stream.Position` 移到 `_position`。
6. 用 `StreamReader.ReadLine()` 逐行读取到 EOF。
7. 每读到一行就调用 `_onLine(line)`。
8. 最后把 `_position` 更新为当前 `stream.Position`。

这套设计的好处是：

1. 不需要 `FileSystemWatcher`，避免某些写入模式下事件丢失或合并。
2. 可以读取仍被游戏进程占用的日志。
3. 可以处理日志被截断后重新写入的情况。

## 6. 单行处理：ApplyLine

桌面端每拿到一行日志都会进入 `MainWindow.ApplyLine`。

处理顺序如下：

1. 更新 `_lastGameLogReadAt`，用于个人面板显示最近读取时间。
2. 调用 `TryUpdateGameServerFromLine`，解析服务器 shard 和区域。这是辅助通道，不进入 `FleetState`。
3. 调用 `_parser.TryParse(line)`，尝试把日志行解析成 `FleetEvent`。
4. 如果解析失败：
   - 刷新个人身份面板。
   - 如果服务器信息发生变化，刷新 Header 并按需输出提示。
   - 结束本行处理。
5. 如果解析成功：
   - 如果事件玩家是 `LocalPlayer` 且已经知道本地玩家名，则替换成真实玩家名。
   - 如果事件是 `PlayerOnline`，更新 `_localPlayer`、`_localPlayerId`，并保存配置。
   - 调用 `_fleetState.Apply(fleetEvent)`。
   - 调用 `RenderState()` 刷新玩家列表、舰队面板、Overlay 等。
   - 实时行 `output:true` 时，把可读事件描述追加到输出区。

关键点：服务器 shard 解析和舰队事件解析是并行消费同一行日志的两条逻辑通道。服务器 shard 不影响飞船/地点推理分数。

## 7. 正则解析器：RegexLogEventParser

`RegexLogEventParser` 使用有序规则表。每条规则包含：

1. 输出事件类型 `FleetEventType`。
2. 一个正则表达式。
3. 可选规则元数据，例如默认地点、地点证据分、是否清空飞船状态。

正则统一使用：

```text
RegexOptions.Compiled
RegexOptions.IgnoreCase
RegexOptions.CultureInvariant
```

### 7.1 先匹配先返回

解析器按 `_rules` 顺序逐条匹配。第一条成功的规则会直接生成 `FleetEvent` 并返回。规则顺序因此很重要，越具体的真实日志模式应该放在更泛化的模式前面。

### 7.2 命名捕获字段

规则主要使用以下命名组：

| 捕获组 | 含义 |
| --- | --- |
| `player` | 玩家名。 |
| `playerId` | 玩家 GEID。 |
| `ship` | 飞船代码或飞船实体名前缀。 |
| `shipId` | 飞船实例 ID。 |
| `location` | 地点代码。 |
| `target` | 导航目标地点。 |
| `combat` | 战斗状态。 |
| `network` | 网络状态。 |

解析成功后会做归一化：

1. `ship` 会调用 `NormalizeShipName`，去掉末尾 `_数字` 形式的实例后缀。
2. 如果规则标记 `PlayerIsShipOwner`，捕获到的 `player` 会放进 `ShipOwner`，事件的 `Player` 改成 `LocalPlayer`。
3. 如果没有捕获到玩家名，默认 `Player = "LocalPlayer"`。
4. 如果没有地点但规则定义了 `DefaultLocation`，使用默认地点。
5. 导航事件会设置 `NavigationTarget`。
6. 每个事件带上 `Timestamp = DateTimeOffset.Now` 和原始 `SourceLine`。

桌面端在事件进入 `FleetState` 前还会调用 `FleetEventShipNormalizer`：

1. 通过 `ShipNameLocalizer.ResolveCode` 把飞船频道里的英文显示名解析成数据库代码。
2. 例如 `Anvil Arrow` 会转成 `ANVL_Arrow`，`Aegis Sabre` 会转成 `AEGS_Sabre`。
3. 驾驶位 token 本身通常已经是代码，因此会原样通过。
4. 这样 `PlayerEnteredShip` 和 `PlayerControllingShip` 最终都会进入同一个“上船”计算路径。

`ShipOwner` 当前主要是为未来扩展和诊断保留，`FleetState` 暂未使用它参与状态计算。

2026-09-30 Native/Host 补充：舰船频道的 `ship : player` 分隔符前允许名称内的撇号（例如 `Fixture's Mk II`），仍要求 SHUD 加入/离开频道通知，仍先匹配具体规则，不改变拥有者规则或实例后缀处理。Host 在应用事件前用 `GameShipNames` 将无歧义名称归一为已有 runtime ID；Core 比较通过完整公共名称包及已有官方别名处理频道名称和驾驶位运行标识的差异。日志正文与运行快照、共享接收呈现和 Native 舰船文案使用同一只读词汇。

可选完整显示目录补足显示名、中文名及制造商前缀；目录中没有运行 ID 的型号只增加显示转译，不编造运行 ID。有歧义的运行别名不用于身份合并；已检测但尚无转译的有效名称保留原文，不降成未知。多乘员舰船离开驾驶位仍不等于离船，单座立即离船目录、旧船迟到事件和实例校验保持原行为。2026-09-30 后续观察确认独立 `AEGS_Sabre_Raven_EX`，名称包与生成器按确切证据补入渡鸦 EX（共325 runtime），不合并基础渡鸦或由显示目录猜其他运行 ID。

2026-10-01 离座规则补充：按用户确认，基础渡鸦 `AEGS_Sabre_Raven` 和渡鸦 EX `AEGS_Sabre_Raven_EX` 均为离座即下船。基础版已在目录，EX 本次补入 `ImmediateVehicleExitCatalog`；匹配当前型号与实例后清空舰船及重连回填，保留两个型号之间的独立身份和多乘员舰船原有规则。

## 8. 当前支持的日志事件类型

2026-10-01 导航显示补充：23 种已列导航目标通过共享的 `navigation-station-display-map.json` 显示为对应实际站点名称，覆盖外部 / 内部目标、LOC 前缀及调用方既有实例后缀规范。映射只参与名称呈现；`NavigationTarget`、`ArrivalTargetCode`、`ConfirmedLocationCode` 和到达待确认状态保持原有事件语义，不能因已知站点名称就产生位置确认。

### 8.1 身份和在线状态

| 日志模式 | 事件 | 说明 |
| --- | --- | --- |
| `nickname="..." playerGEID ...` | `PlayerOnline` | 识别本地玩家名和玩家 ID。 |
| `PLAYER_OFFLINE player=...` | `PlayerOffline` | 合成/测试格式，用于标记离线。 |

真实桌面端还会每 5 秒检查 Star Citizen 进程，把本地玩家在线状态和游戏进程绑定。也就是说，本地玩家是否在线并不只依赖日志行。

### 8.2 飞船进入/离开

| 日志模式 | 事件 | 证据含义 |
| --- | --- | --- |
| `<SHUDEvent_OnNotification> Added notification "... joined ... channel 'ship : player'"` | `PlayerEnteredShip` | 本地客户端加入飞船频道；频道里的英文飞船名会先反查为数据库代码，然后硬确认当前飞船并建立频道锁定。 |
| `<SHUDEvent_OnNotification> Added notification "... left ... channel 'ship : player'"` | `PlayerExitedShip` | 离开对应飞船频道，若该飞船是当前飞船则清空；若是旧船的迟到事件则忽略。 |
| `PLAYER_ENTER_SHIP player=... ship=...` | `PlayerEnteredShip` | 合成/测试格式。 |
| `PLAYER_EXIT_SHIP player=... ship=...` | `PlayerExitedShip` | 合成/测试格式。 |

`SHUDEvent` 规则会把事件玩家标为 `LocalPlayer`，因为这类日志来自本地客户端视角。

### 8.3 驾驶位/控制令牌

| 日志模式 | 事件 | 证据含义 |
| --- | --- | --- |
| `SetDriver: ... Local client node ... 'ship_id'` | `PlayerControllingShip` | 明确进入驾驶/控制位，是最高权重飞船证据。 |
| `Local client node ... acquiring/taking/received ... control token ... 'ship_id'` | `PlayerControllingShip` | 取得控制令牌，也是高权重飞船证据。 |
| `ClearDriver: ... Local client node ... 'ship_id'` | `PlayerStoppedDrivingShip` | 离开驾驶位。多 crew 船不等于离船；部分单座小型战机视为离开飞船。 |
| `<Failed to get starmap route data!> ... CSCItemNavigation...` | `PlayerShipControlSignal` | 导航系统上下文中的弱飞船证据。 |
| `<Player Requested Fuel to Quantum Target... CSCItemNavigation>` | `PlayerShipControlSignal` | 导航系统上下文中的弱飞船证据。 |
| `<Calculate Route> ... CSCItemNavigation::CalculateRoute` | `PlayerShipControlSignal` | 导航系统上下文中的弱飞船证据。 |

控制令牌类日志通常能证明“本地玩家正在操作某艘具体实例船”。导航系统上下文只能证明“这行日志发生在某艘船的导航组件里”，因此权重更低。

### 8.4 地点和导航

| 日志模式 | 事件 | 地点证据 |
| --- | --- | --- |
| `<RequestLocationInventory> Player[...] requested inventory for Location[...]` | `PlayerLocationChanged` | 分数 95，强地点证据，同时清空飞船状态。 |
| `PLAYER_LOCATION player=... location=...` | `PlayerLocationChanged` | 分数 90，合成/测试格式。 |
| `<Player Selected Quantum Target - Local> ... selected point target ...` | `PlayerNavigationTargetChanged` | 设置导航目标，同时提供飞船上下文。 |
| `<Calculate Route> ... Projected Start Location is location for route to destination target` | `PlayerNavigationTargetChanged` | 设置导航目标，并给出起点地点，起点地点分数 60。 |
| `<Calculate Route> ... route to destination target` | `PlayerNavigationTargetChanged` | 设置导航目标，并提供飞船上下文。 |
| `<Calculate Route> ... Successfully calculated route to target` | `PlayerNavigationTargetChanged` | 设置导航目标，并提供飞船上下文。 |
| `<Quantum Drive Arrived - Arrived at Final Destination> ... OnQuantumDriveArrived` | `PlayerLocationChanged` | 默认地点为占位符 `Arrived - awaiting location confirmation`，分数 45。 |

量子抵达事件本身没有直接地点名，所以状态机会结合之前保存的 `NavigationTarget`。如果有已知导航目标，抵达事件会把地点替换为该目标，并把地点分数提升到至少 85。

### 8.5 战斗和网络状态

| 日志模式 | 事件 | 说明 |
| --- | --- | --- |
| `COMBAT_STATE player=... state=...` | `CombatStateChanged` | 更新玩家战斗状态。 |
| `NETWORK_STATE player=... state=...` | `NetworkStateChanged` | 更新玩家网络状态。 |

这两类目前更多是原型/测试输入，真实 Game.log 规则里核心使用的是身份、飞船、地点和导航。

## 9. FleetEvent 数据结构

`FleetEvent` 是解析层和状态层之间的唯一事件合同。主要字段包括：

| 字段 | 用途 |
| --- | --- |
| `Type` | 事件类型。 |
| `Player` | 事件归属玩家。 |
| `Ship` | 解析到的飞船。 |
| `Location` | 解析到的地点或地点占位符。 |
| `CombatState` | 战斗状态。 |
| `NetworkState` | 网络状态。 |
| `Timestamp` | 事件时间，默认解析时的本地时间。 |
| `SourceLine` | 原始日志行，便于诊断。 |
| `PlayerId` | 玩家 GEID。 |
| `ShipOwner` | SHUD channel 中捕获到的飞船拥有者。 |
| `ShipInstanceId` | 飞船实例 ID，用于识别是否还是同一艘实例船。 |
| `NavigationTarget` | 当前量子导航目标。 |
| `LocationEvidenceScore` | 本事件提供的地点证据分。 |
| `LocationEvidence` | 地点证据来源说明。 |
| `ClearsShipState` | 本事件是否应该清空飞船推理。 |

这个设计把“日志正则如何匹配”和“状态机如何推理”分开。解析层只负责尽量提取事实和证据权重，状态层负责解释这些证据。

## 10. FleetState 状态机

`FleetState` 用一个大小写不敏感的字典维护玩家：

```text
Dictionary<string, FleetPlayer> _players
```

每个 `FleetPlayer` 保存：

1. 当前飞船、飞船置信度、飞船证据分、飞船实例 ID。
2. 当前地点、地点置信度、地点证据分。
3. 上次飞船/地点证据时间。
4. 上次已知飞船/地点，用于重连后的低置信度恢复。
5. 在线、战斗、网络和导航目标状态。

每次 `Apply(FleetEvent)` 都会：

1. 找到或创建玩家。
2. 设置 `LastSeen = event.Timestamp`。
3. 设置 `IsIdle = false`。
4. 按事件类型进入不同分支。

## 11. 在线/离线状态处理

### 11.1 PlayerOnline

`PlayerOnline` 会：

1. 设置 `Online = true`。
2. 调用 `RestoreLowConfidenceState`。

如果玩家离线前有 `LastKnownShip` 或 `LastKnownLocation`，重连时会以低置信度恢复：

```text
ShipInferenceScore = 15
ShipConfidence = Low
LocationInferenceScore = 15
LocationConfidence = Low
Evidence = Restored after reconnect
```

这能避免玩家刚重连时 UI 完全空白，但也明确告诉用户这是弱证据。

### 11.2 PlayerOffline

`PlayerOffline` 会：

1. 设置 `Online = false`。
2. 如果当前有已知飞船，保存到 `LastKnownShip`。
3. 如果当前有已知地点，保存到 `LastKnownLocation`。
4. 清空当前飞船和地点推理。
5. 清空导航目标。

本地玩家还会被桌面端的游戏进程检测影响：如果 5 秒定时器发现 Star Citizen 进程退出，会给本地玩家应用一个离线事件。

## 12. 飞船推理算法

飞船推理使用分数模型，最大 100 分。

### 12.1 飞船证据常量

| 常量 | 值 | 含义 |
| --- | --- | --- |
| `MaxShipInferenceScore` | 100 | 飞船证据最高分。 |
| `ShipSignalRefreshBonus` | 25 | 5 分钟内再次看到同一实例船时的刷新奖励。 |
| `ShipEvidenceDecayWindow` | 5 分钟 | 判断同一实例船信号是否新鲜的窗口。 |
| `ShipScoreDecayPerMinute` | 每分钟 8 分 | 常规飞船证据衰减速度。 |
| `PostControlSeatExitDecayPerMinute` | 每分钟额外 10 分 | 离开驾驶位后的额外衰减。 |

### 12.2 飞船事件基础分

| 事件 | 分数 | 证据说明 |
| --- | ---: | --- |
| `PlayerEnteredShip` | 100 | `Ship channel joined`，并建立频道锁定 |
| `PlayerControllingShip` | 90 | `Vehicle control token` |
| `PlayerShipControlSignal` | 35 | `Navigation system context` |
| `PlayerStoppedDrivingShip` | 20 或清空 | 多 crew 船为 `Left control seat; ship not confirmed left`；部分单座战机为 `Single-seat control token released` 并清空 |
| `PlayerNavigationTargetChanged` | 45 | `Quantum route context` |
| `PlayerExitedShip` | 清空当前匹配飞船 | `Ship channel left`；如果离开的是旧船，不清空当前船 |
| `PlayerLocationChanged` 且 `ClearsShipState = true` | 清空 | `Location inventory context` |
| `PlayerOffline` | 清空 | `Player offline` |

### 12.3 加分流程

`AddShipEvidence` 的流程：

1. 先按当前时间调用 `DecayShipInference`，把旧分数衰减到现在。
2. 判断这次证据是否指向不同飞船或不同实例 ID。
3. 如果当前飞船来自频道锁定，弱证据和控制上下文不能替换它；只有新的频道进入、对应频道离开、离线或明确清船事件可以打破。
4. 如果是不同船或不同实例，且允许替换，当前飞船分数清零，并清除 `LastControlSeatLeftAt` 和频道锁定。
5. 判断是否在 5 分钟内再次看到同一 `ShipInstanceId`。
6. 更新 `Ship`、`ShipInstanceId`、`LastShipInstanceSeenAt`。
7. 如果这是飞船频道加入事件，设置 `ShipChannelMembershipConfirmed = true`，分数固定为 100。
8. 如果仍然没有有效飞船名，直接返回。
9. 新分数：

```text
ShipInferenceScore =
    min(100, 当前分数 + 事件基础分 + 同实例刷新奖励)
```

8. 根据新分数刷新 `ShipConfidence`。
9. 记录证据文本和证据时间。

### 12.4 飞船置信度阈值

| 分数区间 | 置信度 | UI 含义 |
| ---: | --- | --- |
| `>= 80` | `High` | 基本确认。 |
| `45 - 79` | `Medium` | 较可信，但可能需要后续确认。 |
| `15 - 44` | `Low` | 弱证据，UI 通常显示“可能在”。 |
| `< 15` | `None` | 证据过期，飞船变成 `Unknown`。 |

### 12.5 飞船衰减和频道锁定

每次 `RenderState()` 都会调用：

```text
_fleetState.RefreshShipInferences(DateTimeOffset.Now)
```

这个方法会遍历所有玩家，对飞船和地点分别衰减。

如果当前飞船来自飞船频道加入事件，`ShipChannelMembershipConfirmed = true`。这种状态不按普通飞船证据衰减，置信度保持 `High`，直到出现以下事件之一：

1. 同玩家进入另一艘飞船频道。
2. 离开当前飞船频道。
3. 玩家离线或游戏进程退出。
4. 强地点上下文要求清空飞船状态，例如地点 inventory。
5. 当前飞船属于单座小型战机且释放驾驶控制 token。

飞船衰减公式：

```text
elapsedMinutes = now - LastShipScoreUpdatedAt
decayPerMinute = 8 + (LastControlSeatLeftAt != null ? 10 : 0)
ShipInferenceScore = max(0, ShipInferenceScore - floor(elapsedMinutes * decayPerMinute))
```

对于没有频道锁定的飞船，如果玩家离开驾驶位已经超过 5 分钟，并且这 5 分钟内没有再次看到同一实例船信号，算法会把飞船分数压到低置信区间：

```text
ShipInferenceScore = min(ShipInferenceScore, 44)
ShipInferenceScore = max(ShipInferenceScore, 15)
```

这样做的意图是：对多 crew 船，离开驾驶位不等于离开飞船，所以不能立刻清空；但长时间没有同实例信号，也不能继续保持中高置信。对配置在单座战机规则里的船，`ClearDriver` 会直接清空飞船。

## 13. 地点推理算法

地点推理也使用最大 100 分的证据模型，但衰减更慢。

### 13.1 地点证据常量

| 常量 | 值 | 含义 |
| --- | --- | --- |
| `MaxLocationInferenceScore` | 100 | 地点证据最高分。 |
| `LocationScoreDecayPerMinute` | 每分钟 4 分 | 地点证据衰减速度。 |

### 13.2 地点事件基础分

| 来源 | 分数 | 证据说明 |
| --- | ---: | --- |
| `RequestLocationInventory` | 95 | `Location inventory context` |
| `PLAYER_LOCATION` | 90 | `Explicit player location` |
| `Calculate Route` 起点地点 | 60 | `Quantum route start location` |
| `Quantum Drive Arrived` 无目标辅助时 | 45 | `Quantum arrival` |
| `Quantum Drive Arrived` 有导航目标时 | 至少 85 | `Quantum arrival target` |
| 远端成员 High | 85 | `Fleet member sync` 或 `Network relay` |
| 远端成员 Medium | 55 | `Fleet member sync` 或 `Network relay` |
| 远端成员 Low | 20 | `Fleet member sync` 或 `Network relay` |
| 远端成员未知置信度 | 15 | `Fleet member sync` 或 `Network relay` |

### 13.3 加分流程

`AddLocationEvidence` 的流程：

1. 如果地点为空或分数小于等于 0，忽略。
2. 先调用 `DecayLocationInference`，把旧地点分数衰减到当前时间。
3. 如果新地点和当前地点不同，地点分数清零。
4. 设置 `Location = location`。
5. 新分数：

```text
LocationInferenceScore = min(100, 当前分数 + 事件分数)
```

6. 根据分数刷新地点置信度。
7. 记录地点证据文本和时间。

### 13.4 地点置信度阈值

地点置信度阈值和飞船相同：

| 分数区间 | 置信度 | UI 含义 |
| ---: | --- | --- |
| `>= 80` | `High` | 地点基本确认。 |
| `45 - 79` | `Medium` | 可能在该地点。 |
| `15 - 44` | `Low` | 可能已经离开该地点。 |
| `< 15` | `None` | 地点变成 `Unknown`。 |

### 13.5 地点衰减

地点衰减公式：

```text
elapsedMinutes = now - LastLocationScoreUpdatedAt
LocationInferenceScore =
    max(0, LocationInferenceScore - floor(elapsedMinutes * 4))
```

地点比飞船衰减慢，因为地点本身变化通常少于飞船控制上下文变化。

## 14. 导航目标和量子抵达

导航目标是地点推理中的关键辅助状态。

### 14.1 设置导航目标

当解析到 `PlayerNavigationTargetChanged`：

1. `player.NavigationTarget = fleetEvent.NavigationTarget`。
2. 如果事件里带有起点地点，并且玩家当前地点未知或等于该起点，则给这个起点地点加分。
3. 用路线日志中的飞船上下文给飞船加 45 分。

### 14.2 抵达目标

当解析到量子抵达日志时，解析器只能给出占位地点：

```text
Arrived - awaiting location confirmation
```

状态机随后判断：

1. 如果玩家有已知 `NavigationTarget`，把地点替换为该目标。
2. 把地点分数提升到至少 85。
3. 证据改成 `Quantum arrival target`。
4. 抵达处理完成后，把 `NavigationTarget` 重置为 `None`。

因此，算法不是单靠“抵达”日志识别地点，而是用“先前设置的目标 + 抵达事件”组合推断当前位置。

## 15. 服务器分线辅助解析

服务器分线不进入 `FleetState`，但同样从 `Game.log` 行解析。

### 15.1 匹配规则

桌面端支持三类 shard 识别：

| 正则 | 示例语义 |
| --- | --- |
| `JoinPuShardRegex` | `<Join PU> ... shard[...]` |
| `UpdateShardIdRegex` | `<Update Shard Id> New Shard Id: ...` |
| `GenericGameServerShardRegex` | 包含 `pub_...` 且附近有 `shard/server/hub` 字样。 |

同时支持两类退出/清空：

| 正则 | 语义 |
| --- | --- |
| `GameServerDisconnectRegex` | SC 默认规则下的玩家主动断开或远端断开。 |
| `GameServerReturnedToFrontendRegex` | 返回前端，且之前已有服务器信息时清空。 |

### 15.2 区域映射

`MapGameServerRegion` 通过 shard 字符串包含关系映射区域：

| shard 片段 | 区域 |
| --- | --- |
| `use`, `usw`, `_us`, `pub_us` | 美服 |
| `eu` | 欧服 |
| `aus`, `_au`, `oce` | 澳服 |
| `asia`, `apse`, `_ap`, `sg`, `jp`, `hk` | 亚服 |
| 其他 | 未知 |

### 15.3 启动后回扫

实时监听启动后，桌面端还会异步执行一次 `RefreshGameServerFromLogSnapshotAfterStartAsync`：

1. 如果游戏进程未运行，服务器信息保持隐藏或清空。
2. 如果游戏进程运行，则从当前 `Game.log` 全量扫描最近一次 shard 或 logout 记录。
3. 如果最近是 logout，则清空服务器信息。
4. 如果最近是 shard，则更新 `_gameServerShard`、`_gameServerRegion`、`_gameServerObservedAtUtc`。

这条回扫只负责服务器信息，不改变飞船/地点证据。

## 16. UI 渲染如何消费状态

`RenderState()` 是状态到界面的主要出口：

1. 如果已有本地玩家名，用 `_isGameProcessRunning` 修正本地玩家在线状态。
2. 调用 `_fleetState.RefreshShipInferences(now)`，触发飞船和地点衰减。
3. 遍历 `_fleetState.Players` 生成 `PlayerRow`。
4. 对非本地玩家，如果存在 `_networkSnapshots`，用远端快照覆盖显示用的飞船、地点和置信度。
5. 飞船名先通过 `ShipNameLocalizer.ResolveCode` 统一成数据库代码，再通过 `ShipNameLocalizer.DisplayName` 本地化。
6. 地点通过 `LocationNameLocalizer` 本地化。
7. 刷新成员列表、舰队 Header、小队、Overlay 和右侧面板。

UI 文案会根据置信度变化：

| 状态 | UI 倾向 |
| --- | --- |
| 飞船 High/Medium | `飞船：...` |
| 飞船 Low | `可能在：...` |
| 地点 High | `地点：...` |
| 地点 Medium | `可能在：...` |
| 地点 Low | `可能离开：...` |
| None/Unknown | 显示未知。 |

## 17. 网络同步如何接入同一算法

本地状态上传和远端状态合并也复用同一套推理模型。

### 17.1 本地上传

`PushLocalSnapshotAsync` 会从当前本地 `PlayerRow` 构造 `NetworkPlayerSnapshot`，字段包括：

1. 玩家名和 callsign。
2. 舰队名和小队名。
3. 是否在线。
4. 原始飞船和飞船置信度。
5. 原始地点和地点置信度。
6. 更新时间。
7. 头像、机库共享状态和可见性范围。

上传前会应用隐私设置：

1. 私密范围不上传共享状态。
2. 游戏未运行时可隐藏在线状态。
3. 可分别关闭在线、飞船、地点同步。
4. 可隐藏低置信地点。
5. 可按设置移除服务器信息。

### 17.2 远端成员快照合并

远端 `NetworkPlayerSnapshot` 进入 `ApplyNetworkSnapshot`：

1. 忽略空玩家名和本地玩家自己的远端回声。
2. 如果当前未加入舰队，移除该网络快照。
3. 记录成员加入/离开/离线等舰队事件日志。
4. 如果玩家不属于当前舰队，停止应用到状态机。
5. 先用 `PlayerOnline` 或 `PlayerOffline` 更新在线状态。
6. 如果远端有飞船，用 `PlayerShipControlSignal` 写入低权重飞船证据。
7. 如果远端有地点，用 `PlayerLocationChanged` 写入地点证据，分数由远端置信度转换。

也就是说，远端状态不是直接覆盖 `FleetState` 的所有字段，而是转换为事件后进入状态机。这样本地日志、远端同步和舰队成员快照最终都走同一套证据衰减逻辑。

### 17.3 舰队目录快照

`NetworkFleetSnapshot` 中的成员列表也会经 `ApplyFleetMemberSnapshotToState` 转成事件：

1. 成员在线状态转成 `PlayerOnline` 或 `PlayerOffline`。
2. 成员飞船转成 `PlayerShipControlSignal`。
3. 成员地点转成 `PlayerLocationChanged`。

这样从舰队目录拉回来的成员状态，也能被本地推理模型吸收。

## 18. 本地缓存和恢复

桌面配置 `DesktopAppConfig` 保存：

1. `LogPath`
2. `PlayerName`
3. `PlayerId`
4. 账号、网络、Overlay 配置
5. `FleetStateJson`

`FleetStateJson` 主要缓存舰队资料、小队、任务、行动计划、事件日志、权限等业务状态。注意：当前核心的 `FleetState` 玩家推理分数本身没有完整序列化进这个 JSON，启动时玩家实时状态主要依赖：

1. `Game.log` 尾部回放。
2. 网络快照拉取。
3. 游戏进程检测。
4. 已保存的玩家名和玩家 ID。

这也是为什么启动尾部回放很重要，它负责恢复最近的飞船和地点证据。

## 19. 算法示例

### 19.1 进入飞船

日志：

```text
<SHUDEvent_OnNotification> Added notification "... joined ... channel 'AEGS_Sabre : PlayerA'"
```

解析：

```text
Type = PlayerEnteredShip
Player = LocalPlayer
Ship = AEGS_Sabre
ShipOwner = PlayerA
```

桌面端如果已知本地玩家名为 `PlayerA`，会把 `LocalPlayer` 替换为 `PlayerA`。

状态变化：

```text
Ship = AEGS_Sabre
ShipInferenceScore = 100
ShipConfidence = High
Evidence = Ship channel joined
Online = true
ShipChannelMembershipConfirmed = true
```

### 19.2 进入驾驶位

日志：

```text
SetDriver: ... Local client node ... 'AEGS_Sabre_123456'
```

解析：

```text
Type = PlayerControllingShip
Player = LocalPlayer
Ship = AEGS_Sabre
ShipInstanceId = 123456
```

状态变化：

```text
ShipInferenceScore += 90
ShipInstanceId = 123456
LastControlSeatLeftAt = null
ShipConfidence = High
Evidence = Vehicle control token
```

如果 5 分钟内再次看到同一 `ShipInstanceId`，额外加 25 分刷新奖励。

### 19.3 离开驾驶位但未离船

日志：

```text
ClearDriver: ... Local client node ... 'AEGS_Sabre_123456'
```

状态变化：

```text
ShipInferenceScore += 20
LastControlSeatLeftAt = now
Evidence = Left control seat; ship not confirmed left
```

这是多 crew 船或未配置为单座战机时的行为。之后每分钟会按 `8 + 10 = 18` 分衰减。超过 5 分钟且没有再看到同一实例船信号时，分数会被压到低置信区间，但不会立刻清空飞船。

如果当前船命中单座小型战机规则，例如 `ANVL_Arrow`，同样的 `ClearDriver` 会直接清空飞船：

```text
Ship = Unknown
ShipConfidence = None
Evidence = Single-seat control token released
```

### 19.4 设置导航并抵达

先出现路线日志：

```text
<Calculate Route> ... Projected Start Location is MIC_L1 for route to destination ARC_L1
```

状态变化：

```text
NavigationTarget = ARC_L1
Location = MIC_L1
LocationInferenceScore += 60
ShipInferenceScore += 45
```

随后出现抵达日志：

```text
<Quantum Drive Arrived - Arrived at Final Destination> ... OnQuantumDriveArrived
```

状态机发现有 `NavigationTarget = ARC_L1`，于是：

```text
Location = ARC_L1
LocationInferenceScore = max(current + score, 至少 85)
LocationConfidence = High
NavigationTarget = None
```

## 20. 当前边界和注意点

1. `GameLogWatcher` 使用 100ms 轮询，没有重入锁。正常日志量下问题不大；如果 `_onLine` 长时间阻塞，理论上可能出现定时器重入风险。桌面端回调会投递到 UI 线程，但读取器本身仍由 `System.Threading.Timer` 驱动。
2. `GameLogWatcher` 捕获并吞掉读取异常，应用不会因为临时文件占用崩溃，但诊断信息也会丢失。后续如果要排查用户机器上的日志读取问题，可以增加可选诊断日志。
3. 启动时先尾部回放，再创建实时 watcher。两者之间极短窗口内追加的日志，当前实现可能不会被回放到。通常影响很小，但如果要做到严格无丢行，需要把 watcher 的初始位置和回放窗口统一设计。
4. `StreamReader.ReadLine()` 在 EOF 遇到未换行的半行时也可能返回内容。当前算法假设 Game.log 按完整行写入。若未来遇到半行日志，可在 watcher 中缓存未终止行。
5. 正则解析是“先匹配先返回”。新增规则时要注意顺序，避免泛化规则抢先匹配具体规则。
6. `ShipOwner` 已被事件模型保留，但状态机暂未使用。后续如果要识别“本地玩家正在某个玩家拥有的船上”，可以把该字段接入 UI 或成员关系逻辑。
7. 飞船和地点分数是经验权重，不是概率。`High/Medium/Low` 是可解释等级，不应理解为严格统计置信度。
8. 远端快照进入 `FleetState` 时会被转换为低/中权重证据；非本地玩家的显示层还会直接使用 `_networkSnapshots` 覆盖展示字段，所以状态机和 UI 展示之间存在一层显示优先级。
9. `Game.log` 中不同版本 Star Citizen 的文本格式可能变化，解析规则需要持续用真实样本校准。
10. 单座小型战机的 `ClearDriver` 清船规则目前用保守的船名 token 表实现，后续应根据真实样本继续增删。

## 21. 调试入口

排查日志监听问题时建议按这个顺序看：

1. `LogPathBox` 和个人面板中的最近读取时间，确认 watcher 是否在读行。
2. `MainWindow.ApplyLine`，确认行是否进入服务器辅助解析和事件解析。
3. `RegexLogEventParser.TryParse`，确认是否命中规则。
4. `FleetState.Apply`，确认事件是否正确改变玩家状态。
5. `FleetState.RefreshShipInferences`，确认是否被衰减清空。
6. `RenderState`，确认状态是否被 UI/Overlay 显示层覆盖。
7. `PushLocalSnapshotAsync` 和 `ApplyNetworkSnapshot`，确认网络同步是否按隐私设置发布或合并状态。

正则和状态机行为应通过 `StarBridge.Core.Tests` 与 `StarBridge.Desktop.Tests` 中的回归用例验证，避免维护与正式应用行为分离的调试入口。

## 22. 设计意图总结

当前 Game.log 监听算法的重点是稳健性和可解释性：

1. 读取层尽量不中断，不依赖文件系统事件。
2. 解析层把真实日志和测试格式统一成 `FleetEvent`。
3. 状态层用证据分、置信度和衰减表达“不确定但有依据”的状态。
4. UI 层把低置信状态明确展示成“可能在/可能离开”，避免假装完全确定。
5. 网络层复用同一事件模型，让本地和远端成员状态可以在同一个推理系统里合并。

这套算法适合 Star Citizen 日志这种信号稀疏、格式多变、很多状态只能侧面推断的场景。

## Native Host 兼容期最近身份读取（2026-09-26）

`GameLogIdentityReader.ReadCurrent` 保持当前游戏进程、启动时间与安装路径约束。
独立的 `ReadRecent` 仅解析身份，不连接会话推断或事件 journal；游戏确认未运行时，
`GameLogRuntime.RecentDetectedHandle` 可从所选已有日志取得最近有效 Handle，供兼容期用户确认改名。

- 仍要求时间戳、完整 `nickname` / 非零 `playerGEID`、合法 Handle；沿用身份规则，不改变 FleetEvent 首匹配顺序。
- 按最大时间戳选择；同时间戳冲突拒绝。历史退出不会清空最近身份，但不能生成在线状态、当前服务器或位置。
- 沿用本地固定磁盘、最终文件句柄路径、严格 UTF-8、16 MiB 分段扫描、64 KiB 行限制；扫描未完成不公布结果。
- 身份格式损坏、未来时间、超长行或未完成尾行不能借旧值放行；文件轮换、截断、同长重写使缓存失效。
- 无需游戏再次启动。每次观察仍有十秒新鲜度约束；停用、账号变化、读取失败或进程状态未知均不复用历史值。
- 此输入只用于兼容期账号确认流程，不覆盖 SCM 身份，不迁移账号或机库，也不直接执行远端更新。

## Native 信息浮层的当前会话投影（2026-09-29）

- 继续复用 `RegexLogEventParser` 首匹配规则和 `FleetState`，不新增或调整日志匹配顺序。舰船频道加入日志的格式仍为 `You joined channel '船名 : 本机 Handle'`；同一次读取应同时生成进入舰船事件和当前舰船快照。
- `Player Selected Quantum Target - Local` 仅记录导航目的地；`Quantum Drive Arrived - Arrived at Final Destination` 使现有 Core 状态进入等待当前位置确认。Host 快照保留 `ArrivalPendingConfirmation` / `ArrivalTargetCode`，随后位置证据负责清除等待；目的地不能当已确认当前位置。
- 本机快照的两个到达字段标记 `JsonIgnore`，不会由快照直接扩大网络共享。接收端另沿主任务的房间／组织授权合同取得可选到达字段，保留现有地点共享权限；事件本身仍无历史地点正文。即使可选地点目录缺失，等待阶段也不能丢失；退出服务器仍清空会话。
- 房间和组织只在已授权集合中恰好有一个明确自身份时合入本机快照；房间目录须在进入 Native 前用认证账号标记自己。成员名不能作为该身份凭据。
- 本机地点变化走 Native 现有快照事件和显示开关，不依赖上传后回传；只有本机显示副本启用此门禁。同伴事件仍依赖其授权共享，初始化、重复刷新及来源切换仍使用现有基线规则。
- 回归入口：Host `--room-overlay-identity-only`、`--overlay-arrival-only`；Windows renderer `--local-self-only`。这些源码回归不能替代当前候选的游戏内验证。

## 本机信息浮层实时事件接线（2026-09-30）

- `GameLogRuntime → GameLogJournalBatch → LocalGameEventJournal` 的现有身份、完整读取和清空修订门禁保持。解析器顺序和日志规则不变；LocalGameOverlayEventSource 只订阅新接受的条目，不额外读取 Game.log 或重放历史。
- 本机游戏进程、服务器进出、舰船进出／驾驶位、生命事件直达 Native；同伴事件仍走授权 SharedActivityReceiver。本机地点继续沿唯一授权自身份快照变化与到达／确认合并，不由新端口再发一遍。
- LifeContext 与已呈现舰船名称／固定服务器区域仅作为活跃事件元数据传递，使用 JsonIgnore 保持原磁盘及网络格式。生命上下文来自 FleetEvent，不从标题字符串推断；区域不带 shard，舰船不带实例 ID。
- 本机通知按当前 generation、journal 清空修订、源生命周期和新鲜度检查；显示前仍检查浮层可见与类别开关。自己的网络回声须有稳定键及明确自身份才抑制；不同发布者相同事件 ID 不合并。
- 入口：Host `--local-game-overlay-only`，Native `--event-queue-audit-only`；补水计时到卡片为 `--continuous-play-only`。详细审计与下一候选现场要求见 [事件通路检查](information-overlay-issues/EVENT-AUDIT-2026-09-30.md)。

## 本次量子目标与历史地点分离（2026-09-30）

- FleetState 从尚未消费且一小时内的 NAV 取本次到达目标；到达后消费导航上下文。15秒内重复到达可保留原目标，但重复信号不延长窗口；后续无新目标到达不能沿用上一旅程。
- Native 当前地点行和到达事件使用本次目标＋待确认，缺目标仅显示待确认；本机快照保留最后确认地点作为历史，绝不把目标写成已确认位置。相同目标名称从待确认变为确认也需合并原卡。
- 接收端当前目标仅由同一授权成员集合提供，沿字段权限和稳定身份匹配；地点撤回／成员撤销清除卡片补充。默认回归包含 Core QuantumArrivalJourneyTests 与 Native OverlayArrivalSourceTests。

### 海伯利安成就抵达证据

海伯利安合约由任务标记的合约代码前缀 `Hockrow_FacilityDelve_P3MM` 识别。抵达时间取同一 MissionId 首次出现的 HUD 入队通知“任务完成：前往 玛瑙设施 …”或英文 “Objective Complete: Go to Onyx Facility …”；该通知可能省略 ObjectiveId。任务结束及合约完成仍以独立的终态日志为准。


### 合约完成上报

宿主识别 `MissionEnded` 的合约完成终态，按 `MissionId` 去重。完成上报无最短用时要求。完成时间不得早于接受时间，已知抵达时间须位于接受与完成之间，允许时间相同。闪击和疾行各自的用时上限仍为 90 分钟和 30 分钟。

### 飞行学校战斗试炼

任务标记的合约代码以 `GillysPilotSchool_Mission01` 至 `GillysPilotSchool_Mission08` 开头，版本后缀参与原始代码保留。试炼按合约完成终态和前置成就预判，目标撤销和 `completeRun` 不影响资格。毕业成就由服务端按八个关卡的完成记录确认。

## 本机已获得蓝图

Host 的 GameLogSessionTracker 在通用事件解析前独立调用 BlueprintReceipt，既有规则顺序不变。简繁体“已收到蓝图／已收到藍圖”仅检查紧邻的下一物理行，插行或续行名称不安全时保留合规首行，英文名留空。英文单行只认带有效时间戳的 <SHUDEvent_OnNotification> Added notification "Received Blueprint: 名称" [编号] to queue，大小写不敏感，允许多空白，名称取到闭合双引号，编号和任务字段可缺。显示、淡出、移除或单独的 <EM4>[蓝图]</EM4> 标记都不计入。实时与补录共用解析器，按账号内规范化名称键和通知编号去重，缺编号时按规范化名称键和时间去重。详见[本机已获得蓝图](BLUEPRINT_RECORDS_HOST.md)。

## 5.0 载具被毁致死的直接证据（2026-12-20）

5.0 日志里，本人所在载具被摧毁而死亡时，会写一行 `<[ActorState] Dead>`（`CSCActorControlStateDead::PrePhysicsUpdate`，`Actor '<Handle>' [id] ejected from zone '<飞船区>' … due to previous zone being in a destroyed vehicle with detached interior`）。5.0 起这类死亡常常没有尸体线索行，原有「尸体 + 解绑 + 重绑」推断会漏判。

`RegexLogEventParser` 现在把 Actor 名等于本机玩家名的这一行直接当作死亡确认（`PlayerDied`，时间取该行），同一次死亡周期只确认一次：之后的尸体、解绑、重绑路径照常产出重生，但不再发第二个死亡。别人的 Dead 行不产生事件。这行只覆盖「载具被毁致死」，不是所有死亡的通用信号，其它死亡仍走原有推断。依据：本机 613 份日志里的 34 行 Dead 全是本人，34/34 与该正则匹配。
