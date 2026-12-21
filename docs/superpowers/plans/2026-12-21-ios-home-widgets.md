# iOS 主屏幕小组件 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在现有 `TimiaWidget` 扩展里增加日历小组件和待办小组件。日历只读展示当月；待办展示当天全部、未来 3 条、逾期 3 条，并可勾选完成或未完成。

**Architecture:** 纯挑选与月格子函数放在 `Timia/Core/HomeWidget/`，App、扩展、单测共用。App Group 保存快照。共享钥匙串保存 access token。App 与小组件在文件锁内刷新 15 分钟的 access token。待办开关是 App Intent，先改快照再 PATCH。

**Tech Stack:** SwiftUI、WidgetKit、App Intents、iOS 17、XcodeGen `project.yml`、现有 `/views/schedule/*` 与任务 PATCH。

## Global Constraints

- 部署目标 iOS 17.0，Swift 6.0。改 `project.yml` 后执行 `xcodegen generate`，不要手改 `.xcodeproj` 作为唯一来源；提交时 `project.pbxproj` 仍要与生成结果一致，因为 TestFlight CI 不跑 `xcodegen`。
- 颜色用 `TimiaTheme` 与 `TaskStatusPalette`。小组件扩展不要链接 HealthKit。
- 周起始用快照里的 `weekStartsOn`，通过 `timiaCalendar(weekStartsOn:)` 计算，不要读 `Calendar.current.firstWeekday`。
- 当天最多 50 条；未来 3 条；逾期 3 条。中号待办只显示当天。大号月格子不画农历行。
- 已归档、待启动不进入小组件。锁屏 Live Activity 保持只读。
- 本环境没有 Xcode 时，不要假装跑过 `xcodebuild`。在 Mac 上用下面的命令。
- 每个任务结束时提交一次。

验证命令（Mac）：

```bash
cd codes/mobile/ios
xcodegen generate
xcodebuild -project Timia.xcodeproj -scheme Timia \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 16' \
  -derivedDataPath /tmp/timia-ios-derived CODE_SIGNING_ALLOWED=NO test
```

若本机没有 iPhone 16，先运行 `xcrun simctl list devices available`，把 destination 换成列表里的一台 iPhone。

---

## File map

| 文件 | 职责 |
|------|------|
| `codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetSelection.swift` | 当天/未来/逾期挑选、状态切换、月格子 |
| `codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetSnapshot.swift` | 快照模型与 App Group 读写 |
| `codes/mobile/ios/Timia/Core/HomeWidget/SharedMobileSession.swift` | 共享钥匙串、token、刷新锁 |
| `codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetAPI.swift` | 小组件 GET/PATCH |
| `codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetLink.swift` | 深链解析 |
| `codes/mobile/ios/Timia/Core/HomeWidget/ToggleTodoIntent.swift` | 完成/未完成 Intent |
| `codes/mobile/ios/TimiaWidget/TimiaCalendarWidget.swift` | 日历时间线与视图 |
| `codes/mobile/ios/TimiaWidget/TimiaTodoWidget.swift` | 待办时间线与视图 |
| `codes/mobile/ios/TimiaWidget/TimiaLiveActivityWidget.swift` | Bundle 注册两个新 Widget |
| `codes/mobile/ios/TimiaTests/HomeWidgetSelectionTests.swift` | 挑选、月格子、状态切换 |
| `codes/mobile/ios/TimiaTests/HomeWidgetLinkTests.swift` | 深链 |
| `codes/mobile/ios/TimiaTests/SharedMobileSessionTests.swift` | token 仍有效时不刷新 |
| `codes/mobile/ios/project.yml` | 共享源文件、App Group、钥匙串组 |
| `codes/mobile/ios/Timia/Resources/Timia.entitlements` | App Group 与 Keychain Sharing |
| `codes/mobile/ios/TimiaWidget/TimiaWidget.entitlements` | 同上 |
| `codes/mobile/ios/Timia/Core/Auth/KeychainStore.swift` | 读写带上 access group；`install` 保存 access token |
| `codes/mobile/ios/Timia/App/AppSession.swift` | 启动时迁移钥匙串并写入 API 地址；退出时清快照 |
| `codes/mobile/ios/Timia/App/TimiaApp.swift` | 日程深链 |
| `codes/mobile/ios/Timia/Features/Schedule/ScheduleHomeView.swift` | 加载成功后写快照；响应深链 |
| `docs/ci-testflight.md` | 两个 App ID 的新 capability |
| `codes/mobile/ios/README.md` | 功能列表补上主屏幕小组件 |
| `.cursor/skills/timia-ios/SKILL.md` | 共享小组件源文件目录 |

