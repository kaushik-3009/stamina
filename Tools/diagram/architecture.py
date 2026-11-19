#!/usr/bin/env python3
"""Draws docs/images/architecture-{light,dark}.svg. Render to PNG with Tools/diagram/render.sh."""
import os

W, H = 1200, 760
THEMES = {
    "dark": dict(bg="#0b0f1a", panel="#121929", box="#1a2335", line="#2a3550", text="#e8ecf3", muted="#8b95a9",
                 accent="#a3e95f", accent_bg="rgba(163,233,95,.10)", root="#ff9f43", root_bg="rgba(255,159,67,.10)",
                 hw="#151c2c", arrow="#5d6a85"),
    "light": dict(bg="#ffffff", panel="#f6f8fb", box="#ffffff", line="#dbe1ea", text="#0f172a", muted="#5b6577",
                  accent="#3f8f16", accent_bg="rgba(63,143,22,.08)", root="#c86410", root_bg="rgba(200,100,16,.07)",
                  hw="#eef1f6", arrow="#8a94a6"),
}
FONT = "-apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Helvetica Neue', Helvetica, Arial, sans-serif"
MONO = "'SF Mono', Menlo, monospace"


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def draw(t):
    o = []
    a = o.append

    def rect(x, y, w, h, fill, stroke=None, r=14, dash=None, sw=1.2):
        s = f' stroke="{stroke}" stroke-width="{sw}"' if stroke else ""
        d = f' stroke-dasharray="{dash}"' if dash else ""
        a(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}"{s}{d}/>')

    def text(x, y, s, size=14, fill=None, weight=500, anchor="start", mono=False, ls=0):
        fam = MONO if mono else FONT
        a(f'<text x="{x}" y="{y}" font-family="{fam}" font-size="{size}" font-weight="{weight}" fill="{fill or t["text"]}" '
          f'text-anchor="{anchor}" letter-spacing="{ls}">{esc(s)}</text>')

    def label(x, y, s, color):
        text(x, y, s.upper(), 11.5, color, 700, ls=1.4)

    def box(x, y, w, h, title, sub=None, accent=None, mono_sub=False):
        rect(x, y, w, h, t["box"], accent or t["line"], r=12)
        text(x + 16, y + 28, title, 15, weight=650)
        if sub:
            for i, line in enumerate(sub if isinstance(sub, list) else [sub]):
                text(x + 16, y + 50 + i * 19, line, 12.5, t["muted"], 450, mono=mono_sub)

    def arrow(x1, y1, x2, y2, color=None, dash=None):
        c = color or t["arrow"]
        d = f' stroke-dasharray="{dash}"' if dash else ""
        a(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{c}" stroke-width="1.8"{d} marker-end="url(#ah-{c.strip("#")})"/>')

    def markers(*colors):
        a("<defs>")
        for c in colors:
            a(f'<marker id="ah-{c.strip("#")}" viewBox="0 0 10 10" refX="8.5" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">'
              f'<path d="M0,0 L10,5 L0,10 z" fill="{c}"/></marker>')
        a("</defs>")

    a(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">')
    markers(t["arrow"], t["accent"], t["root"])
    rect(0, 0, W, H, t["bg"], r=0)

    # ── App panel ───────────────────────────────────────────────
    ax, ay, aw, ah = 32, 32, 720, 560
    rect(ax, ay, aw, ah, t["panel"], t["line"], r=20)
    rect(ax + 20, ay + 20, 132, 26, t["accent_bg"], r=13)
    label(ax + 34, ay + 38, "Runs as you", t["accent"])
    text(ax + 166, ay + 39, "Stamina.app", 20, weight=750)
    text(ax + 296, ay + 39, "SwiftUI menu bar app", 13.5, t["muted"], 450)

    # Interface row
    label(ax + 24, ay + 86, "Interface", t["muted"])
    chips = [("Menu bar window", "live power, insights"), ("Battery Report", "two weeks of usage"),
             ("Widgets", "WidgetKit"), ("Shortcuts", "App Intents")]
    cx, cw, gap = ax + 24, 158, 12
    for i, (ti, su) in enumerate(chips):
        box(cx + i * (cw + gap), ay + 98, cw, 64, ti, su)

    # Engine row
    label(ax + 24, ay + 204, "BatteryCore engine", t["muted"])
    ey = ay + 216
    box(ax + 24, ey, 200, ay + 488 - ey, "Readers", ["Battery gauge (IOKit)", "SMC sensors", "IOReport energy",
                                                    "Per-app usage", "Power assertions", "Display brightness",
                                                    "Power-source events", "Charger details"])
    box(ax + 262, ey, 196, 72, "Sampler", "1 s open · ~1 min idle")
    box(ax + 262, ey + 88, 196, 62, "History", "SQLite, hourly rollups")
    box(ax + 496, ey, 200, 150, "Analysis", ["Insights and fixes", "Time-left predictions", "Charging advice",
                                             "Report builder", "Health forecast"])
    arrow(ax + 224, ey + 36, ax + 260, ey + 36)
    arrow(ax + 360, ey + 72, ax + 360, ey + 86)
    arrow(ax + 458, ey + 36, ax + 494, ey + 36)
    arrow(ax + 458, ey + 119, ax + 494, ey + 119)
    # engine feeds the interface
    arrow(ax + 596, ey - 2, ax + 596, ay + 164, t["arrow"])

    # Support row
    label(ax + 262, ay + 412, "Also in the app", t["muted"])
    for i, (ti, su) in enumerate([("Licensing", "Ed25519, offline"), ("Updates", "Sparkle appcast"),
                                  ("Alerts", "Notifications")]):
        box(ax + 262 + i * 146, ay + 424, 136, 64, ti, su)
    text(ax + 262, ay + 530, "Local only. No account, no analytics, nothing uploaded.", 13, t["muted"], 450)

    # ── Helper panel ────────────────────────────────────────────
    hx, hy, hw, hh = 872, 32, 296, 560
    rect(hx, hy, hw, hh, t["panel"], t["line"], r=20)
    rect(hx + 20, hy + 20, 128, 26, t["root_bg"], r=13)
    label(hx + 34, hy + 38, "Runs as root", t["root"])
    text(hx + 20, hy + 80, "batteryhelper", 20, weight=750)
    text(hx + 20, hy + 102, "Launch daemon via SMAppService", 13, t["muted"], 450)

    box(hx + 20, hy + 128, 256, 132, "Charge policy", ["unplugged › safety floor ›", "calibration › heat ›",
                                                       "discharge › top-up ›", "limit and resting range"], accent=t["root"])
    label(hx + 20, hy + 300, "Writes", t["muted"])
    outs = [("Charging on / off", "SMC key CHIE"), ("MagSafe light", "SMC key ACLC"), ("Low Power Mode", "pmset")]
    for i, (ti, su) in enumerate(outs):
        box(hx + 20, hy + 312 + i * 76, 256, 64, ti, su, mono_sub=True)
    arrow(hx + 148, hy + 262, hx + 148, hy + 284, t["root"])

    # ── XPC link ────────────────────────────────────────────────
    mx1, mx2 = ax + aw + 4, hx - 4
    arrow(mx1, 250, mx2, 250, t["accent"])
    arrow(mx2, 300, mx1, 300, t["arrow"])
    text((mx1 + mx2) / 2, 218, "XPC", 13, t["accent"], 750, "middle", ls=1)
    text((mx1 + mx2) / 2, 241, "ChargeConfig", 11.5, t["muted"], 500, "middle", mono=True)
    text((mx1 + mx2) / 2, 322, "status", 11.5, t["muted"], 500, "middle", mono=True)
    text((mx1 + mx2) / 2, 352, "signed", 11.5, t["muted"], 450, "middle")
    text((mx1 + mx2) / 2, 368, "clients only", 11.5, t["muted"], 450, "middle")

    # ── Hardware band ───────────────────────────────────────────
    by = 640
    rect(32, by, W - 64, 88, t["hw"], t["line"], r=18, dash="5 5")
    label(56, by + 30, "macOS on Apple silicon", t["muted"])
    items = ["Battery and charger", "System Management Controller", "Power and energy counters", "Process accounting"]
    for i, s in enumerate(items):
        text(56 + i * 286, by + 62, s, 15, weight=600)
    arrow(ax + 124, by - 2, ax + 124, ay + 490, t["arrow"])  # readers pull from hardware
    arrow(hx + 148, hy + hh + 2, hx + 148, by - 2, t["root"])  # helper writes to SMC

    a("</svg>")
    return "\n".join(o)


if __name__ == "__main__":
    out = os.path.join(os.path.dirname(__file__), "..", "..", "docs", "images")
    os.makedirs(out, exist_ok=True)
    for name, theme in THEMES.items():
        with open(os.path.join(out, f"architecture-{name}.svg"), "w") as f:
            f.write(draw(theme))
    print("wrote", out)
