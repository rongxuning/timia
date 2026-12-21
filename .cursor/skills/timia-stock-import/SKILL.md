---
name: timia-stock-import
description: Use when the user sends a broker holdings screenshot or asks to import 持仓 into Timia, including 券商截图, 清仓, ETF, 沪/深/港, truncated names, share or cost changes, FX, or checking a stock day snapshot via timia-mcp.
---

# Timia 持仓截图导入

读截图，能读到的旧持仓先读，再写入并核对。MCP 用法见 `using-timia-mcp`。

## 0. MCP

1. `GetDynamicTools`。Cursor 名通常是 `timia-mcp`。
2. 需要：`import_stock_positions`、`get_stock_day_snapshot`；有港股且用户给了汇率时再用 `upsert_asset_fx_rate`。
3. 没有列账户、完整持仓、series。`get_stock_day_snapshot` 要 `account_id`，且只返回最新 mark 落在该日的行。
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

## 2. 账户与写入

`import_stock_positions` 省略 `account_id`：唯一账户立刻写入；没有账户则创建 `普通交易` 并写入；多个账户返回 `account_id_required` 和 `accounts`，不写。空 `positions` 会先报 `positions_required`。不要为了发现账户先做空调用。不要逐日扫到 `1970-01-01`。

**已有 `account_id`**

1. `get_stock_day_snapshot(account_id, 截图日)`。这不是完整持仓。
2. 用读到的行按第 3 节分类；读不到的截图行仍写入。
3. `import_stock_positions`，带 `account_id`，`recorded_at`=截图日。

**没有 `account_id`**

1. 写入前读不到旧持仓。不要空调用。
2. 把截图里 `shares≥1` 的行交给 `import_stock_positions`（省略 `account_id`，`recorded_at`=截图日）。
3. 若返回 `account_id_required`：停止，列出 `accounts`，让用户选。
4. 若写入成功：记下返回的 `account_id`。回报写明未能事先对比。

截图 `shares=0`：只有已读到该代码且账上 `shares>0` 才写清仓；否则跳过并在回报说明。新建仓要求 `shares≥1`。

## 3. 分类

按 `symbol` 对比截图与**已读到的**旧行。快照价是 minor（小数 ×1000）。

| 类 | 判定 | 写入 |
|----|------|------|
| 新增 | 已读旧行中无此代码，或 0→正 | 新行，`shares≥1` |
| 清仓 | 已读旧行 `shares>0`，截图为 0 或该行消失 | `shares=0` |
| 股数变化 | 两边都 >0 且股数不同 | 新股数 |
| 成本变化 | 成本不同（可与股数同时变） | 新成本 |
| 仅价格变化 | 股数、成本不变，现价变 | 新现价 |

未读到的旧仓无法判断是否消失；回报说明这部分没能事先对比，不要假装已清仓。

## 4. 核对

1. 用导入返回的 `positions` 对截图：代码、股数、成本、现价。
2. 再 `get_stock_day_snapshot(account_id, 截图日)`，核对该日能读到的行。
3. 缺失或不一致的行重写后再核。
4. 有港股且用户给了汇率 → `upsert_asset_fx_rate`；没给就跳过。

示意（名单每次以截图为准）：深市加仓且成本下降；同名港股另计；沪市仅成本微调且可为负；新 ETF；旧 ETF 持仓变 0。

回报：写入账户、各类变化、核对结果、未能事先对比的部分。
