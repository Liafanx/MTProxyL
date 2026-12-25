#!/usr/bin/env python3
"""Проверки безопасности и устойчивости mtproxyl-tgbot (без зависимости от aiogram)."""
import asyncio, copy, sys, types
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "mtproxyl-tgbot"))

# Лёгкие заглушки aiogram для автономного запуска тестов
aiogram = types.ModuleType("aiogram")
class _Stub:
    def __init__(self, *a, **kw): pass
aiogram.Bot = _Stub
aiogram.Dispatcher = _Stub
aiogram.BaseMiddleware = object
class _FStub:
    def __getattr__(self, _): return self
    def __call__(self, *a, **kw): return self
    def __eq__(self, _): return self
    def __invert__(self): return self
aiogram.F = _FStub()
aiogram.Router = lambda *a, **kw: types.SimpleNamespace(message=lambda *a, **kw: (lambda f: f), callback_query=lambda *a, **kw: (lambda f: f))
sys.modules["aiogram"] = aiogram
for mod in [
    "aiogram.client", "aiogram.client.default", "aiogram.client.session", "aiogram.client.session.aiohttp",
    "aiogram.enums", "aiogram.exceptions", "aiogram.filters", "aiogram.fsm", "aiogram.fsm.context",
    "aiogram.fsm.state", "aiogram.fsm.storage", "aiogram.fsm.storage.memory", "aiogram.types", "aiogram.utils", "aiogram.utils.keyboard",
]:
    m = types.ModuleType(mod)
    sys.modules[mod] = m
sys.modules["aiogram.client.default"].DefaultBotProperties = _Stub
sys.modules["aiogram.client.session.aiohttp"].AiohttpSession = _Stub
sys.modules["aiogram.enums"].ParseMode = types.SimpleNamespace(HTML="HTML")
sys.modules["aiogram.exceptions"].TelegramAPIError = Exception
sys.modules["aiogram.exceptions"].TelegramBadRequest = Exception
sys.modules["aiogram.exceptions"].__getattr__ = lambda name: Exception
sys.modules["aiogram.types"].__getattr__ = lambda name: _Stub
sys.modules["aiogram.filters"].__getattr__ = lambda name: _Stub
sys.modules["aiogram.utils.keyboard"].InlineKeyboardBuilder = _Stub
sys.modules["aiogram.filters"].Command = _Stub
sys.modules["aiogram.fsm.context"].FSMContext = _Stub
sys.modules["aiogram.fsm.state"].State = _Stub
sys.modules["aiogram.fsm.state"].StatesGroup = type("StatesGroup", (), {})
sys.modules["aiogram.fsm.storage.memory"].MemoryStorage = _Stub
for cls in ["BotCommand", "BufferedInputFile", "CallbackQuery", "ErrorEvent", "InlineKeyboardButton", "InlineKeyboardMarkup", "Message", "TelegramObject"]:
    setattr(sys.modules["aiogram.types"], cls, _Stub)

from bot import config, format as fmt, notify
from bot.__main__ import AdminOnly

# 1. esc_attr экранирует двойные кавычки внутри href="..."
assert '&quot;' in fmt.link_text("u", 'tg://proxy?server=1&secret="evil"')

# 2. deepcopy в notify обнаруживает изменения вложенного last_run
st = {"last_run": {"dc": 100}}
before = copy.deepcopy(st)
notify._mark(st, "dc")
assert st != before, "deepcopy должен фиксировать изменение last_run"

# 3. Недельный отчёт не падает, если у пользователя нет label (None)
txt = notify.weekly_report_text(
    users=[{"label": None, "expires": "2026-12-30"}, {"label": "alice", "expires": "2026-12-28", "total_bytes": 1000}],
    base={"alice": 0},
    events={},
    since=1700000000,
    availability=None,
)
assert "alice" in txt

# 4. AdminOnly отклоняет групповые чаты даже от администратора
orig_load = config.load
config.load = lambda force=False: config.Config(token="1:x", admins=[42])
called = []
async def handler(ev, data):
    called.append(True)
    return "ok"
mw = AdminOnly()
ev = types.SimpleNamespace()
res_group = asyncio.run(mw(handler, ev, {
    "event_from_user": types.SimpleNamespace(id=42),
    "event_chat": types.SimpleNamespace(id=-1001, type="supergroup"),
}))
assert res_group is None and not called, "групповой чат должен отклоняться"
res_priv = asyncio.run(mw(handler, ev, {
    "event_from_user": types.SimpleNamespace(id=42),
    "event_chat": types.SimpleNamespace(id=42, type="private"),
}))
assert res_priv == "ok" and called == [True], "личный чат администратора должен проходить"
config.load = orig_load

print("OK bot_security_fixes")
