---
name: timia-stock-import
description: Use when the user sends a broker holdings screenshot or asks to import 持仓 into Timia, including 券商截图, 清仓, ETF, 沪/深/港, truncated names, share or cost changes, FX, or checking a stock day snapshot via timia-mcp.
---

# Timia 持仓截图导入

截图 → 解析 → 还原完整持仓并分类 → `timia-mcp` 写入 → 再还原核对。MCP 用法见 `using-timia-mcp`。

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

## 2. 账户与完整持仓

`get_stock_day_snapshot` 只返回**最新 mark 落在该日**的行，不是当天完整持仓。比较和核对都用下面的合并结果。

还原完整持仓（需 `account_id`）：

1. 从今天往回逐日调用 `get_stock_day_snapshot`
2. 按 `symbol` 合并，先见到的保留（最新 mark）
3. 已合并到持仓后，再连续 30 个空日可停；**未见持仓时不要在 30 天处停**，继续往回直到出现持仓，或用户确认空账户 / 已回到已知开户日

`account_id`：

- 已知则先还原再分类
- 未知：不要 REST。写入时省略 `account_id`（唯一账户，或没有账户时创建 `普通交易`）。返回 `account_id_required` → 列出 `accounts` 并停止，不要擅自挑选
- 省略 id 写入后用返回的 `account_id` 再还原、补清仓、核对

## 3. 分类与写入清单

按 `symbol` 对比截图与完整持仓。快照价是 minor（小数 ×1000）。

| 类 | 判定 | 写入 |
|----|------|------|
| 新增 | 账上无此代码，或 0→正 | 新行，`shares≥1` |
| 清仓 | 账上 `shares>0`，截图为 0 或该行消失 | `shares=0`（仅已有仓） |
| 股数变化 | 两边都 >0 且股数不同 | 新股数 |
| 成本变化 | 成本不同（可与股数同时变） | 新成本 |
| 仅价格变化 | 股数、成本不变，现价变 | 新现价 |

- 写入：截图中 `shares>0` 的行 + 清仓行
- 截图 `shares=0` 且账上没有该代码 → **跳过**，不要新建
- 无 `account_id` 因而写入前不能还原：先写 `shares>0` 行；还原后账上仍为正且截图没有的代码，补写 `shares=0`

示意（名单每次以截图为准）：深市加仓且成本下降；同名港股另计；沪市仅成本微调且可为负；新 ETF；旧 ETF 持仓变 0。

## 4. 导入

`import_stock_positions`：`recorded_at`=截图日。每行 `symbol` `name` `market` `shares` `cost_price` `market_price`（十进制字符串，最多三位）。有 `account_id` 就带上。

写入是逐行的。中途失败或当日已有部分 mark：还原完整持仓，只补写缺失或不一致的行，不要因为 `has_snapshot` 就停。

有港股、用户给了汇率 → `upsert_asset_fx_rate(currency="HKD", cny_per_unit=...)`。没给就跳过，不要编。CNY 不能设。

## 5. 导入后核对

再按第 2 步还原完整持仓（不要只看截图日那一次 snapshot）：

- [ ] 截图每行 `shares>0` 的 `symbol` 都在，股数、成本 minor、现价 minor 一致
- [ ] 清仓行 `shares=0`
- [ ] 跳过的「账上没有且 shares=0」行不必出现
- [ ] 不一致：列出差异并补写缺失行

回复只报：日期、分类计数、写入结果、核对是否通过。