---

### Task 1: 挑选、月格子、状态切换

**Files:**
- Create: `codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetSelection.swift`
- Create: `codes/mobile/ios/TimiaTests/HomeWidgetSelectionTests.swift`
- Modify: `codes/mobile/ios/project.yml`（TimiaWidget sources 增加该文件；TimiaTests 通过 `@testable import Timia` 使用 App 目标里的同一文件）

**Interfaces:**
- Produces:
  - `func homeWidgetTodayTasks(columns: [String: [ScheduleTask]], limit: Int = 50) -> (tasks: [ScheduleTask], overflow: Int)`
  - `func homeWidgetPrefix(_ tasks: [ScheduleTask], limit: Int) -> [ScheduleTask]`
  - `func nextHomeWidgetTodoStatus(_ status: String) -> String`
  - `struct HomeWidgetMonthCell: Equatable { let dayKey: String?; let dayNumber: Int?; let chipTitle: String?; let extraCount: Int; let isCompleted: Bool }`
  - `func homeWidgetMonthCells(year: Int, month: Int, weekStartsOn: Int, tasksByDay: [String: [ScheduleTask]], chipLimit: Int) -> [HomeWidgetMonthCell]`

- [ ] **Step 1: 写失败测试**

`ScheduleTask` 的成员初始化按 `APIModels.swift` 现有字段填写。测试文件：

```swift
import XCTest
@testable import Timia

final class HomeWidgetSelectionTests: XCTestCase {
    func testTodayKeepsTodoDoingDoneAndDropsArchived() {
        let columns = [
            "todo": [task("t1", status: "todo")],
            "doing": [task("d1", status: "doing")],
            "done": [task("c1", status: "done")],
            "archived": [task("a1", status: "archived")],
        ]
        let result = homeWidgetTodayTasks(columns: columns)
        XCTAssertEqual(result.tasks.map(\.id), ["t1", "d1", "c1"])
        XCTAssertEqual(result.overflow, 0)
    }

    func testTodayCapsAtFiftyAndReportsOverflow() {
        let todos = (0..<51).map { task("t\($0)", status: "todo") }
        let result = homeWidgetTodayTasks(columns: ["todo": todos])
        XCTAssertEqual(result.tasks.count, 50)
        XCTAssertEqual(result.overflow, 1)
        XCTAssertEqual(result.tasks.first?.id, "t0")
    }

    func testFutureAndOverdueKeepThree() {
        let items = (0..<5).map { task("f\($0)", status: "todo") }
        XCTAssertEqual(homeWidgetPrefix(items, limit: 3).map(\.id), ["f0", "f1", "f2"])
    }

    func testToggleStatus() {
        XCTAssertEqual(nextHomeWidgetTodoStatus("todo"), "done")
        XCTAssertEqual(nextHomeWidgetTodoStatus("doing"), "done")
        XCTAssertEqual(nextHomeWidgetTodoStatus("done"), "todo")
    }

    func testMonthGridIsSixRowsAndKeepsOneChip() {
        let cells = homeWidgetMonthCells(
            year: 2026,
            month: 10,
            weekStartsOn: 1,
            tasksByDay: [
                "2026-10-14": [
                    task("a", status: "todo", title: "韩国旅行日记"),
                    task("b", status: "done", title: "第二件"),
                ]
            ],
            chipLimit: 1
        )
        XCTAssertEqual(cells.count, 42)
        let day = cells.first { $0.dayKey == "2026-10-14" }
        XCTAssertEqual(day?.chipTitle, "韩国旅行…")
        XCTAssertEqual(day?.extraCount, 1)
        XCTAssertEqual(day?.isCompleted, false)
    }

    func testWeekStartMovesOctober2026() {
        // 2026-10-01 是周四。周一开头时前面 3 个空格；周六开头时前面 5 个；周日开头时前面 4 个。
        XCTAssertNil(homeWidgetMonthCells(year: 2026, month: 10, weekStartsOn: 1, tasksByDay: [:], chipLimit: 1)[2].dayNumber)
        XCTAssertEqual(homeWidgetMonthCells(year: 2026, month: 10, weekStartsOn: 1, tasksByDay: [:], chipLimit: 1)[3].dayNumber, 1)
        XCTAssertEqual(homeWidgetMonthCells(year: 2026, month: 10, weekStartsOn: 6, tasksByDay: [:], chipLimit: 0)[5].dayNumber, 1)
        XCTAssertEqual(homeWidgetMonthCells(year: 2026, month: 10, weekStartsOn: 7, tasksByDay: [:], chipLimit: 0)[4].dayNumber, 1)
    }
}

private func task(_ id: String, status: String, title: String = "任务") -> ScheduleTask {
    ScheduleTask(
        id: id,
        title: title,
        body: nil,
        color: "#64748B",
        status: status,
        priority: nil,
        startAt: nil,
        endAt: nil,
        completedAt: nil,
        details: nil,
        version: 1,
        createdBy: nil,
        assignee: nil,
        participants: nil,
        location: nil,
        workspaceId: "ws",
        workspaceName: "空间",
        projectId: "pj",
        projectName: "项目"
    )
}
```

