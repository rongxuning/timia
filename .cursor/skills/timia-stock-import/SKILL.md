---
name: timia-stock-import
description: Use when the user sends a broker holdings screenshot or asks to import 持仓 into Timia, including 券商截图, 清仓, ETF, 沪/深/港, truncated names, share or cost changes, FX, or checking a stock day snapshot via timia-mcp.
---

# Timia 持仓截图导入

截图 → 解析 → 对上一快照分类 → `timia-mcp` 写入 → 再读快照核对。MCP 用法见 `using-timia-mcp`。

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

## 2. 对上一快照

需要 `account_id`。未知则不要猜、不要 REST。多账户时不要擅自挑选。导入成功会返回 `account_id`，之后复用。首次没有 id 且 MCP 不能列账户 → 停止说明。

1. `get_stock_day_snapshot(account_id, day=截图日)`。`has_snapshot` 为真 → 先报已有记录，默认不重复写，除非用户要求覆盖
2. 从截图日前一天往回找最近 `has_snapshot` 的一天（最多 30 个日历日）。找不到 → 本批全部算新增
3. 按 `symbol` 对比。快照价是 minor（小数 ×1000）

| 类 | 判定 | 写入 |
|----|------|------|
| 新增 | 上一快照无此代码，或 0→正 | 新行，`shares≥1` |
| 清仓 | 上一快照 `shares>0`，截图为 0 或该行消失 | `shares=0`（仅已有仓） |
| 股数变化 | 两边都 >0 且股数不同 | 新股数 |
| 成本变化 | 成本不同（可与股数同时变） | 新成本 |
| 仅价格变化 | 股数、成本不变，现价变 | 新现价 |

每次导入整份截图，外加清仓行。

示意（名单每次以截图为准）：深市加仓且成本下降；同名港股另计；沪市仅成本微调且可为负；新 ETF；旧 ETF 持仓变 0。

## 3. 导入

`import_stock_positions`：`account_id`，`recorded_at`=截图日。每行 `symbol` `name` `market` `shares` `cost_price` `market_price`（十进制字符串，最多三位）。

有港股、用户给了汇率 → `upsert_asset_fx_rate(currency="HKD", cny_per_unit=...)`。没给就跳过，不要编。CNY 不能设。

## 4. 导入后核对

再调同一天 `get_stock_day_snapshot`：

- [ ] `has_snapshot` 为真
- [ ] 截图每行 `symbol` 都在，股数、成本 minor、现价 minor 一致
- [ ] 清仓行 `shares=0`
- [ ] 不一致：列出差异。用户未要求覆盖就不要再导

回复只报：日期、分类计数、写入结果、核对是否通过。
