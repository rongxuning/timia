"""Project bank-account products onto the personal assets homepage book.

Savings, investment, and credit products live in `asset_bank_*`. The homepage
read model only knew about `asset_holdings` (plus stock projection), so bank
cards stayed at zero after the user entered balances on the bank detail page.
These helpers turn each active product into synthetic book lines and
adjustments the existing summary/series math can consume.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from datetime import date, datetime, time, timezone
from decimal import Decimal

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models.asset import (
    AssetAccount,
    AssetBankCreditBill,
    AssetBankInvestmentOp,
    AssetBankProduct,
    AssetBankSavingsTxn,
)
from app.schemas.views.assets import AssetHoldingViewOut
from app.services.assets_math import BookAdjustment, BookLine, convert_minor
from app.services.bank_book import BANK_ACCOUNT_KINDS

BANK_LINE_PREFIX = "bank-product:"


@dataclass(frozen=True)
class BankBookProjection:
    holdings: tuple[AssetHoldingViewOut, ...]
    lines: tuple[BookLine, ...]
    adjustments: tuple[BookAdjustment, ...]
    change_ats: tuple[datetime, ...]
    account_ids: frozenset[str]
    fx_incomplete: bool


def project_bank_accounts(
    db: Session,
    user_id: uuid.UUID,
    accounts: list[AssetAccount],
    *,
    display_currency: str,
    rates: dict[str, Decimal],
    today: date,
) -> BankBookProjection:
    """Build synthetic holdings/lines/adjustments for every active bank account.

    Totals stay in the display currency (same partial sums as the bank detail
    page). `fx_incomplete` is true when any currency could not be converted.
    """
    bank_accounts = [row for row in accounts if row.account_kind in BANK_ACCOUNT_KINDS]
    empty = BankBookProjection((), (), (), (), frozenset(), False)
    if not bank_accounts:
        return empty

    def convert(amount: int, currency: str) -> int | None:
        return convert_minor(amount, currency, display_currency, rates)

    products = list(
        db.scalars(
            select(AssetBankProduct).where(
                AssetBankProduct.owner_user_id == user_id,
                AssetBankProduct.account_id.in_([row.id for row in bank_accounts]),
                AssetBankProduct.archived_at.is_(None),
            )
        ).all()
    )
    if not products:
        return empty

    by_account: dict[uuid.UUID, list[AssetBankProduct]] = {}
    for product in products:
        by_account.setdefault(product.account_id, []).append(product)
    product_ids = [row.id for row in products]
    savings_txns = _load_savings(db, product_ids)
    investment_ops = _load_investments(db, product_ids)
    credit_bills = _load_credits(db, product_ids)

    holdings: list[AssetHoldingViewOut] = []
    lines: list[BookLine] = []
    adjustments: list[BookAdjustment] = []
    change_ats: list[datetime] = []
    projected_ids: set[str] = set()
    fx_incomplete = False

    for account in bank_accounts:
        rows = by_account.get(account.id, [])
        if not rows:
            continue
        for product in rows:
            line_id = f"{BANK_LINE_PREFIX}{product.id}"
            kind, category, raw_amount, missing = _face(product, convert)
            fx_incomplete = fx_incomplete or missing
            display_amount = convert(raw_amount, product.currency)
            if display_amount is None:
                # Keep a zero display line so the account card still projects;
                # fx_incomplete already flags the missing rate.
                display_amount = 0 if raw_amount == 0 else None
            amount_for_book = 0 if display_amount is None else display_amount
            adjusted_at = product.marked_at
            holding = AssetHoldingViewOut(
                id=line_id,
                code=account.code,
                account_id=str(account.id),
                name=product.name,
                kind=kind,  # type: ignore[arg-type]
                category=category,
                currency=display_currency,
                amount_minor=amount_for_book,
                institution=None,
                note=None,
                adjusted_at=adjusted_at,
                include_in_net_worth=True,
                needs_review=False,
                version=product.version,
                latest_reason=None,
                display_minor=display_amount,
                fx_missing=missing or display_amount is None,
            )
            holdings.append(holding)
            lines.append(
                BookLine(
                    line_id=line_id,
                    kind=kind,
                    category=category,
                    currency=display_currency,
                    amount_minor=amount_for_book,
                    display_minor=display_amount,
                    include_in_net_worth=True,
                    adjusted_at=adjusted_at,
                )
            )
            projected_ids.add(str(account.id))
            series_points = _product_series(
                product,
                savings_txns,
                investment_ops,
                credit_bills,
                convert,
                today,
            )
            for moment, amount in series_points:
                adjustments.append(
                    BookAdjustment(
                        holding_id=line_id,
                        amount_minor=amount,
                        currency=display_currency,
                        recorded_at=moment,
                    )
                )
                change_ats.append(moment)

    change_ats.sort()
    return BankBookProjection(
        holdings=tuple(holdings),
        lines=tuple(lines),
        adjustments=tuple(adjustments),
        change_ats=tuple(change_ats),
        account_ids=frozenset(projected_ids),
        fx_incomplete=fx_incomplete,
    )


def _face(
    product: AssetBankProduct,
    convert,
) -> tuple[str, str, int, bool]:
    if product.product_kind == "savings":
        missing = convert(product.balance_minor, product.currency) is None and product.balance_minor != 0
        return "asset", "bank_deposit", product.balance_minor, missing
    if product.product_kind == "investment":
        missing = convert(product.value_minor, product.currency) is None and product.value_minor != 0
        return "asset", "other_asset", product.value_minor, missing
    amount = 0 if product.paid_off else product.statement_minor
    missing = convert(amount, product.currency) is None and amount != 0
    return "liability", "credit_card", amount, missing


def _product_series(
    product: AssetBankProduct,
    savings_txns: list[AssetBankSavingsTxn],
    investment_ops: list[AssetBankInvestmentOp],
    credit_bills: list[AssetBankCreditBill],
    convert,
    today: date,
) -> list[tuple[datetime, int]]:
    points: list[tuple[datetime, int]] = []
    if product.product_kind == "savings":
        for row in savings_txns:
            if row.product_id != product.id:
                continue
            if _utc_date(row.recorded_at) > today:
                continue
            converted = convert(row.balance_minor, product.currency)
            if converted is None:
                continue
            points.append((row.recorded_at, converted))
    elif product.product_kind == "investment":
        for row in investment_ops:
            if row.product_id != product.id:
                continue
            if _utc_date(row.recorded_at) > today:
                continue
            converted = convert(row.value_minor, product.currency)
            if converted is None:
                continue
            points.append((row.recorded_at, converted))
    else:
        for row in credit_bills:
            if row.product_id != product.id:
                continue
            if _utc_date(row.recorded_at) > today:
                continue
            raw = 0 if row.paid_off else row.statement_minor
            converted = convert(raw, product.currency)
            if converted is None:
                continue
            # Month grain: pin to end of recorded day so daily fill carries forward.
            moment = datetime.combine(_utc_date(row.recorded_at), time.max, tzinfo=timezone.utc)
            points.append((moment, converted))
    points.sort(key=lambda item: item[0])
    return points


def _load_savings(db: Session, product_ids: list[uuid.UUID]) -> list[AssetBankSavingsTxn]:
    if not product_ids:
        return []
    return list(
        db.scalars(
            select(AssetBankSavingsTxn).where(AssetBankSavingsTxn.product_id.in_(product_ids))
        ).all()
    )


def _load_investments(db: Session, product_ids: list[uuid.UUID]) -> list[AssetBankInvestmentOp]:
    if not product_ids:
        return []
    return list(
        db.scalars(
            select(AssetBankInvestmentOp).where(AssetBankInvestmentOp.product_id.in_(product_ids))
        ).all()
    )


def _load_credits(db: Session, product_ids: list[uuid.UUID]) -> list[AssetBankCreditBill]:
    if not product_ids:
        return []
    return list(
        db.scalars(
            select(AssetBankCreditBill).where(AssetBankCreditBill.product_id.in_(product_ids))
        ).all()
    )


def _utc_date(moment: datetime) -> date:
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return moment.astimezone(timezone.utc).date()