- [ ] **Step 2: 跑测试，确认失败**

Run: 上面的 `xcodebuild ... test`，并加上 `-only-testing:TimiaTests/HomeWidgetSelectionTests`

Expected: FAIL，提示 `homeWidgetTodayTasks` 未定义。

- [ ] **Step 3: 写最小实现**

```swift
import Foundation

func homeWidgetTodayTasks(
    columns: [String: [ScheduleTask]],
    limit: Int = 50
) -> (tasks: [ScheduleTask], overflow: Int) {
    let ordered = ["todo", "doing", "done"].flatMap { columns[$0] ?? [] }
    let capped = Array(ordered.prefix(max(limit, 0)))
    return (capped, max(ordered.count - capped.count, 0))
}

func homeWidgetPrefix(_ tasks: [ScheduleTask], limit: Int) -> [ScheduleTask] {
    Array(tasks.prefix(max(limit, 0)))
}

func nextHomeWidgetTodoStatus(_ status: String) -> String {
    status == "todo" || status == "doing" ? "done" : "todo"
}

struct HomeWidgetMonthCell: Equatable {
    let dayKey: String?
    let dayNumber: Int?
    let chipTitle: String?
    let extraCount: Int
    let isCompleted: Bool
}

func homeWidgetMonthCells(
    year: Int,
    month: Int,
    weekStartsOn: Int,
    tasksByDay: [String: [ScheduleTask]],
    chipLimit: Int
) -> [HomeWidgetMonthCell] {
    let calendar = timiaCalendar(weekStartsOn: weekStartsOn)
    guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
          let dayCount = calendar.range(of: .day, in: .month, for: first)?.count else {
        return (0..<42).map { _ in
            HomeWidgetMonthCell(dayKey: nil, dayNumber: nil, chipTitle: nil, extraCount: 0, isCompleted: false)
        }
    }
    let leading = leadingWeekdayBlanks(for: first, calendar: calendar)
    return (0..<42).map { index in
        let dayNumber = index - leading + 1
        guard dayNumber >= 1, dayNumber <= dayCount else {
            return HomeWidgetMonthCell(dayKey: nil, dayNumber: nil, chipTitle: nil, extraCount: 0, isCompleted: false)
        }
        let key = String(format: "%04d-%02d-%02d", year, month, dayNumber)
        let tasks = tasksByDay[key] ?? []
        let chip = chipLimit > 0 ? tasks.first : nil
        return HomeWidgetMonthCell(
            dayKey: key,
            dayNumber: dayNumber,
            chipTitle: chip.map { monthTaskTitle($0.title) },
            extraCount: max(tasks.count - max(chipLimit, 0), 0),
            isCompleted: chip.map { isCalendarTaskCompleted($0.status) } ?? false
        )
    }
}
```

`monthTaskTitle` 在 `MonthDayLayout.swift`，`leadingWeekdayBlanks` 与 `timiaCalendar` 在 `CalendarWeekTitle.swift`，`isCalendarTaskCompleted` 在 `CalendarCompletedCardStyle.swift`。这三个文件都要列入 `TimiaWidget` 的 sources，否则扩展编不过。`CalendarWeekTitle.swift` 若还依赖别的类型，把被依赖的纯函数文件一并列入，不要把整个 `ScheduleHomeView.swift` 编进扩展。`TimiaWidget` 还要编入 `APIModels.swift`、`TimiaTheme.swift`、`SchedulePriorityAccent.swift` 和 `Assets.xcassets`，因为挑选函数使用 `ScheduleTask`，视图使用 `TimiaTheme.primary` 和 `AccentColor`。

