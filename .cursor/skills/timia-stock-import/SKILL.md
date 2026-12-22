---
name: timia-stock-import
description: Use when the user sends a broker holdings screenshot or asks to import 持仓 into Timia, including 券商截图, 清仓, ETF, 沪/深/港, truncated names, share or cost changes, FX, or checking a stock day snapshot via timia-mcp.
---

# Timia 持仓截图导入

读截图，能读到的旧持仓先读，再写入并核对。MCP 用法见 `using-timia-mcp`。

## 0. MCP

1. `GetDynamicTools`。Cursor 名是 `timia`。
2. 需要：`list_assets`（拿 `account_id`）、`import_stock_positions`、`get_stock_day_snapshot`；完整持仓用 `get_stock_account`。有港股且用户给了汇率时再用 `upsert_asset_fx_rate`。
3. `get_stock_day_snapshot` 要 `account_id`，且只返回最新 mark 落在该日的行。
4. 导入返回的是写入后的**当前**持仓；MCP 会把本次 `recorded_at` 填进返回。已有更晚 mark 时，当前值不是这次补记的值。
5. 命名空间缺失、discovery 失败、缺 tool、`unauthorized` / `readonly_mode` / `insufficient_scope`：**停止并说明**。不要改走网页、REST、curl 或自建通道。

## 1. 读截图

每行记下：日期、市场、名称、持仓、可用、现价、成本、市值、盈亏。

- [ ] 日期能定到 `YYYY-MM-DD`（默认 `Asia/Shanghai`）；有时刻也记下
- [ ] `持仓 × 现价 ≈ 市值`；`(现价 − 成本) × 持仓 ≈ 盈亏`（允许四舍五入）
- [ ] `可用 ≤ 持仓`；写入用 **持仓**
- [ ] 成本可为负；现价 ≥ 0
- [ ] 对不上就停，先问
- [ ] 是否完整持仓页：裁切、缺页、只截一部分 → 不完整

名称 / 市场：

- 截断名按可见前缀 + 市场还原；对不上就停
- `沪`/`深` → `a_share`；`港` → `hk_share`。同一公司 A 股与港股是两行
- ETF 与股票同一套字段
- `symbol` 只含字母数字：A 股 6 位，港股 5 位（保留前导 0）。不要 `.SZ`/`.SH`/`.HK`

## 2. 账户与写入

`import_stock_positions` 省略 `account_id`：唯一账户立刻写入；没有账户则创建 `普通交易` 并写入；多个账户返回 `account_id_required` 和 `accounts`，不写。空 `positions` 会先报 `positions_required`。不要为了发现账户先做空调用。不要逐日扫到 `1970-01-01`。

写入名单。每行都要有 `cost_price` 和 `market_price`，用小数价格字符串，不要把 minor 原样传入：

- 截图 `shares≥1`：写入
- 截图 `shares=0`：仅当已确认仍持有才写 `shares=0`。成本、现价用截图；截图没有则用快照 minor÷1000
- 已读旧行 `shares>0` 但截图没有该代码：仅当截图是完整持仓页，且（截图无时刻，或该行 `recorded_at` 不晚于截图时刻）才写 `shares=0`。比较前把快照 `recorded_at` 和截图时刻都换到同一时区（默认 `Asia/Shanghai`），不要直接比钟面数字。名称用代码；`market` 用 `currency`（`CNY`→`a_share`，`HKD`→`hk_share`）；`cost_price`=`cost_price_minor`÷1000，`market_price`=`market_price_minor`÷1000
- 截图不完整，或截图有时刻且旧行更晚：不要因截图没有该代码就清仓，回报这些代码
- 未确认仍持有的清仓：跳过并回报。不要新建，不要让整次导入失败

**已有 `account_id`**

1. `get_stock_day_snapshot(account_id, 截图日)`。这不是完整持仓。
2. 用读到的行按第 3 节分类。
3. 按上面的写入名单调用 `import_stock_positions`，带 `account_id`，`recorded_at`=截图日。没读到的截图 `shares≥1` 行仍写入。完整截图里消失、且已确认仍持有的旧行要写入清仓。

**没有 `account_id`**

1. 写入前读不到旧持仓。不要空调用。
2. 把截图里 `shares≥1` 的行交给 `import_stock_positions`（省略 `account_id`，`recorded_at`=截图日）。`shares=0` 先跳过。
3. 若返回 `account_id_required`：停止，列出 `accounts`，让用户选。
4. 若写入成功：记下返回的 `account_id`。回报写明未能事先对比，也无法判断哪些股票消失了。

## 3. 分类

按 `symbol` 对比截图与**已读到的**旧行。快照价是 minor（小数 ×1000）。

| 类 | 判定 | 写入 |
|----|------|------|
| 新增 | 已读旧行中无此代码，或 0→正 | 新行，`shares≥1` |
| 清仓 | 已读旧行 `shares>0`，截图为 0；或完整截图中该行消失，且截图无时刻或旧 mark 不晚于截图（同一时区比较） | `shares=0` |
| 股数变化 | 两边都 >0 且股数不同 | 新股数 |
| 成本变化 | 成本不同（可与股数同时变） | 新成本 |
| 仅价格变化 | 股数、成本不变，现价变 | 新现价 |

未读到的旧仓无法判断是否消失；回报说明无法判断哪些股票消失了，不要假装已清仓。

## 4. 核对

1. 导入返回里应有本次写入的代码。返回的股数/成本/现价是当前值，不是补记日的值。
2. 再 `get_stock_day_snapshot(account_id, 截图日)`。只核对该日快照里出现的行。
3. 快照没有某行：可能是已有更晚 mark。不要用当前持仓重写，也不要再补记。回报说明这些行无法从当天快照看全。
4. 仅当快照行的 `recorded_at` 落在截图日，且股数/成本/现价与本次写入不一致时，才重写该行。
5. 有港股且用户给了汇率 → `upsert_asset_fx_rate`；没给就跳过。

示意（名单每次以截图为准）：深市加仓且成本下降；同名港股另计；沪市仅成本微调且可为负；新 ETF；旧 ETF 持仓变 0。

回报：写入账户、各类变化、核对结果、跳过的清仓、因截图不完整或旧 mark 更晚而未清仓的代码、无法判断消失的股票、无法从当天快照看全的行。
