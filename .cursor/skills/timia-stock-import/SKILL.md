---
name: timia-stock-import
description: Use when the user sends a broker holdings screenshot or asks to import 持仓 into Timia, including 券商截图, 清仓, ETF, 沪/深/港, truncated names, share or cost changes, FX, or checking a stock day snapshot via timia-mcp.
---

# Timia 持仓截图导入

截图 → 解析 → 先拿到账户并还原截图日持仓 → 分类 → 写入 → 再还原核对。MCP 用法见 `using-timia-mcp`。

## 0. MCP

1. `GetDynamicTools`。Cursor 名通常是 `timia-mcp`。
2. 必须能调 `import_stock_positions`、`get_stock_day_snapshot`；港股缺汇率且用户给了汇率时才用 `upsert_asset_fx_rate`。
3. 命名空间缺失、discovery 失败、缺上述 tool、`unauthorized` / `readonly_mode` / `insufficient_scope`：**停止并说明**。不要改走网页、REST、curl 或自建通道。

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

## 2. 先拿到 account_id

还原和分类都要 `account_id`。未知时不要 REST，也不要先写截图行。

1. 已知 id → 直接用
2. 未知 → `import_stock_positions` 省略 `account_id`。多账户返回 `account_id_required` + `accounts` 且不写 → 列出并停止，不要擅自挑选
3. 唯一账户或将创建 `普通交易` 时，省略 id 的调用会写入。MCP 没有只读列账户 → **停止并说明需要 account_id**，不要先写入截图

写入失败若没返回 id：再省略 id 调用一次（账户已存在时会解析到同一账户）。成功则记下返回的 `account_id`。仍失败就停止并说明。

## 3. 还原截图日持仓

`get_stock_day_snapshot` 只返回**最新 mark 落在该日**的行。`recorded_at` 最多可比现在晚一天。

还原 as-of 日 D（需 `account_id`）：

1. 从 `max(明天, D)` 往回逐日调用 `get_stock_day_snapshot`，直到 `1970-01-01`
2. 按 `symbol` 合并，先见到的保留
3. **不要**用连续空日停止
4. 只保留 `recorded_at` 本地日 ≤ D 的行。若出现更晚的 mark，MCP 读不到 D 当日记录 → **停止并说明**，不要拿后来的持仓当基准

比较基准：写入前 as-of **截图日**（此时尚未写入，即截图日前持仓）。  
核对基准：写入后 as-of **截图日**。

## 4. 分类与写入清单

按 `symbol` 对比截图与截图日持仓。快照价是 minor（小数 ×1000）。未知账户与已知账户规则相同。

| 类 | 判定 | 写入 |
|----|------|------|
| 新增 | 账上无此代码，或 0→正 | 新行，`shares≥1` |
| 清仓 | 账上 `shares>0`，截图为 0 或该行消失 | `shares=0`（仅已有仓） |
| 股数变化 | 两边都 >0 且股数不同 | 新股数 |
| 成本变化 | 成本不同（可与股数同时变） | 新成本 |
| 仅价格变化 | 股数、成本不变，现价变 | 新现价 |

- 先分类，再写入
- 写入：截图中 `shares>0` 的行 + 清仓行
- 截图 `shares=0` 且账上没有该代码 → **跳过**，不要新建

示意（名单每次以截图为准）：深市加仓且成本下降；同名港股另计；沪市仅成本微调且可为负；新 ETF；旧 ETF 持仓变 0。

## 5. 导入

`import_stock_positions`：带上 `account_id`，`recorded_at`=截图日。每行 `symbol` `name` `market` `shares` `cost_price` `market_price`（十进制字符串，最多三位）。

写入是逐行的。中途失败或当日已有部分 mark：用第 2 步拿到 id，再还原截图日持仓，**缺失和不一致的行都重写**。不要因为 `has_snapshot` 就停。

有港股、用户给了汇率 → `upsert_asset_fx_rate(currency="HKD", cny_per_unit=...)`。没给就跳过，不要编。CNY 不能设。

## 6. 导入后核对

再按第 3 步还原 as-of 截图日：

- [ ] 截图每行 `shares>0` 的 `symbol` 都在，股数、成本 minor、现价 minor 一致
- [ ] 清仓行 `shares=0`
- [ ] 跳过的「账上没有且 shares=0」行不必出现
- [ ] 不一致：列出差异；缺失、数值不对、清仓后仍持有的行都重写

回复只报：日期、分类计数、写入结果、核对是否通过。