- [ ] **Step 4: 再跑 `HomeWidgetSelectionTests`**

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetSelection.swift \
  codes/mobile/ios/TimiaTests/HomeWidgetSelectionTests.swift \
  codes/mobile/ios/project.yml codes/mobile/ios/Timia.xcodeproj
git commit -m "feat(ios): add home widget task selection and month grid"
```

---

### Task 2: 快照读写

**Files:**
- Create: `codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetSnapshot.swift`
- Modify: `codes/mobile/ios/project.yml`

**Interfaces:**
- Consumes: Task 1 的挑选函数
- Produces:
  - `struct HomeWidgetSnapshot: Codable, Equatable`
  - `enum HomeWidgetSnapshotStore`，`static let appGroupID = "group.online.timia.ios"`
  - `static func load() -> HomeWidgetSnapshot?`
  - `static func save(_ snapshot: HomeWidgetSnapshot)`
  - `static func clear()`
  - `static func saveAPIBaseURL(_ url: URL)`
  - `static func apiBaseURL() -> URL?`
  - `HomeWidgetSnapshot.signedOutPlaceholder`：`signedIn = false`，列表为空，`weekStartsOn = 1`

快照字段：

```swift
struct HomeWidgetTodo: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var status: String
    var version: Int
    var workspaceId: String
    var projectId: String
    var timeLabel: String
    var completedAt: String?
}

struct HomeWidgetSnapshot: Codable, Equatable {
    var updatedAt: Date
    var signedIn: Bool
    var weekStartsOn: Int
    var involvement: String
    var year: Int
    var month: Int
    var monthTasksByDay: [String: [HomeWidgetMonthTask]]
    var today: [HomeWidgetTodo]
    var todayOverflow: Int
    var future: [HomeWidgetTodo]
    var overdue: [HomeWidgetTodo]
    var lastError: String?
}

struct HomeWidgetMonthTask: Codable, Equatable {
    var id: String
    var title: String
    var status: String
    var priority: String?
}
```

- [ ] **Step 1: 写失败测试**，新文件 `HomeWidgetSnapshotTests.swift`：构造一份 snapshot，写入临时目录后读回相等；`clear` 后读回为 nil。Store 的读写函数接受目录参数，测试传入 `FileManager.default.temporaryDirectory`，不依赖未签名模拟器上的 App Group 容器。App 与小组件调用时不传目录，内部改用 App Group 容器。

- [ ] **Step 2: 跑测试，确认失败**

- [ ] **Step 3: 实现 store**

默认容器 URL：`FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: HomeWidgetSnapshotStore.appGroupID)`。文件名 `home-widget-snapshot.json`。API 地址写在 `UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID)` 的键 `homeWidget.apiBaseURL`。编解码用 `JSONEncoder`/`JSONDecoder`，日期用 `.iso8601`。`signedOutPlaceholder` 按上面的 Interfaces 实现。

- [ ] **Step 4: 测试通过后提交**

```bash
git commit -m "feat(ios): persist home widget snapshot in the app group"
```

---

### Task 3: 共享登录与刷新锁

**Files:**
- Create: `codes/mobile/ios/Timia/Core/HomeWidget/SharedMobileSession.swift`
- Create: `codes/mobile/ios/TimiaTests/SharedMobileSessionTests.swift`
- Modify: `codes/mobile/ios/Timia/Core/Auth/KeychainStore.swift`
- Modify: `codes/mobile/ios/Timia/Resources/Timia.entitlements`
- Modify: `codes/mobile/ios/TimiaWidget/TimiaWidget.entitlements`
- Modify: `codes/mobile/ios/project.yml`

**Interfaces:**
- Produces:
  - `enum SharedMobileSession`
  - `static func sharedAccessGroup() -> String?`：运行时读出 team prefix，拼成 `TEAMID.online.timia.ios.shared`。entitlements 写 `$(AppIdentifierPrefix)online.timia.ios.shared`。
  - `static func accessTokenIfFresh(now: Date = Date()) -> String?`
  - `static func saveAccessToken(_ token: String, expiresAt: Date)`
  - `static func withRefreshLock<T>(_ body: () async throws -> T) async throws -> T`
  - `static func migrateLegacyKeychainIfNeeded()`

- [ ] **Step 1: 写失败测试**

```swift
func testFreshTokenSkipsRefresh() {
    SharedMobileSession.saveAccessToken("token-1", expiresAt: Date().addingTimeInterval(120))
    XCTAssertEqual(SharedMobileSession.accessTokenIfFresh(), "token-1")
}

