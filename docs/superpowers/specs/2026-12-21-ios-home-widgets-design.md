# iOS 主屏幕小组件设计

## Goal

在主屏幕提供两个小组件。日历小组件按当前月模式只读展示当月。待办小组件展示当天全部任务、未来 3 条、逾期 3 条，并允许在小组件里把任务标为完成或未完成。

## 已定范围

上次方案里的三处默认值按下面执行：

1. 大号月格子不画农历/节气行。日期、任务芯片、完成划线和 `+N` 保留。
2. 当天列表包含未开始、进行中、已完成，这样已完成的任务可以在小组件里改回未完成。已归档和待启动不进入小组件。
3. 中号待办只显示当天。未来 3 条和逾期 3 条只出现在大号。

## Behavior

### 日历小组件

- 永远显示本机时区里「今天」所在的那个月，小组件内不翻月。
- 周起始用账号 `weekStartsOn`，默认周一。星期头和月初空白与 `MonthScheduleView` 同一套规则。
- 月格子固定 6 行，行尾用空白格补齐，高度保持稳定。
- 中号和大号都画出当月日期格子；今天用红色实心圆。当天有任务时在日期下画一个点。样式接近系统「日历」小组件。
- 点某一天打开 App，并进入该日。日历小组件不做完成勾选。

### 待办小组件

- 人员范围跟随 App 里当前的 `schedule.todoPeopleFilter`，默认「全部」（`involvement=any`）。
- 当天顺序：未开始、进行中、已完成。取数时不传 `active_limit`。`completed_limit` 上限是 20，已完成列再用 `status=done` 分页补齐。快照里当天最多 50 条，超出的数量记为当天剩余。
- 未来：`GET /views/schedule/future?limit=3`，只保留服务端返回的前 3 条。
- 逾期：`GET /views/schedule/overdue?limit=3`，只保留前 3 条。
- 大号先排逾期，再排当天，再排未来。放不下的当天任务显示「还有 N 项」。
- 中号只排当天，放不下的同样显示「还有 N 项」。
- 每一行左侧是圆形勾选，右侧是标题和时间，样式接近系统「提醒事项」小组件。`todo` 或 `doing` 勾上后变为 `done`；其他状态点按后变为 `todo`。
- 点标题或「还有 N 项」打开 App 的待办，并定位到该任务（若有 id）。

### 空态与失败

- 未登录、会话失效、或设备重启后尚未首次解锁：月历仍画出当月格子并标出今天，待办显示「登录后查看待办」。点按打开 App。
- 已登录但当天没有待办：显示「暂无待办」。
- 网络失败：继续显示上次快照，底部显示更新时间。没有快照时显示「暂时无法更新」，月历格子仍要画出来。
- 勾选遇到 `version_conflict`：在这次 Intent 里重新拉取当天、未来、逾期，再画最新状态。
- 勾选的其他失败：把该行改回操作前的状态，并显示一行失败说明。

### 刷新

- App 在待办加载成功后只更新未来和逾期，并重载小组件。当天列表由小组件按今天重新拉取，不使用当前选中日的分页结果。月历加载成功后写入当月快照。任务状态变更先改快照里的对应行，再重载小组件。
- 退出登录或会话失效时清空快照并重载小组件。
- 小组件时间线先画快照。共享钥匙串里的 access token 仍有效时，再请求接口并覆盖快照。
- 下一次时间线重载取「30 分钟后」和「下一个本地零点」里更早的那个。按钮交互引起的重载由系统保证，不占每日预算。

## Non-goals

- 改锁屏 Live Activity 的只读行为，或给 Live Activity 加勾选
- 小号小组件、锁屏 accessory 小组件、控制中心控件
- 小组件内翻月、改人员筛选、展示待启动或已归档
- 小组件内编辑标题、优先级、删除
- Android
- WidgetKit 推送刷新

## Architecture

| 组件 | 职责 |
|------|------|
| `HomeWidgetSelection` | 纯函数：当天挑选与排序、未来/逾期截断、月格子压缩、完成状态切换 |
| `HomeWidgetSnapshot` | App Group 里的 Codable 快照与读写 |
| `SharedMobileSession` | 共享钥匙串、access token 落盘、跨进程刷新锁、最小刷新请求 |
| `HomeWidgetAPI` | 小组件用的三个 GET 和一个 PATCH |
| `ToggleTodoIntent` | 待办开关的 App Intent，App 与扩展都编译 |
| `HomeWidgetLink` | `timia://schedule/...` 解析 |
| `TimiaCalendarWidget` / `TimiaTodoWidget` | 主屏幕视图与时间线 |
| `TimiaWidgetBundle` | 继续包含 Live Activity，并注册上述两个 Widget |

数据流：

1. App 登录后把 API 地址、`weekStartsOn`、人员筛选写入 App Group。
2. App 或小组件用 `SharedMobileSession` 取得 access token。过期则在文件锁内刷新。
3. 快照优先写入 `group.online.timia.ios` 的 `home-widget-snapshot.json`。App Group 容器不可用时，改写入共享钥匙串，小组件仍能读到快照和 API 地址。
4. 时间线读取快照并渲染。开关的 `perform()` 先改快照，再 PATCH，返回前写回结果。

## 登录约束

- access token 有效期 15 分钟，现在只存在 `CredentialManager` 内存里。小组件要读到它，必须在共享钥匙串里保存 access token 和过期时间。
- refresh 会轮换 refresh token。另一个 `request_id` 重放旧 token 会把会话标成 `refresh_replay` 并作废。App 与小组件的刷新必须共用 App Group 文件锁；拿到锁后重新读钥匙串，token 仍有效就不再刷新。
- 现有钥匙串项在 App 自己的 access group 里。App 下次启动时把 refresh token、session id、installation id、设备私钥、pending refresh request id 拷进带 team prefix 的共享组，并删除旧组副本。退出登录时两组都删除登录凭据。
- 设备私钥保持 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`。

## 深链

- `timia://schedule/calendar?date=YYYY-MM-DD`
- `timia://schedule/todo` 或 `timia://schedule/todo?item={id}`
- `TimiaApp.onOpenURL` 先处理日程链接；不是日程链接时仍交给微信回调。

## 签名

`online.timia.ios` 与 `online.timia.ios.widget` 都要打开 App Group `group.online.timia.ios` 和 Keychain Sharing。两份 App Store 描述文件重做后，更新 GitHub secret `BUILD_PROVISION_PROFILE_BASE64` 与 `BUILD_PROVISION_PROFILE_WIDGET_BASE64`。模拟器构建可以 `CODE_SIGNING_ALLOWED=NO`。TestFlight 归档要等新描述文件就位。

## Testing

- `TimiaTests`：当天排序与 50 条上限、未来/逾期只留 3 条、月格子 6 行与 `+N`、状态切换、深链解析、刷新锁在 token 仍有效时跳过网络。
- 月格子周起始覆盖周一、周六、周日。锚点用 2026-10-14（周三）：周一 10-12、周六 10-10、周日 10-11。
- 本仓库的自动化环境没有 Xcode。计划里的 `xcodebuild` 在 Mac 上执行。
