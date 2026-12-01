"""Bank account product totals must appear on GET /views/me/assets."""

import secrets
import uuid

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import delete

from app.core.config import settings
from app.core.security import create_access_token, hash_password
from app.db.deps import get_db
from app.main import app
from app.models.asset import (
    AssetAccount,
    AssetAdjustment,
    AssetBankCreditBill,
    AssetBankInvestmentOp,
    AssetBankProduct,
    AssetBankSavingsTxn,
    AssetCode,
    AssetCodeCounter,
    AssetExpenseAdjustment,
    AssetExpenseItem,
    AssetFxRate,
    AssetHolding,
    AssetParty,
    AssetProfile,
)
from app.models.user import User


def _headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture
def client_and_user():
    db = next(get_db())
    suffix = secrets.token_hex(4)
    user = User(
        id=uuid.uuid4(),
        email=f"bank-home-{suffix}@example.com",
        display_name=f"bank-home-{suffix}",
        password_hash=hash_password("password123!"),
        status="active",
        system_role="user",
    )
    db.add(user)
    db.commit()
    token = create_access_token(subject=str(user.id), audience=settings.jwt_audience)
    client = TestClient(app)
    try:
        yield client, _headers(token), db, user
    finally:
        db.execute(delete(AssetBankSavingsTxn).where(AssetBankSavingsTxn.owner_user_id == user.id))
        db.execute(delete(AssetBankInvestmentOp).where(AssetBankInvestmentOp.owner_user_id == user.id))
        db.execute(delete(AssetBankCreditBill).where(AssetBankCreditBill.owner_user_id == user.id))
        db.execute(delete(AssetBankProduct).where(AssetBankProduct.owner_user_id == user.id))
        db.execute(delete(AssetAdjustment).where(AssetAdjustment.owner_user_id == user.id))
        db.execute(delete(AssetExpenseAdjustment).where(AssetExpenseAdjustment.owner_user_id == user.id))
        db.execute(delete(AssetHolding).where(AssetHolding.owner_user_id == user.id))
        db.execute(delete(AssetAccount).where(AssetAccount.owner_user_id == user.id))
        db.execute(delete(AssetParty).where(AssetParty.owner_user_id == user.id))
        db.execute(delete(AssetCode).where(AssetCode.owner_user_id == user.id))
        db.execute(delete(AssetCodeCounter).where(AssetCodeCounter.owner_user_id == user.id))
        db.execute(delete(AssetExpenseItem).where(AssetExpenseItem.owner_user_id == user.id))
        db.execute(delete(AssetFxRate).where(AssetFxRate.owner_user_id == user.id))
        db.execute(delete(AssetProfile).where(AssetProfile.owner_user_id == user.id))
        db.execute(delete(User).where(User.id == user.id))
        db.commit()
        db.close()


def test_bank_savings_totals_appear_on_assets_home(client_and_user):
    client, headers, _db, _user = client_and_user
    created = client.post(
        "/asset-accounts",
        headers=headers,
        json={"name": "招商银行", "account_kind": "savings", "account_number": "6214838292168851"},
    )
    assert created.status_code == 201, created.text
    account_id = created.json()["id"]

    balance = 12_345_67
    product = client.post(
        f"/asset-accounts/{account_id}/bank-products",
        headers=headers,
        json={
            "name": "活期",
            "product_kind": "savings",
            "balance_minor": balance,
            "reason": "开户余额",
            "recorded_at": "2026-11-20T10:00:00+08:00",
        },
    )
    assert product.status_code == 201, product.text

    detail = client.get(
        f"/views/me/assets/accounts/{account_id}/bank",
        headers=headers,
        params={"start": "2026-11-01", "end": "2026-11-23", "timezone": "Asia/Shanghai"},
    )
    assert detail.status_code == 200, detail.text
    assert detail.json()["summary"]["total_assets_minor"] == balance

    view = client.get("/views/me/assets", headers=headers)
    assert view.status_code == 200, view.text
    body = view.json()
    account = next(
        account
        for party in body["parties"]
        for account in party["accounts"]
        if account["id"] == account_id
    )
    assert account["balances"], "bank ledger must project onto homepage balances"
    assets = sum(
        row["display_minor"]
        for row in account["balances"]
        if row["kind"] == "asset" and row["include_in_net_worth"] and row["display_minor"] is not None
    )
    liabilities = sum(
        row["display_minor"]
        for row in account["balances"]
        if row["kind"] == "liability" and row["include_in_net_worth"] and row["display_minor"] is not None
    )
    assert assets == balance
    assert liabilities == 0
    assert account["display_minor"] == balance
    assert body["summary"]["total_assets_minor"] == balance
    assert body["summary"]["net_worth_minor"] == balance
    assert body["summary"]["emergency_cash_minor"] == balance
    assert body["daily_series"]
    assert body["daily_series"][-1]["assets_minor"] == balance
    assert body["daily_series"][-1]["net_worth_minor"] == balance