func testTokenInsideThirtySecondsIsStale() {
    SharedMobileSession.saveAccessToken("token-2", expiresAt: Date().addingTimeInterval(10))
    XCTAssertNil(SharedMobileSession.accessTokenIfFresh())
}
```

- [ ] **Step 2: 跑测试，确认失败**

- [ ] **Step 3: 实现**

`KeychainStore` 的每个 query 增加：

```swift
kSecAttrAccessGroup as String: SharedMobileSession.sharedAccessGroup()
```

`CredentialManager.install` 在保存 refresh token 之后调用 `SharedMobileSession.saveAccessToken(response.accessToken, expiresAt: Date().addingTimeInterval(TimeInterval(response.expiresIn)))`。

`accessTokenIfFresh`：过期时间距现在大于 30 秒才返回 token，与现有 `CredentialManager.refresh` 的 30 秒窗口一致。

`withRefreshLock`：在 App Group 容器创建 `refresh.lock`，`open` 后 `flock(fd, LOCK_EX)`，`defer { flock(fd, LOCK_UN); close(fd) }`。

`CredentialManager.refresh` 改为：

```swift
try await SharedMobileSession.withRefreshLock {
    // 拿到锁后重新从钥匙串读取 refresh token、session id、pending request id。
    // 若 SharedMobileSession.accessTokenIfFresh() 已有值，直接返回，不再请求。
    // 否则走现有 challenge + refresh。成功后 install，install 会写回共享钥匙串。
}
```

`migrateLegacyKeychainIfNeeded`：对每个现有 account，若共享组读不到、旧组 `TEAMID.online.timia.ios` 读得到，就写入共享组，并删除旧组里的副本。App 启动 `AppSession` 初始化时调用一次。退出登录时同时删除共享组和旧组里的 refresh token、session id、pending request id 和 access token。

entitlements：

```xml
<key>com.apple.security.application-groups</key>
<array>
    <string>group.online.timia.ios</string>
</array>
<key>keychain-access-groups</key>
<array>
    <string>$(AppIdentifierPrefix)online.timia.ios.shared</string>
</array>
```

App 的 entitlements 保留 HealthKit 与 `aps-environment`。Widget 的 entitlements 只加这两项。

`project.yml` 两个 target 都加上：

```yaml
entitlements:
  path: Timia/Resources/Timia.entitlements
  properties:
    com.apple.security.application-groups:
      - group.online.timia.ios
    keychain-access-groups:
      - $(AppIdentifierPrefix)online.timia.ios.shared
