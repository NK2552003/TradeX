<div align="center">

<img src="assets/icon/logo.svg" alt="AlphaJournal Logo" width="88" height="88" />

# AlphaJournal

### **Journal with precision. Research with context. Execute with discipline.**

**The cross-platform trading journal, linked Markdown research desk, strategy playbook lab, market-intelligence terminal, trader community, and gateway-first AI Copilot — engineered for disciplined market participants.**

[![Version](https://img.shields.io/badge/version-1.0.0--beta.11%2B12-1D4ED8?style=flat-square)](pubspec.yaml)
[![Platform](https://img.shields.io/badge/platforms-Web%20%7C%20Android%20%7C%20iOS%20%7C%20macOS%20%7C%20Windows%20%7C%20Linux-0F172A?style=flat-square)](web/app-update.json)
[![Flutter](https://img.shields.io/badge/Flutter-3.47.9%20%C2%B7%20Dart%203.12-02569B?style=flat-square&logo=flutter)](pubspec.yaml)
[![Security](https://img.shields.io/badge/security-RLS%20%2B%20E2EE%20DMs%20%2B%20Server%20Entitlements-10B981?style=flat-square)](.github/SECURITY.md)
[![License](https://img.shields.io/badge/license-Apache--2.0-64748B?style=flat-square)](LICENSE)

[**Live Web App**](https://app.alphajournal.in) · [**Public Site**](https://alphajournal.in) · [**Community**](https://community.alphajournal.in) · [**Changelog**](CHANGELOG.md) · [**Engineering Contract**](AGENTS.md) · [**Report Issue**](https://github.com/NK2552003/TradeX/issues/new/choose)

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/landing/device_mac_dark.webp" />
  <source media="(prefers-color-scheme: light)" srcset="assets/landing/device_mac_light.webp" />
  <img src="assets/landing/device_mac_dark.webp" alt="AlphaJournal Desktop Trading & Research Workspace" width="92%" />
</picture>

</div>

---

> [!IMPORTANT]
> **Active Beta Status (`1.0.0-beta.11+12`):** AlphaJournal contains substantial multi-platform product functionality, automated CI/CD packaging, and layered server security, and remains under active release preparation while final production store signing/listings, live billing certification, hosted staging advisor sign-off, and legal review are completed. Do not represent the current tree as store-certified.

---

## ✨ What's New in `v1.0.0-beta.11` (Build 12 · 2026-12-24)

| Pillar | Shipped Capability & Engineering Safeguards |
| --- | --- |
| **🖼️ Universal In-Memory Image Uploads (`AppImagePicker`)** | Eliminated Web `"Could not load Blob from its URL. Has it been revoked?"` failures across **Community chart posts**, **Audio cover art**, **Profile photos**, **Private Messages**, **AI Copilot**, **Notes**, **Journal**, and **Strategies**. Reads bytes directly into memory with **magic-byte header verification**, strict size ceilings, live staged progress (`Preparing` → `Optimizing` → `Uploading`), automatic compression/WebP (`415`) fallback, and **owner-scoped PostgreSQL Storage RLS** across every bucket. |
| **🛡️ 7-Day Unpaid Verified Badge Revocation & Billing Alerts** | Shortened the unpaid subscription grace window to **7 days past expiry** in both `SubscriptionBadgePolicy` and locked-down `SECURITY DEFINER` SQL functions (`SET search_path = ''`, server-write GUC guards). Preserves **Desk Superadmin** and **Official Partner** role badges, dispatches **5-day expiry** and **48-hour final grace** warnings, deduplicates billing notifications, exempts critical payment/revocation alerts from Focus Mode, and routes taps straight to **Billing Settings**. |
| **🤝 Mutual-Follow Connections & Profile Header Polish** | Tapping **Followers** or **Following** opens a dedicated `TraderConnectionsPage` strictly gated to **mutual followers** on both client and server (`check_mutual_follow` & `get_profile_connections` RPCs) while keeping your own lists always visible. Aligned Share, Direct Message, and follow controls into one flush capsule row with accurate role & plan ticks. |
| **🔔 YouTube-Style Bell \| Following Split Pill & Full-Row Alerts** | Unified follower alert preferences and `Following`/`Subscribed` status into `AppFollowBellSplitButton` (compact icon-only mode on mobile with destructive `Unfollow` inside `AppTraderNotifySheet`), wrapped notification rows in opaque full-width `InkWell` targets (`minHeight: 64`), and hardened instant actor/discussion/post fallback routing. |
| **🎯 Strategy-Linked Topic Discussions & Author Lifecycle** | Launch Community Discussion Topics directly from your own Strategy Playbooks (`CommunityCreateTopicDialog`, verified for strategy ownership on the server). Discussion authors can edit full thread metadata and toggle **Open / Closed** status inline while moderator-locked threads remain protected from non-admin unlocking. |
| **🔒 Clean Public / Private Repository Boundary** | Relocated all confidential forward-only Supabase SQL migrations into `alphajournal-private/supabase/migrations/` with automated public-repo SQL leak guards in `scripts/verify_beta8_audit.py`. |

Full release history and migration notes live in [`CHANGELOG.md`](CHANGELOG.md).

---

## 🖥️ Multi-Device Experience

AlphaJournal runs from a single design-token-driven Flutter codebase (`lib/core/app-ui/` & `lib/core/flutter-ui/`) across **Web**, **Android**, **iOS**, **macOS**, **Windows**, and **Linux** — adapting seamlessly between dark and cool-slate (`#F7F9FC` / `#1D4ED8`) light themes, custom frameless desktop window chrome, and frosted mobile/tablet `QuietDock` navigation.

<div align="center">
<table>
  <tr>
    <td align="center" width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/landing/iphone_journal_risk_dark.webp" />
        <img src="assets/landing/iphone_journal_risk_light.webp" alt="Trade Journal & Risk Analytics" width="220" />
      </picture>
      <br /><sub><b>Trade Journal & R-Multiples</b></sub>
    </td>
    <td align="center" width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/landing/iphone_linked_notes_dark.webp" />
        <img src="assets/landing/iphone_linked_notes_light.webp" alt="Notion-Like Live & Markdown Research Notes" width="220" />
      </picture>
      <br /><sub><b>Live WYSIWYG + Markdown Notes</b></sub>
    </td>
    <td align="center" width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/landing/iphone_markets_dark.webp" />
        <img src="assets/landing/iphone_markets_light.webp" alt="Market Intelligence & Consolidated Indices" width="220" />
      </picture>
      <br /><sub><b>Market Intelligence & Watchlists</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/landing/iphone_community_dark.webp" />
        <img src="assets/landing/iphone_community_light.webp" alt="Trader Community & Topic Discussions" width="220" />
      </picture>
      <br /><sub><b>Community & Strategy Discussions</b></sub>
    </td>
    <td align="center" width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/landing/iphone_ai_copilot_dark.webp" />
        <img src="assets/landing/iphone_ai_copilot_light.webp" alt="Unified AI Copilot" width="220" />
      </picture>
      <br /><sub><b>Gateway-First Unified AI Copilot</b></sub>
    </td>
    <td align="center" width="33%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="assets/landing/ipad_workspace_dark.webp" />
        <img src="assets/landing/ipad_workspace_light.webp" alt="Tablet Multi-Pane Workspace" width="260" />
      </picture>
      <br /><sub><b>Multi-Pane Tablet & Web Desk</b></sub>
    </td>
  </tr>
</table>
</div>

---

## 🧩 Core Product Pillars

- **✍️ Writing Desk & Universal Link Graph:** Date-indexed workspace connecting private trades, research notes, strategy playbooks, `$TICKER` chips, backlinks, and command-palette (`⌘K` / `Ctrl+K`) navigation.
- **📒 Structured Trade Journal:** Long/short executions, entry/exit/stop/target/fees, automated P&L and R-multiple math, conviction/emotion/mistake tags, validated chart screenshots, equity curves, public/private sharing, and eligible PDF export.
- **📝 Research Notes (`NotionLiveEditor` + Markdown):** Dual-mode live `/` slash-block WYSIWYG and canonical GFM Markdown with unified single-line toolbar (`H1`–`H3`, checklists, inline code, tables, LaTeX math, Mermaid diagrams, dividers), voice dictation, and AI note refactoring.
- **🎯 Strategy Playbooks:** Setup checklists, risk parameters, revision history, linked journal evidence, win-rate telemetry, and 1-click promotion into **Strategy-Linked Community Discussion Topics**.
- **🧮 22 Trading, Options, Forex & Indian Tax Calculators:** Core position-sizing and risk calculators on Free; advanced options P&L, Black-Scholes Greeks, margin, pivot/Fibonacci, currency/pip, and turnover/tax tools on Basic & Pro.
- **🌍 Market Intelligence:** Consolidated **World Indices** and **Assets** tables, movers, screeners, fundamentals, holders, option snapshots, quote history, and server-mirrored watchlist price alerts (bounded preview on Free; full suite on Basic & Pro).
- **💬 Community, Topic Discussions & Live Audio Spaces:** Cashtags, `@mentions`, `#tags`, multi-select polls, spinning-vinyl audio posts, GitHub-style Q&A / Trade Thesis / Strategy Lab / Macro Debate forums with Accepted Answers, Bull/Neutral/Bear consensus meters, author Open/Closed lifecycle controls, mutual-follow connections, and YouTube-style Bell | Following split pills.
- **🔐 End-to-End Encrypted Private Messages:** Basic/Pro direct and group threads with E2EE envelopes, recovery keys, timed thread mutes, voice notes, validated media attachments, and shared AlphaJournal record cards.
- **🤖 Unified AI Copilot:** Gateway-first multi-provider streaming (`lib/core/ai/unified_ai_service.dart`), web/market research modes, citations, scenario matrices, tool approvals, schedules, voice, and user-scoped memory.
- **🏢 Partner & Desk Operations:** Server-verified Affiliate workspace (`affiliate.alphajournal.in`), locked-down Desk Superadmin console (`admin.alphajournal.in`), searchable in-app legal/publication library, and database-free static HTTPS update checks.

---

### Canonical Subdomain Surfaces

| Surface | Canonical Host | Responsibility |
| --- | --- | --- |
| **Public Site** | `alphajournal.in` / `www.alphajournal.in` | Product landing, auth entry, pricing, referral links, help & policies |
| **Trader App** | `app.alphajournal.in` | Writing Desk, Journal, Notes, Strategies, Calculators, Markets, Messages, AI, Settings |
| **Community** | `community.alphajournal.in` | Feeds, Topic Discussions, Strategy Hubs, Profiles, Mutual Connections, Live Spaces |
| **Affiliate** | `affiliate.alphajournal.in` | Partner applications, referral attribution, campaigns, assets, settlement rails |

Cross-subdomain session continuity across `*.alphajournal.in` is preserved via explicit origin allowlisting (`alphajournal.in`, `www`, `app`, `community`, `affiliate`) and secure parent-domain cookies — wildcard `*` credentialed CORS is prohibited.

---

## 📊 Plans & Server-Enforced Entitlements

Entitlements are enforced as a **five-layer security boundary** — before navigation, before mounting paid screens, before starting network/realtime queries, inside repositories/services, and again inside Edge Functions, RPCs, and PostgreSQL RLS. Client-supplied tiers and `user_metadata` are never trusted.

| Capability | Free | Basic (`₹299/mo` · `₹2,868/yr`) | Pro (`₹499/mo` · `₹4,788/yr`) |
| --- | --- | --- | --- |
| **Community, Topic Discussions & Follow Alerts** | Included (published quotas) | Included | Included |
| **Community Market Sidebar Preview** | Limited approved tickers & headlines | Full access | Full access |
| **Full Market Intelligence (World Indices & Assets)** | Locked | **Included** | **Included** |
| **Encrypted Private Messages (E2EE)** | Locked | **Included** | **Included** |
| **Core Trading Calculators** | Included | Included | Included |
| **Advanced Options, Forex & Tax Calculators** | Locked | **Included** | **Included** |
| **Watchlist Price Alerts** | Up to 3 active alerts | Up to 50 active alerts | Up to 50 active alerts |
| **Verified Trader Tick Badge** | Not included | **Blue Tick** (7-day unpaid grace) | **Gold/Orange Tick** (7-day unpaid grace) |
| **PDF Export & Highest AI / Desk Quotas** | Not included | Standard paid quotas | **Included (Highest quotas)** |

Canonical client policy lives in [`lib/core/data/app_entitlements.dart`](lib/core/data/app_entitlements.dart) and [`lib/core/config/customer_limitations.dart`](lib/core/config/customer_limitations.dart).

---

## 🗂️ Repository Identity & Split Layout

| Item | Canonical Value |
| --- | --- |
| **Product & user-facing name** | **AlphaJournal** |
| **Canonical version** | `1.0.0-beta.11+12` ([`pubspec.yaml`](pubspec.yaml)) |
| **Dart package / technical slug** | `alphajournal` |
| **Android / Apple bundle ID** | `com.nk2552003.alphajournal` |
| **Verified link & native scheme** | `https://*.alphajournal.in` + `alphajournal://` |
| **Public client repository** | [`NK2552003/TradeX`](https://github.com/NK2552003/TradeX) *(sole permitted TradeX identifier)* |
| **Private backend repository** | `NK2552003/alphajournal-private` *(SQL migrations, Edge Functions, ops tooling)* |

---

## 🛡️ Security & Responsible Disclosure

AlphaJournal treats user accounts, financial journals, encrypted messages, and billing state as Tier-2+ sensitive user data.

- ** Suspected or confirmed vulnerability:** Report privately via [**GitHub Security Advisories**](https://github.com/NK2552003/TradeX/security/advisories/new) — never open a public issue with exploit details, tokens, or PII.
- **Policy & Safe Harbor:** Read [`.github/SECURITY.md`](.github/SECURITY.md).
- **Bug & Feature Routing:** Follow [`.github/ISSUE_GUIDE.md`](.github/ISSUE_GUIDE.md) and the guided [Issue Forms](https://github.com/NK2552003/TradeX/issues/new/choose).
- **Contributing & UI Rules:** Read [`AGENTS.md`](AGENTS.md) and [`CONTRIBUTING.md`](CONTRIBUTING.md). All Flutter UI must compose components from `package:alphajournal/core/app-ui/app_ui.dart` and `package:alphajournal/core/flutter-ui/flutter_ui.dart`.

---

<div align="center">

**AlphaJournal** · Built for disciplined traders across Web, Mobile & Desktop · Licensed under [Apache-2.0](LICENSE)

</div>
