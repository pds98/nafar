from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api import (
    academy,
    account,
    admin_console,
    admin_lives,
    allocation,
    applications,
    assistant,
    auth,
    circles,
    connect,
    dashboard,
    events,
    gatherings,
    impact,
    jury,
    live,
    media_gate,
    night,
    notifications,
    operations,
    quran,
    recitals,
    recite,
    search,
    talents,
    tours,
    venues,
    watch,
)
from app.config import get_settings

settings = get_settings()

app = FastAPI(
    title="NAFAR API",
    version="0.1.0",
    description="One Voice. Millions of Hearts. — Phase 1: identity, RBAC, venues and smart event management. "
    "SMS, streaming and payments are SIMULATED.",
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    # A browser hides these from the web app unless they are listed: without them an upload
    # (tus) cannot tell how far it went, and ends in an error.
    expose_headers=["Location", "Tus-Resumable", "Upload-Length", "Upload-Offset"],
)
for r in (auth, account, venues, events, applications, allocation, operations, live, dashboard, talents, jury, academy,
          gatherings, circles, connect, impact, watch, recitals, quran, recite, night, notifications, tours,
          media_gate, assistant, search, admin_console,
          admin_lives):
    app.include_router(r.router)


@app.get("/health")
def health():
    return {"status": "ok", "simulated": {"sms": settings.sms_simulated, "streaming": settings.streaming_simulated,
                                          "payments": settings.payments_simulated}}
