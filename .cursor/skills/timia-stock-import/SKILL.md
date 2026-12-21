---
name: timia-stock-import
description: Use when the user sends a broker holdings screenshot or asks to import 持仓 into Timia, including 券商截图, 清仓, ETF, 沪/深/港, truncated names, share or cost changes, FX, or checking a stock day snapshot via timia-mcp.
---

# Timia 持仓截图导入

先读截图。写入前必须只读拿到 `account_id` 和截图日完整持仓。现有 MCP 做不到这两步，就停止说明。MCP 用法见 `using-timia-mcp`。

## 0. MCP

1. `GetDynamicTools`。Cursor 名通常是 `timia-mcp`。
2. 股票相关只有：`import_stock_positions`（写）、`get_stock_day_snapshot`（读，且要 `account_id`）、`upsert_asset_fx_rate`（写）。
3. 没有：列账户、完整持仓、series。`timia://me` 也不含资产账户。
4. 命名空间缺失、discovery 失败、缺 tool、`unauthorized` / `readonly_mode` / `insufficient_scope`：**停止并说明**。不要改走网页、REST、curl 或自建通道。

## 1. 读截图

每行记下：日期、市场、名称、持仓、可用、现价、成本、市值、盈亏。

- [ ] 日期能定到 `YYYY-MM-DD`（默认 `Asia/Shanghai`）
- [ ] `持仓 × 现价 ≈ 市值`；`(现价 − 成本) × 持仓 ≈ 盈亏`（允许四舍五入）
- [ ] `可用 ≤ 持仓`；写入用 **持仓**
- [ ] 成本可为负；现价 ≥ 0
- [ ] 对不上就停，先问

名称 / 市场：

- 截断名按可见前缀 + 市场还原；对不上就停
- `沪`/`深` → `a_share`；`港` → `hk_share`。同一公司 A 股与港股是两行
- ETF 与股票同一套字段
- `symbol` 只含字母数字：A 股 6 位，港股 5 位（保留前导 0）。不要 `.SZ`/`.SH`/`.HK`

## 2. 账户：不要用写入去发现

`import_stock_positions` 省略 `account_id` 时：唯一账户会立刻写入；没有账户会创建 `普通交易` 并写入；只有多个账户才返回 `account_id_required` 且不写。

- 会话或用户已给出 `account_id` → 用它
- 否则 **停止并说明需要 account_id**
- 不要调用 `import_stock_positions` 来发现账户
- 不要 REST / 网页

## 3. 持仓：现有工具还原不了完整账本

`get_stock_day_snapshot` 只返回**最新 mark 落在该日**的行，不是当天完整持仓，也不是截图日 as-of。core 的 stocks view 虽有当前 `positions` 和 `series`，但 MCP 没有暴露；series 也没有 `symbol`。

- 不要把单日 snapshot 当完整持仓
- 不要从明天或截图日逐日扫到 `1970-01-01`（核对和重试再扫一遍也不现实）
- 没有只读完整持仓时 **停止并说明**：无法可靠分类新增/清仓/股数/成本，也不能导入后核对
- 不要 REST 去读 `/views/me/assets/.../stocks`

比较和清仓必须用截图日当时的持仓，不能拿后来的 mark 当基准。现有 MCP 做不到这一点。

## 4. 仅当只读账户和完整持仓都可用时

按 `symbol` 对比截图与截图日持仓。快照价是 minor（小数 ×1000）。

| 类 | 判定 | 写入 |
|----|------|------|
| 新增 | 账上无此代码，或 0→正 | 新行，`shares≥1` |
| 清仓 | 账上 `shares>0`，截图为 0 或该行消失 | `shares=0`（仅已有仓） |
| 股数变化 | 两边都 >0 且股数不同 | 新股数 |
| 成本变化 | 成本不同（可与股数同时变） | 新成本 |
| 仅价格变化 | 股数、成本不变，现价变 | 新现价 |

- 先分类，再 `import_stock_positions`（带 `account_id`，`recorded_at`=截图日）
- 截图 `shares=0` 且账上没有该代码 → 跳过
- 部分写入后：缺失和不一致的行都重写
- 有港股且用户给了汇率 → `upsert_asset_fx_rate`；没给就跳过
- 导入后再用同一套只读完整持仓核对

示意（名单每次以截图为准）：深市加仓且成本下降；同名港股另计；沪市仅成本微调且可为负；新 ETF；旧 ETF 持仓变 0。

当前 MCP 过不了第 2、3 步时，回复只报：已解析的截图摘要、缺的只读能力、未写入。