```

Widget 用自己的 entitlements 路径。若 XcodeGen 的 entitlements.properties 会覆盖文件，以生成后的 entitlements 文件内容为准，并提交该文件。

- [ ] **Step 4: 测试通过。再跑一次现有登录相关测试，确认 `TimiaTests` 仍能编译。**

- [ ] **Step 5: Commit**

```bash
git commit -m "feat(ios): share mobile session with the widget extension"
```

---

### Task 4: 小组件网络与时间线数据

**Files:**
- Create: `codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetAPI.swift`
- Modify: `codes/mobile/ios/project.yml`

**Interfaces:**
- Consumes: `SharedMobileSession`、`HomeWidgetSnapshotStore`、Task 1 挑选函数
- Produces: `enum HomeWidgetAPI { static func refreshSnapshot() async -> HomeWidgetSnapshot }`

- [ ] **Step 1: 实现 `refreshSnapshot`**

行为按这个顺序，不要另加接口：

1. `load()` 得到旧快照。
2. `apiBaseURL()` 为空或 `accessTokenIfFresh()` 为空且刷新失败：返回旧快照；没有旧快照则返回 `signedIn: false` 的空快照。
3. token 将在 30 秒内过期时，在 `withRefreshLock` 内走与 App 相同的 refresh。刷新前写入 pending request id，失败重试时复用同一个 id。刷新成功后把轮换后的 refresh token、session id、access token 和过期时间写回共享钥匙串，再删除 pending request id。刷新实现放在 `SharedMobileSession`，请求路径与 `CredentialManager.performRefresh` 相同：`POST /auth/mobile/token/refresh/challenge`，然后 `POST /auth/mobile/token/refresh`。签名消息与现有代码一致：

```swift
[
    "timia-mobile-refresh",
    challenge.challengeId,
    challenge.nonce,
    installationID,
    sessionID,
    requestID,
    sha256(refreshToken)
].joined(separator: "\n")
```

4. 并行请求：
   - `GET /views/schedule/calendar?scope=me&view=month&anchor=今天&timezone=当前时区`
   - `GET /views/schedule/swimlane?scope=me&anchor=今天&timezone=...&involvement=快照或默认 any&completed_limit=20`（不传 `active_limit`）。若 `has_more.done` 且当天尚未凑满 50 条，继续用 `status=done&limit=20&offset=` 分页。
   - `GET /views/schedule/future?scope=me&timezone=...&involvement=...&limit=3&offset=0`
   - `GET /views/schedule/overdue?scope=me&timezone=...&involvement=...&limit=3&offset=0`
5. 用 Task 1 的函数生成 `today`、`future`、`overdue`。月任务按 `ScheduleHomeView.taskMap` 的同样规则从 `weeks` 收成 `monthTasksByDay`：某天的任务是该周 `segments` 里覆盖该列的 `item`，按 `lane` 排序。
6. `timeLabel`：有 `startAt` 时用 `HH:mm`；逾期和未来带上 `M月d日`。解析失败时 `timeLabel` 为空字符串。
7. 任一步失败：保留旧快照，把 `lastError` 设为错误文案，`updatedAt` 不变。
8. 成功：`lastError = nil`，`save` 后返回新快照。

JSON 解码使用 `convertFromSnakeCase`，与 `APIClient` 一致。

- [ ] **Step 2: 把月任务归并抽成可测函数并补一条测试**

```swift
func homeWidgetMonthTasks(from weeks: [CalendarWeek]) -> [String: [ScheduleTask]]
```

测试：一周里 `colStart = 1`、`colSpan = 2` 的任务出现在该周前两天，且不出现在第三天。

- [ ] **Step 3: Commit**

```bash
git commit -m "feat(ios): refresh home widget snapshot from schedule views"
```

---

### Task 5: 日历小组件

**Files:**
- Create: `codes/mobile/ios/TimiaWidget/TimiaCalendarWidget.swift`
- Modify: `codes/mobile/ios/TimiaWidget/TimiaLiveActivityWidget.swift`

**Interfaces:**
- Consumes: `HomeWidgetAPI.refreshSnapshot()`、`homeWidgetMonthCells`、`HomeWidgetSnapshot.monthScheduleTasks()`
- Produces: Widget kind `TimiaCalendarWidget`

- [ ] **Step 1: 实现 TimelineProvider**

```swift
struct HomeWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: HomeWidgetSnapshot
}

struct HomeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HomeWidgetEntry {
        HomeWidgetEntry(date: Date(), snapshot: .signedOutPlaceholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeWidgetEntry) -> Void) {
        completion(HomeWidgetEntry(date: Date(), snapshot: HomeWidgetSnapshotStore.load() ?? .signedOutPlaceholder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeWidgetEntry>) -> Void) {
        Task {
            let snapshot = await HomeWidgetAPI.refreshSnapshot()
            let next = HomeWidgetReload.nextDate(after: Date())
            completion(Timeline(entries: [HomeWidgetEntry(date: Date(), snapshot: snapshot)], policy: .after(next)))
        }
    }
}
```

`HomeWidgetReload.nextDate` 放在 `HomeWidgetSnapshot.swift`：返回 `min(now + 30 分钟, 下一个本地零点)`。给它一条单测：2026-10-14 23:50 时，下一次是 2026-10-15 00:00。

- [ ] **Step 2: 实现视图**

`StaticConfiguration(kind: "TimiaCalendarWidget", provider: HomeWidgetProvider())`。`supportedFamilies([.systemMedium, .systemLarge])`。

大号 `chipLimit: 1`，中号 `chipLimit: 0`。渲染前用 `snapshot.monthScheduleTasks()` 把 `monthTasksByDay` 转成 `homeWidgetMonthCells` 需要的 `[String: [ScheduleTask]]`。中号在 `tasksByDay[key]` 非空时，于日期下画 4pt 圆点，颜色 `TimiaTheme.primary`。

每天用 `Link(destination:)`，URL 为 `timia://schedule/calendar?date=\(dayKey)`。未登录时整卡 `widgetURL(URL(string: "timia://schedule/calendar")!)`，文案「打开 Timia」。

使用 `containerBackground(for: .widget) { TimiaTheme.canvas }`。

- [ ] **Step 3: 注册到 Bundle**

```swift
var body: some Widget {
    TimiaLiveActivityWidget()
    TimiaCalendarWidget()
    TimiaTodoWidget()
}
```

