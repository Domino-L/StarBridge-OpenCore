# 统一私聊桥协议补充（CX-074-DM-CORE-REF-1）

开启统一私聊时，`users.social` 复用好友列表的 Core 转换：只有关系为
`friend` 且 Core 好友的 `businessSubjectId` 与本机关系行匹配，才返回
Core 的 `chatTargetRef`、`conversationKey`。未匹配好友以及 `none`、
`incoming`、`outgoing` 等非好友的这两个字段均为 null，不泄露中继会话入口。

`directMessages.read`（历史）、`directMessages.markRead` 和
`directMessages.send` 遇到当前 Core 缓存未登记的标识，均在传输前返回
桥错误 `directMessages.not_migrated`，`retryable=false`。发送路径也返回桥错误，
不会伪装成发送结果里的 `unavailable` 或 `outcome_unknown`。

错误链路：`RequireCorePeer` → `AccountBridgeHostException`（稳定常量
`AccountBridgeStableErrors.DirectMessagesNotMigrated`）→ `WithUnifiedDirect`
原样传播 → `AccountBridgeDispatcher` 的错误信封 → `AccountBridgeRuntime` /
`CompositeBridgeDispatcher` → `BridgeWireCodec`。这些宿主桥层没有私聊错误码允许列表，
不需要另加映射；回归测试验证实际桥响应的 `error.code`。

`not_migrated` 只说明标识无法在当前 Core 缓存中解析，不保证服务端迁移状态。
404、消息序号不匹配等既有 `directMessages.target_changed` 分支保持原意。

Flutter 下一包需要接收并展示该错误码；本包只修改宿主和宿主测试，
当前 Flutter 的 `bridge_direct_messages.dart` 仍会把未识别桥错误映射为
`unavailable`。具体接入位置见本任务 result。