def test_bank_projection_replaces_holdings_on_the_same_account(client_and_user):
    client, headers, _db, _user = client_and_user
    created = client.post(
        "/asset-accounts",
        headers=headers,
        json={"name": "招商银行", "account_kind": "savings", "account_number": "6214838292168852"},
    )
    assert created.status_code == 201, created.text
    account_id = created.json()["id"]

    balance = 88_00
    product = client.post(
        f"/asset-accounts/{account_id}/bank-products",
        headers=headers,
        json={
            "name": "活期",
            "product_kind": "savings",
            "balance_minor": balance,
            "reason": "开户",
            "recorded_at": "2026-11-20T10:00:00+08:00",
        },
    )
    assert product.status_code == 201, product.text

    leftover = client.post(
        "/asset-holdings",
        headers=headers,
        json={
            "account_id": account_id,
            "name": "旧余额",
            "category": "bank_deposit",
            "currency": "CNY",
            "amount_minor": 9_999_999,
            "reason": "残留",
            "recorded_at": "2026-11-19T10:00:00+08:00",
        },
    )
    assert leftover.status_code == 201, leftover.text

    view = client.get("/views/me/assets", headers=headers)
    assert view.status_code == 200, view.text
    body = view.json()
    account = next(
        account
        for party in body["parties"]
        for account in party["accounts"]
        if account["id"] == account_id
    )
    assert len(account["balances"]) == 1
    assert account["balances"][0]["display_minor"] == balance
    assert body["summary"]["total_assets_minor"] == balance


def test_bank_investment_and_credit_project_on_home(client_and_user):
    client, headers, _db, _user = client_and_user
    created = client.post(
        "/asset-accounts",
        headers=headers,
        json={"name": "招商银行", "account_kind": "savings", "account_number": "6214838292168853"},
    )
    assert created.status_code == 201, created.text
    account_id = created.json()["id"]

    investment = client.post(
        f"/asset-accounts/{account_id}/bank-products",
        headers=headers,
        json={
            "name": "理财A",
            "product_kind": "investment",
            "value_minor": 200_00,
            "cost_minor": 180_00,
            "reason": "买入",
            "recorded_at": "2026-11-01T10:00:00+08:00",
        },
    )
    assert investment.status_code == 201, investment.text

    credit_account = client.post(
        "/asset-accounts",
        headers=headers,
        json={"name": "招行信用卡", "account_kind": "credit", "account_number": "6225760000000001"},
    )
    assert credit_account.status_code == 201, credit_account.text
    credit_id = credit_account.json()["id"]
    credit = client.post(
        f"/asset-accounts/{credit_id}/bank-products",
        headers=headers,
        json={
            "name": "信用卡",
            "product_kind": "credit",
            "limit_minor": 50_000_00,
            "statement_minor": 1_500_00,
            "paid_off": False,
            "reason": "账单",
            "recorded_at": "2026-11-15T10:00:00+08:00",
            "timezone": "Asia/Shanghai",
        },
    )
    assert credit.status_code == 201, credit.text

    view = client.get("/views/me/assets", headers=headers)
    assert view.status_code == 200, view.text
    body = view.json()
    savings = next(
        account
        for party in body["parties"]
        for account in party["accounts"]
        if account["id"] == account_id
    )
    card = next(
        account
        for party in body["parties"]
        for account in party["accounts"]
        if account["id"] == credit_id
    )
    assert savings["display_minor"] == 200_00
    assert card["display_minor"] == -1_500_00
    assert body["summary"]["total_assets_minor"] == 200_00
    assert body["summary"]["total_liabilities_minor"] == 1_500_00
    assert body["summary"]["net_worth_minor"] == 200_00 - 1_500_00