`TimiaTodoWidget` 在 Task 6 加上。本任务若先提交，Bundle 暂时只加日历，Task 6 再加待办。

- [ ] **Step 4: Mac 上 build 通过后提交**

```bash
git commit -m "feat(ios): add read-only month calendar widget"
```

---

### Task 6: 待办小组件（先只读）

**Files:**
- Create: `codes/mobile/ios/TimiaWidget/TimiaTodoWidget.swift`
- Modify: `codes/mobile/ios/TimiaWidget/TimiaLiveActivityWidget.swift`

- [ ] **Step 1: 实现视图**

Kind `TimiaTodoWidget`，family 为 medium 与 large。与日历共用 `HomeWidgetProvider`。

中号只渲染 `snapshot.today`。大号顺序：逾期、未来、当天。每行先只显示标题和时间，开关在 Task 7 加上。

可见行数用固定上限，避免小组件里做测量循环：中号当天最多 6 行；大号逾期最多 3、未来最多 3、当天最多 4。超出部分显示「还有 N 项」，N 为未显示条数加上 `todayOverflow`（仅当天这一段计入 overflow）。

行的 `Link` 指向 `timia://schedule/todo?item=\(id)`。「还有 N 项」指向 `timia://schedule/todo`。

- [ ] **Step 2: Build 通过后提交**

```bash
git commit -m "feat(ios): add read-only todo home widget"
```

---

### Task 7: 待办开关

**Files:**
- Create: `codes/mobile/ios/Timia/Core/HomeWidget/ToggleTodoIntent.swift`
- Modify: `codes/mobile/ios/TimiaWidget/TimiaTodoWidget.swift`
- Modify: `codes/mobile/ios/project.yml`（Intent 同时列入 App 与 Widget sources）

**Interfaces:**
- Produces: `struct ToggleTodoIntent: AppIntent`

- [ ] **Step 1: 实现 Intent**

```swift
struct ToggleTodoIntent: AppIntent {
    static var title: LocalizedStringResource = "切换待办完成状态"

    @Parameter(title: "任务")
    var taskID: String

    init() {}

    init(taskID: String) {
        self.taskID = taskID
    }

    func perform() async throws -> some IntentResult {
        await HomeWidgetAPI.toggle(taskID: taskID)
        return .result()
    }
}
```

`HomeWidgetAPI.toggle`：

1. 从快照的 `today + future + overdue` 找到该 id。找不到就 `refreshSnapshot()` 后再找一次。
2. 记下旧 status。新 status 为 `nextHomeWidgetTodoStatus(old)`。`done` 时 `completedAt` 为当前 ISO8601，否则为 nil。
3. 先把快照里该任务改成新状态并 `save`。
4. `PATCH /workspaces/{workspaceId}/projects/{projectId}/items/{id}`，body 为 `version`、`status`、`completedAt`，字段名 snake_case。
5. 成功后用响应里的 `version`、`status`、`completedAt` 写回快照。
6. 失败且错误文案为 `version_conflict`：调用 `refreshSnapshot()`。
7. 其他失败：把该任务恢复为旧 status，`lastError` 设为「未能更新」，再 `save`。

- [ ] **Step 2: 行内改用 Toggle**

```swift
Toggle(isOn: todo.status == "done", intent: ToggleTodoIntent(taskID: todo.id)) {
    Text(todo.title)
}
.toggleStyle(.button)
```

`isOn` 只反映快照。`Toggle` 会先乐观更新，所以 `perform()` 必须在返回前把快照写成服务端结果或回滚结果。

- [ ] **Step 3: 给 `nextHomeWidgetTodoStatus` 的测试保持通过。Build 通过后提交。**

```bash
git commit -m "feat(ios): toggle todo completion from the home widget"
```

---

### Task 8: App 写快照、退出清理、深链

**Files:**
- Create: `codes/mobile/ios/Timia/Core/HomeWidget/HomeWidgetLink.swift`
- Create: `codes/mobile/ios/TimiaTests/HomeWidgetLinkTests.swift`
- Modify: `codes/mobile/ios/Timia/App/TimiaApp.swift`
- Modify: `codes/mobile/ios/Timia/App/AppSession.swift`
- Modify: `codes/mobile/ios/Timia/Features/Schedule/ScheduleHomeView.swift`
- Modify: `codes/mobile/ios/Timia/App/MainTabView.swift`（把待处理的深链传给 `ScheduleHomeView`）

**Interfaces:**
- Produces:

