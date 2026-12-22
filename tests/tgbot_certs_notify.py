#!/usr/bin/env python3
"""Тест наблюдателя сертификатов check_certs в mtproxyl-tgbot (без Telegram)."""
import asyncio
import sys
import types
from pathlib import Path
from unittest.mock import AsyncMock, patch

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "mtproxyl-tgbot"))

# Подменяем aiogram, чтобы тест работал в системном python3 без venv бота.
aiogram_mod = types.ModuleType("aiogram")
aiogram_mod.Bot = object
exc_mod = types.ModuleType("aiogram.exceptions")
exc_mod.TelegramAPIError = Exception
exc_mod.TelegramBadRequest = Exception
types_mod = types.ModuleType("aiogram.types")
types_mod.__getattr__ = lambda _name: object
kb_mod = types.ModuleType("aiogram.utils.keyboard")
kb_mod.__getattr__ = lambda _name: object
sys.modules.setdefault("aiogram", aiogram_mod)
sys.modules.setdefault("aiogram.exceptions", exc_mod)
sys.modules.setdefault("aiogram.types", types_mod)
sys.modules.setdefault("aiogram.utils", types.ModuleType("aiogram.utils"))
sys.modules.setdefault("aiogram.utils.keyboard", kb_mod)

from bot import notify  # noqa: E402


async def run_tests() -> None:
    sent: list[str] = []

    async def fake_broadcast(_bot, text: str) -> None:
        sent.append(text)

    ok_report = {
        "certs": [
            {
                "id": "selfmask",
                "title": "Selfmask",
                "domain": "example.org",
                "status": "ok",
                "days_left": 60,
                "problems": [],
            }
        ],
        "renewal": {
            "letsencrypt_needed": True,
            "certbot_installed": True,
            "scheduler_active": True,
            "deploy_hook_exists": True,
            "deploy_hook_current": True,
        },
    }
    warn_report = {
        "certs": [
            {
                "id": "selfmask",
                "title": "Selfmask",
                "domain": "example.org",
                "status": "warn",
                "days_left": 20,
                "problems": ["Скоро истекает (осталось 20 дн.)"],
            }
        ],
        "renewal": {
            "letsencrypt_needed": True,
            "certbot_installed": True,
            "scheduler_active": True,
            "deploy_hook_exists": True,
            "deploy_hook_current": False,
        },
    }
    urgent_report = {
        "certs": [
            {
                "id": "selfmask",
                "title": "Selfmask",
                "domain": "example.org",
                "status": "urgent",
                "days_left": 5,
                "problems": ["Истекает менее чем через 14 дней (осталось 5 дн.)"],
            }
        ],
        "renewal": ok_report["renewal"],
    }

    state: dict = {}

    with patch.object(notify, "broadcast", side_effect=fake_broadcast):
        # 1. Изначально всё в порядке — молчим.
        with patch.object(notify.cli, "certs_status", new=AsyncMock(return_value=ok_report)):
            await notify.check_certs(None, state)
        assert len(sent) == 0, f"expected silence on healthy initial state, got {sent}"

        # 2. Появились предупреждения по сертификату и deploy-hook — одно уведомление.
        with patch.object(notify.cli, "certs_status", new=AsyncMock(return_value=warn_report)):
            await notify.check_certs(None, state)
        assert len(sent) == 1, f"expected 1 alert, got {sent}"
        assert "Selfmask" in sent[-1] and "deploy-hook" in sent[-1]

        # 3. Повтор того же состояния — без спама.
        with patch.object(notify.cli, "certs_status", new=AsyncMock(return_value=warn_report)):
            await notify.check_certs(None, state)
        assert len(sent) == 1, f"expected no duplicate alert, got {len(sent)}"

        # 4. Ухудшение статуса (warn -> urgent) — новое уведомление.
        with patch.object(notify.cli, "certs_status", new=AsyncMock(return_value=urgent_report)):
            await notify.check_certs(None, state)
        assert len(sent) == 2, f"expected escalation alert, got {len(sent)}"
        assert "5 дн." in sent[-1]

        # 5. Полное восстановление — сообщение о норме, повторно молчим.
        with patch.object(notify.cli, "certs_status", new=AsyncMock(return_value=ok_report)):
            await notify.check_certs(None, state)
            await notify.check_certs(None, state)
        assert len(sent) == 3, f"expected 1 recovery alert, got {len(sent)}"
        assert "в порядке" in sent[-1]

    print("OK tgbot_certs_notify")


if __name__ == "__main__":
    asyncio.run(run_tests())