```swift
enum HomeWidgetLink: Equatable {
    case calendar(dayKey: String?)
    case todo(itemID: String?)

    static func parse(_ url: URL) -> HomeWidgetLink?
}
```

- [ ] **Step 1: 写失败测试**

```swift
func testParsesCalendarAndTodoLinks() {
    XCTAssertEqual(
        HomeWidgetLink.parse(URL(string: "timia://schedule/calendar?date=2026-10-14")!),
        .calendar(dayKey: "2026-10-14")
    )
    XCTAssertEqual(
        HomeWidgetLink.parse(URL(string: "timia://schedule/todo?item=abc")!),
        .todo(itemID: "abc")
    )
    XCTAssertNil(HomeWidgetLink.parse(URL(string: "timia://wechat")!))
}
```

- [ ] **Step 2: 实现 parse**

`scheme == "timia"` 且 `host == "schedule"`。path 为 `/calendar` 或 `/todo`。其他 URL 返回 nil。

- [ ] **Step 3: 接入 App**

`TimiaApp.onOpenURL`：

```swift
.onOpenURL { url in
    if let link = HomeWidgetLink.parse(url) {
        session.pendingHomeWidgetLink = link
    } else {
        WeChatSceneRouter.open(url: url)
    }
}
```

`ScheduleHomeView` 在出现时以及 `pendingHomeWidgetLink` 变化时：calendar 则 `contentMode = .calendar`、`range = .month` 或日视图并 `selectDate`；todo 则 `contentMode = .todo`。有 `itemID` 时打开对应任务编辑页（沿用现有 `selectedTask`）。处理完后把 pending 清空。

`loadTodo` 成功且仍是当前日期与筛选时，只把 `futureTasks`、`overdueTasks`、`user.weekStartsOn`、`todoPeopleFilter.involvementQueryValue` 写进快照。当天列表不使用 `todoColumns`，因为那是 `selectedDate` 的分页结果。随后重载小组件，由小组件按今天重新拉取当天列表：

```swift
WidgetCenter.shared.reloadTimelines(ofKind: "TimiaCalendarWidget")
WidgetCenter.shared.reloadTimelines(ofKind: "TimiaTodoWidget")
```

月历加载成功时，只在当月 `cachedMonthWeeks` 已有数据时写入月格子。`updateTodoTaskStatus` 成功后先改快照里的对应任务，再重载小组件。

`AppSession` 初始化时：`SharedMobileSession.migrateLegacyKeychainIfNeeded()`，`HomeWidgetSnapshotStore.saveAPIBaseURL(baseURL)`。

`signOut` 与 `invalidateSession`：`HomeWidgetSnapshotStore.clear()`，并 reload 两个 kind。共享组和旧组里的 access token、refresh token、session id 一并删除。

- [ ] **Step 4: 测试与 build 通过后提交**

```bash
git commit -m "feat(ios): publish widget snapshots and open schedule links"
```

---

### Task 9: 文档与签名说明

**Files:**
- Modify: `docs/ci-testflight.md`
- Modify: `codes/mobile/ios/README.md`
- Modify: `.cursor/skills/timia-ios/SKILL.md`

- [ ] **Step 1: 更新文档**

`docs/ci-testflight.md` 写明：两个 App ID 都要启用 App Group `group.online.timia.ios` 和 Keychain Sharing；描述文件更新后替换两个 `BUILD_PROVISION_PROFILE_*` secret。在新描述文件就位前，不要把这次改动推上会触发 TestFlight 的 `main`。

`codes/mobile/ios/README.md` 功能列表增加：主屏幕日历小组件（当月只读）和待办小组件（当天、未来 3、逾期 3，可勾选）。

`.cursor/skills/timia-ios/SKILL.md`：Widget 与 App 共享的主屏幕小组件类型放在 `Core/HomeWidget/`，并列入 `project.yml` 两边 sources。Live Activity 类型仍在 `Core/ScreenNotification/`。

- [ ] **Step 2: Commit**

```bash
git commit -m "docs(ios): describe home screen widgets and signing"
```

---

## 人工步骤（实现代码不能代替）

1. Apple Developer 里给 `online.timia.ios` 和 `online.timia.ios.widget` 打开 App Group 与 Keychain Sharing。
2. 重新生成两份 App Store 描述文件，更新 GitHub secrets。
3. 在 Mac 模拟器添加两个小组件，确认：当月格子、当天勾选后 App 内状态一致、取消完成、未登录占位、点日期进入对应日。
4. 真机确认锁定时开关不执行，解锁后可以勾选。
