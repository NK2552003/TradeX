# Changelog

All notable AlphaJournal changes are recorded here.

AlphaJournal follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and semantic versioning. The canonical application version is `version: X.Y.Z+BUILD` in `pubspec.yaml`; Flutter propagates it to Android, iOS, macOS, Windows, Linux, and web release metadata.

## [Unreleased]

## [1.0.0-beta.11] - 2026-12-24

### Added

- **Combined Notification Bell + Following Split Pill (`AppFollowBellSplitButton`):** Unified the follower notification bell and `Following`/`Subscribed` control into a single YouTube-style rounded split pill (left alert bell icon, hairline divider, right follow status) across trader cards, profiles, post detail, follow views, and notification rows, with compact icon-only mode on mobile viewports and a destructive `Unfollow` option inside `AppTraderNotifySheet`.
- **Strategy-Linked Topic Discussions & Author Lifecycle Controls:** Added `CommunityCreateTopicDialog` (`From My Strategy` | `Custom Topic`) so traders can launch Community Discussion Topics directly from their own Strategies (`linkedStrategyId`, `isStrategyTopic`, `Strategy Lab` category, and attached `AppWritingPostAttachment.strategy`), alongside an inline **Author Controls Bar** (`Edit`, `Close Thread` / `Reopen`), a 1-tap reopen callout on `CommunityDiscussionDetailView`, and full topic, category, status, and attachment editing in `CommunityDiscussionComposer`.
- **Dedicated Mutual-Follow Followers & Following Screen (`TraderConnectionsPage`):** Tapping `Followers` or `Following` on any profile now opens a dedicated connections screen displaying **Followers** and **Following** tabs with search and live follow/bell controls, gated strictly to **mutual followers** for other traders' profiles while keeping your own lists always visible to you.
- **Upgraded Subscription Lifecycle Notifications (`Billing` Inbox Filter & Focus Mode Bypass):** Added `subscriptionExpiringSoon` and `subscriptionBadgeRevoked` notification types, a dedicated `Billing` filter pill with `Renew` / `Billing` quick actions routed straight to billing settings, deduplicated server alerts for subscription renewals, payment failures, 5-day expiry reminders, 48-hour pre-removal grace warnings, and verified badge removal notices, and Focus Mode exemption so critical billing alerts stay visible.
- **Expanded Regression & Security Test Suites:** Added unit, widget, and backend security tests across `test/features/community/community_ux_and_badge_policy_test.dart`, `test/features/settings_and_issues_test.dart`, and `alphajournal-private/test/security/backend_security_test.cjs` covering `AppFollowBellSplitButton`, notification tile routing, discussion author lifecycle & moderator-lock protection, strategy-linked topics, 7-day badge revocation, mutual-follow connections privacy, `AppImagePicker` magic-byte validation, avatar upload size checks, and subscription lifecycle alerts.

### Changed

- **Shortened Unpaid Verified Badge Removal Grace Period (`30 Days` → `7 Days`):** Updated both client `SubscriptionBadgePolicy` and server SQL (`20261224150000_seven_day_badge_expiry_and_media_storage_rls.sql`, superseding the initial 30-day window in `20261223120000`) so paid customer tiers and verified badges automatically revoke after **7 unpaid days past expiry** (with 48-hour pre-removal warnings), while keeping Admin (`user_admin`) and Official Partner (`affiliate`) role badges untouched.
- **Relocated Supabase SQL Migrations to `alphajournal-private`:** Moved forward-only database migrations (`20261222120000`, `20261223120000`, `20261224120000`, and `20261224150000`) out of the public `NK2552003/TradeX` repository into `alphajournal-private/supabase/migrations/` and enforced a public-repo SQL leak check in `scripts/verify_beta8_audit.py`.
- **Refined Light Theme Palette & Landing-Page `README.md`:** Overhauled the Light theme surface hierarchy (`#F7F9FC` cool-slate background with `#1D4ED8` Royal Cobalt accent), wired responsive font scaling (`context.fs`) across notifications and profile headers, and redesigned `README.md` into a product & engineering landing page.
- **Version Sync (`1.0.0-beta.11+12`):** Bumped canonical application version to `1.0.0-beta.11+12` (Android Google Play `versionCode: 12`) across `pubspec.yaml`, `web/app-update.json` (all 6 target platforms), `packaging/windows/alphajournal.iss`, `assets/legal/publication_library.json`, `README.md`, and `scripts/verify_beta8_audit.py`.

### Fixed

- **Image Uploads Across the Entire App (`AppImagePicker` & Storage Fallbacks):** Resolved the `"Could not load Blob from its URL. Has it been revoked?"` failure caused by the Flutter Web image picker's built-in resizer creating temporary browser `blob:` URLs before files were read. All image upload flows (**Community chart posts**, **Audio cover art**, **Profile photos**, **Private Messages**, **AI Copilot**, **Notes**, **Journal**, and **Strategies**) now read image bytes directly into memory with live staged upload feedback and automatic fallback when image optimization or WebP (`415`) upload is rejected.
- **Profile Photo Upload Staged Progress, Header Action Bar & Role Badges:** Fixed profile photo uploads with live staged progress (`Preparing` → `Optimizing` → `Uploading`), aligned Share, Direct Message, and the combined Bell | Following split pill onto one flush capsule row on `TraderProfilePreviewPage`, and decoupled `identityRole` from public trader tabs so Desk Superadmin (`DESK SUPERADMIN` + Red tick), Official Partner (`OFFICIAL PARTNER` + Orange tick), and 7-day lapsed customer badges render accurately everywhere.
- **Full-Row Notification Tile Taps, Mobile Overlay & Routing:** Fixed mobile notification overlay transparency overlap, wrapped `AppNotificationTile` with opaque `Material` full-width `InkWell` hit targets (`minHeight: 64`), made read-marking non-blocking (`unawaited`) with `skipDedup: true` for instant repeat taps, added `NotificationRouter.hasHost`, and routed actor/discussion/post fallbacks cleanly without dead-ending.
- **Clean Borderless Auth Consent UX & Analyzer/Compiler Cleanliness:** Removed the redundant Terms & Privacy consent checkbox gate from Sign-In (`LoginPage`, retaining the passive legal footer links), removed bordered card wrappers (`asCard: false` and transparent borderless containers) around Sign-Up and OAuth Legal Onboarding consent checkboxes while preserving full-row `44dp` tap targets, and resolved all Dart analyzer/compiler diagnostics across `AppFollowBellSplitButton` (`UiSize.xl`), `FreshLaunchCoordinator` Web JS interop, `CommunityRepository`, `CommunityDiscussion` (`isClosed`, `strategyLab`, `AppWritingPostAttachment.strategy`), `TraderConnectionsPage`, `ProfileSettingsPage`, `TraderProfilePreviewPage`, `AppImagePicker`, and widget/unit tests.

### Security

- **Magic-Byte & Size Ceiling Validation:** Every uploaded image is verified by its actual file header bytes (`JPEG`, `PNG`, `WebP`, `GIF`) and bounded by strict size ceilings (`10 MB` avatars/workspace, `20 MB` community media) before compression or upload.
- **Owner-Scoped Storage RLS Policies:** `avatars` and all media/attachment buckets (`community-attachments`, `note-attachments`, `journal-attachments`, `strategy-attachments`) enforce authenticated user-folder ownership (`(storage.foldername(name))[1] = auth.uid()::text`) on `SELECT`, `INSERT`, `UPDATE` (`USING` + `WITH CHECK`), and `DELETE` policies in PostgreSQL.
- **Server-Enforced Strategy Ownership, Discussion Locks & Mutual-Follow Privacy:** Only a strategy's owner can create a linked strategy topic (`create_community_strategy_topic`), only a discussion's author or an admin can edit or toggle `open`/`closed` (`set_discussion_status` & `guard_discussion_author_update`), moderator-locked threads remain protected from non-admin unlocking, and `check_mutual_follow` / `get_profile_connections` verify mutual-follow status on the server before returning another trader's Followers or Following lists.
- **Server-Enforced 7-Day Badge Revocation & Anti-Self-Elevation:** Verified badge removal after 7 unpaid days and billing column protection run inside locked-down `SECURITY DEFINER` database functions (`SET search_path = ''`, explicit `alphajournal.server_profile_write` transaction guard, daily `pg_cron`-ready `revoke_expired_subscription_badges()` sweep) preventing client-side self-elevation while preserving Admin and Partner role badges and routing deduplicated revocation alerts straight to billing settings.

## [1.0.0-beta.10] - 2026-12-22

### Added

- **Automatic Fresh-Open Live Refresh (`FreshLaunchCoordinator` & `StaleCacheStore` Launch Boundary):** Added `lib/core/cache/fresh_launch_coordinator.dart` (`_stub.dart` / `_web.dart`) and launch-boundary freshness tracking in `StaleCacheStore` so every cold/fresh app open (when not already alive in OS Recents / recent windows) and every fresh browser tab/window open (not restored via `back_forward` history or an already-open tab) automatically fetches live refreshed data across **Community**, **Notes**, **Journal**, **Strategies**, **Market Intelligence / Community Preview**, **Watchlists**, **Private Messages**, **Pricing / Entitlements**, and **Settings**, while keeping persisted caches intact for instant first paint and offline fallback.
- **One-Shot Web Fresh-Open Auto-Update:** `AppUpdateCoordinator` now force-checks `app-update.json` on fresh launches and, on Web fresh opens only, automatically applies a newly deployed web build once per version (guarded via `sessionStorage` to prevent reload loops) while keeping warm OS Recents / recent-window resumes passive and non-disruptive.
- **Fresh-Launch & Cache Regression Tests:** Extended `test/core/cache/stale_cache_store_test.dart` to verify pre-launch cache invalidation, offline fallback preservation, post-launch warm-resume freshness, read vs. write-heartbeat throttle separation, and Web navigation classification (`navigate`, `reload`, `back_forward`, active window).

### Changed

- **Unified Single-Line Live Editor Toolbar & Dark-Mode Rendering:** Merged `H1`, `H2`, `H3`, `To-do`, `Inline code`, `Divider`, `Undo`, and `Redo` into one cohesive single-line `UiEditorToolbar` pill across `NotionLiveEditor` and `VisualPageEditor`, with explicit theme-aware `DefaultStyles` colors fixing black text in dark mode, true `<hr>` ↔ `---` horizontal divider round-tripping, and full-body Post Live Preview rendering.
- **Version Sync (`1.0.0-beta.10+11`):** Bumped application version to `1.0.0-beta.10+11` (Android Google Play `versionCode: 11`) and synchronized `pubspec.yaml`, `web/app-update.json` (including release `changes` across all 6 platforms), `packaging/windows/alphajournal.iss`, `assets/legal/publication_library.json`, and `scripts/verify_beta8_audit.py`.

### Fixed

- **Journal Remotely Deleted Entries Resurrecting from Local Cache:** Fixed `JournalRepositoryImpl._fetchFromSupabase()` to preserve only unsynced non-UUID local drafts (`!_isUuid(t.id)`) so trades hard-deleted remotely are never re-added as zombie records from disk cache.
- **Warm OS Recents / Tab Switch Realtime Thrashing:** Fixed `NotesRepositoryImpl`, `JournalRepositoryImpl`, `StrategiesRepositoryImpl`, `WorkspacePostService`, `CopilotController`, `MessagesRepository`, and `CommunityRepository` visibility-resume paths so returning from OS Recents or switching browser tabs no longer tears down active Realtime channels or spams redundant workspace/message/counter syncs within the freshness cooldown window.
- **Watchlist Price Alerts Permanently Empty After Cold Start:** Fixed `WatchlistAlertsRepository.fetchAll()` never to lock `_loaded = true` when invoked before authentication finishes restoring, scoped alert caches by `user.id`, and deduplicated concurrent in-flight fetches (covered by `test/features/watchlists/watchlist_alerts_repository_test.dart`).
- **Cross-Account Local AI Settings Leakage:** Fixed `AiSettingsRepositoryImpl._hydrateLocal()` so signed-in users only read their user-scoped preference key and never inherit pre-login or prior-account values from the unscoped fallback key.
- **Offline Cold-Start Crash in Pricing Catalogue Refresh:** Guarded `CustomerLimitations.refreshPublishedCatalogue()` so an offline fresh launch cleanly retains the hydrated cached pricing catalogue instead of throwing an uncaught network exception.
- **Stale Community Comments & Market Preview on Fresh Open:** Reconciled full comment trees (`afterCreatedAt: null`) on fresh opens in `CommunityRepository._loadCommentsForPostInternal()`, guarded `notifyListeners()` against disposed state in `fetchFromSupabase()`, and updated `AssetMarketRepository` to prioritize live network quotes/news on fresh opens before falling back to cached snapshots if offline.
- **Stale `web/app-update.json` Changes Feed:** Replaced outdated `1.0.0-beta.7+8` notes inside `web/app-update.json` with accurate `1.0.0-beta.10+11` release notes and automated cross-file version drift verification in `scripts/verify_beta8_audit.py`.

## [1.0.0-beta.9] - 2026-12-22

### Added

- **Notion-Like Live WYSIWYG Editor (`NotionLiveEditor`):** Added a live visual block editor backed by canonical Markdown (`lib/core/markdown_kit/notion_live_editor.dart`, built on `flutter_quill` and `markdown_quill`) with live `/` slash block commands (headings, checklists, bullet/numbered lists, quotes, code blocks, dividers, trade thesis & setup templates), real-time Markdown typing shortcuts (`# `, `## `, `### `, `- `, `1. `, `> `, `[] `), and `Live` / `Markdown` mode switching across **Notes**, **Journal**, **Strategies**, and **Community Post Create/Edit**.
- **Strict `@gmail.com`-Only & Existing-Account Auth Enforcement (`AuthEmailPolicy`):** Restricted Sign-Up, Sign-In (email), Password Reset, OTP verification, and Google OAuth to valid `@gmail.com` addresses (blocking non-Gmail domains, `+` aliases, and dot-alias duplicates inline before dispatching any network call or creating database entries), plus pre-flight RPC verification (`check_gmail_signup_eligibility`, `check_registered_gmail_account`) so non-existent accounts never trigger reset emails or OTP sends.
- **Client & Server Throttling Framework (`ActionThrottleGuard` & `TrailingThrottle`):** Added zero-dependency single-flight locks, sliding-window rate limits, HTTP 429 / Supabase rate-limit cooldown detection with live UI countdown callouts (`Wait Ns…`), and scroll/animation throttling for high-traffic resilience.
- **Forward-Only Supabase Security Migration (`alphajournal-private/supabase/migrations/20261222120000_gmail_only_auth_throttling_and_strict_editor_rls.sql`):** Enforces strict `@gmail.com` triggers on `auth.users` and `public.profiles`, private rate-limiting (`alphajournal_private.consume_rate_limit`), rate-limited pre-flight auth RPCs, strict owner/author RLS (`USING` + `WITH CHECK`) and ownership immutability triggers across `trader_notes`, `journal_entries`, `strategies`, `strategy_versions`, `community_posts`, `community_discussions`, and `community_discussion_replies`, plus additive `editor_mode` columns and high-traffic composite indexes.
- **Automated Regression & Audit Verification:** Added Dart unit/widget tests (`test/features/auth/gmail_only_and_throttling_test.dart`, `test/core/markdown_kit/notion_live_editor_and_discussion_stats_test.dart`) and automated repository audit runner (`scripts/verify_beta8_audit.py`).

### Changed

- **Higher Android R8 Full Mode DEX Optimization, Shrinking & Obfuscation:** Enabled `-repackageclasses ''` and `-allowaccessmodification` in `android/app/proguard-rules.pro` and replaced broad package wildcard `-keep` rules (`io.flutter.**`, `com.nk2552003.alphajournal.**`, `com.google.android.play.core.review.**`, `com.google.android.gms.tasks.**`) with minimal reflection/JNI entrypoints (`GeneratedPluginRegistrant.registerWith` and `FlutterJNI`), allowing R8 Full Mode and AAR consumer rules to optimize, shrink, and obfuscate significantly more bytecode.
- **Strict Owner & Author Editing Policies:** Locked Note, Journal, Strategy, and Community Post editors to read-only preview mode (`canEdit = false`) whenever the active user does not own or author the record, blocking toolbar actions, saves, revisions, and deletions client-side in sync with database RLS.
- **Lightweight Landing Page & Public Site Resilience:** Throttled landing page section scroll-tracking (`80ms` `TrailingThrottle`), paused off-screen hero typing/caret timers via `TickerMode.valuesOf(context).enabled`, and added stale-cache + 429 cooldown protection in `DatabasePublicSiteRepository` for high-traffic landing and pricing loads.
- Bumped application version to `1.0.0-beta.9+10` (Android Google Play `versionCode: 10`) and synchronized release version metadata across `pubspec.yaml`, Windows installer defaults (`packaging/windows/alphajournal.iss`), and in-app Help Centre release notes (`assets/legal/publication_library.json`).

### Fixed

- **Topic Discussion Overlay Right-Side Spacing & Reply Count Mismatch:** Fixed `AppDiscussionStatsBar` and `CommunityDiscussionDetailView` flex alignment so right-side discussion metrics (`view`, `participant`, `replies`, `saved`, `share`) sit flush against the right edge with no irregular trailing space (with unbounded-constraint `LayoutBuilder` guards), and aligned the top reply count with total visible replies (including nested replies).
- **Login & OTP Resilience:** Fixed `LoginPage` to default to `SupabaseAuthBackendService.instance` when Supabase is configured; added `try`/`catch`, strict `@gmail.com` validation, and `ActionThrottleGuard` cooldown syncing to `OtpVerificationPage` so network or rate-limit errors never leave verification stuck loading; guarded `AuthWrapper` post-encryption navigation with `mounted`.
- **Android Google Play Release & Device Compatibility:** Marked `android.hardware.microphone` as `required="false"` in `AndroidManifest.xml` so tablets/devices without microphones remain eligible on Google Play, declared `ACCESS_NETWORK_STATE`, and added `android:fullBackupContent="false"` for Android 6–11 backup parity.
- **Live Editor Safety & Analyzer Cleanliness:** Guarded `NotionLiveEditor` insert offsets against zero-length documents, aligned theme tokens (`colors.surfaceMuted`, `context.radius(...)`), and resolved all Dart analysis diagnostics across editor, landing, and test files.

## [1.0.0-beta.7] - 2026-12-07

### Added

- **Lightweight Public Registration Capacity RPC (`get_signup_capacity_status()`):** Added forward-only Supabase migration `20261208070000_raise_user_cap_1000_and_status_rpc.sql` exposing strictly `{ is_open, cap }` with `SET search_path = ''` and bounded `LIMIT 1000` counting so Onboarding, Login, and Signup immediately reflect capacity state without querying `public.profiles` as `anon` or exposing profile rows / exact user counts.
- **Bounded Batch Hydration for Linked Discussions:** Added `CommunityDiscussionsRepository.fetchDiscussionsByIds()` and `fetchRepliesByIds()` (single `.inFilter` queries with in-flight deduplication and best-effort author/topic metadata enrichment) plus `stripDiscussionMarkdownExcerpt()` exported from `lib/core/app-ui/blocks/discussion_blocks.dart`.

### Changed

- **Registration Capacity Raised (`100` → `1,000`):** Raised the non-admin registration cap from `100` to `1,000` users across both `public.enforce_user_registration_cap()` (`BEFORE INSERT` on `public.profiles`) and `AuthRepository.maxRegisteredUsersCap`, with dynamic formatted notices and button label (`Registration Closed (1,000/1,000 Full)`).
- **Discussion Detail Stats Bar (`AppDiscussionStatsBar`):** Balanced 5-metric desktop/side-sheet wrapping into an even `3:2` two-row layout (eliminating the orphaned `4:1` share row) while remaining single-row when space permits; switched mobile viewports to compact icon + tabular number only with `Tooltip` and `Semantics` labels.
- **Linked Discussion Post Preview Card (`AppDiscussionShareCard`):** Anchored `Join Discussion →` and the `#N` badge pill flush to the right edge (with overflow-safe right-aligned stacking on narrow `320px` mobile at `1.2×` text scale), stripped raw Markdown markers from excerpts and quoted replies, and fixed singular/plural telemetry (`1 reply`, `1 view`, `1 vote`).
- Bumped application version to `1.0.0-beta.7+8` (Android Google Play `versionCode: 8`) and synchronized `web/app-update.json` across all target platforms.

### Fixed

- **Detached Topic Discussion Preview on Second Load (App & Web):** Persisted `quoted_discussion_id`, `quoted_discussion_reply_id`, `quoted_discussion`, and `promoted_discussion_id` in `CommunityCacheCodec`; batch-hydrated quoted discussions on feed page loads and single-post deep links (`CommunityRepository._hydrateQuotedDiscussions`); and wired `CommunityPostCard` to reactively listen and render a clickable fallback card while hydrating (with scheduler-safe `setState` deferring during composer disposal).
- **Email & Google OAuth Registration-Cap Error Mapping:** Mapped both explicit trigger errors (`P0001` / `Platform capacity reached`) and generic Supabase Auth `"Database error saving new user"` rejections (when `get_signup_capacity_status()` reports closed) to the canonical user-friendly message across email signup, direct web Google OIDC, web redirect callbacks, and native Android/iOS auth stream `onError` callbacks.
- **Android 15 (SDK 35+) Backward-Compatible Edge-to-Edge:** Added `enableEdgeToEdge()` in `MainActivity.onCreate()` (pinning `androidx.activity:activity-ktx:1.13.0`), verified `SafeArea` / `MediaQuery.paddingOf` / `viewInsetsOf` inset handling across shells, drawers, and dialogs, and confirmed zero app-side `Window.setStatusBarColor` / `Window.setNavigationBarColor` usages remain (flagged Play Console frames deobfuscate solely to `androidx.activity.EdgeToEdgeApi*` and RevenueCat `EdgeToEdgeApi*` backward-compat classes).
- **Discussion Comment RLS Infinite Recursion (`42P17`):** Replaced the self-referencing parent-reply check inside `community_discussion_replies_insert` with a non-recursive private helper `tradex_private.is_valid_discussion_parent_reply(uuid, uuid)` (`20261208060000_fix_discussion_replies_insert_rls_recursion.sql`).

## [1.0.0-beta.6] - 2026-12-07

### Fixed

- **Android App Links on `www`:** Added the Digital Asset Links statement for the AlphaJournal Android package and kept `www.alphajournal.in/.well-known/assetlinks.json` on the `www` host so Android verification does not follow the Worker’s canonical-host redirect.
- **Android 15 edge-to-edge system bars:** Removed explicit status and navigation bar color settings that map to deprecated Android window APIs while preserving edge-to-edge layout and theme-aware system bar icon contrast.

### Changed

- **Backend CI/CD location:** Moved the backend validation, market sync, and Cloudflare deployment workflows plus their CI-only support scripts into TradeX. Backend services, database migrations, and Worker source remain in the private repository; workflows use a read-only private-repository token.

## [1.0.0-beta.5] - 2026-12-07

### Added

- **Community Topic Discussions (GitHub Discussions-style trading forums):** Topic-scoped (`Discussions` tab in every Topic Hub) and global `Discussions` board supporting 6 trader categories (`Q&A`, `Trade Thesis`, `Strategy Lab`, `Macro Debate`, `Catalyst Tracker`, `Ideas & Desk`), author-verified **Accepted Answers** spotlight on Q&A threads, discussion & reply upvoting (`AppDiscussionUpvoteButton`), 2-level threaded replies with debate stance filters, Bull / Neutral / Bear **Community Consensus Meter** (`AppDiscussionConsensusMeter`), **Watch / Subscribe** alerts, moderator lock/close/pin controls, and canonical verified Universal Links (`https://community.alphajournal.in/community/discussion/<id>` and `alphajournal://discussion/<id>`).
- **Feed ↔ Discussion Bridge & Universal Linking:** 1-click **Share to Post** from any Topic Discussion or standout Accepted Answer (embedding a live interactive `AppDiscussionShareCard` inside `CommunityComposerCard` and `CommunityPostCard`), **Promote to Topic Discussion** from a post author's options sheet, and universal inline Markdown discussion linking & live preview cards (`discussion_embed_block.dart`, `discussion_embed_registry.dart`, `CommunityDiscussionPicker`) across Notes, Journal, Strategies, Copilot, and Community views.
- **Custom `#Tag` & Topic Creation + Live Server Autocomplete:** Normalized `public.community_tags` catalog and `public.community_post_tags` index, inline `+ Create #tag` action inside live `@mention` / `#tag` / `$ticker` autocomplete (`CommunityMentionAutocomplete`) across post, comment, and discussion composers, and rate-limited custom Topic creation (`create_or_get_community_topic`).
- **Community Composer & Comment Upgrades:** Local draft persistence with non-intrusive restore/discard bar, automatic HTTPS link previews (`fetch-link-preview` Edge Function with SSRF & allowlist guards), multi-select polls with voted-option edit locking & UUID preservation, scheduled publishing (`pg_cron`), content warnings & NFA disclosures, reply-audience enforcement (`Everyone`, `Following`, `Mentioned`), and full comment edit / pin / delete lifecycle with `Replying to @handle` attribution.
- **Custom Theme-Matched Desktop Window Chrome (macOS & Linux):** Frameless native window chrome with custom theme-synced titlebar and window controls (`AppDesktopWindowFrame`, `AppDesktopWindowBar` via `com.nk2552003.alphajournal/window_chrome` in `MainFlutterWindow.swift` and `my_application.cc`), live focus/maximize/fullscreen syncing, double-click zoom, 8-edge Linux resize dragging, and `#0D0C0B` initial startup background.
- **Custom Community SVG Navigation Icon (`AppCommunityIcon`):** Pure-Dart 4-node network glyph matching `assets/icon/community-outline.svg` (unselected) and `assets/icon/community-filled.svg` (selected) wired across the desktop left sidebar rail, mobile/tablet `QuietDock` (`AppQuietDockIconOverlay`), landing preview dock, and web cross-subdomain skeleton veil.
- **Verified Tier Badge on Left Sidebar User Avatar:** Added color-coded verified tick badge (`Admin`: red, `Pro`: orange, `Basic`: blue, `Free`: hidden) with surface cutout ring to the collapsed left-sidebar rail avatar and synced expanded `AppNavUserTile` badge colors.
- **Android Adaptive Icons & Canonical Icon Generator:** Added `android/app/src/main/res/mipmap-anydpi-v26/ic_launcher{,_round}.xml` (Android 8+ adaptive + Android 13+ monochrome Material You themed icons) and `scripts/render_app_icons.dart` to regenerate raster masters directly from `AppLogoMark`.
- **WebGL2 Context-Loss Recovery Guard:** Added non-looping `webglcontextlost` / `webglcontextrestored` handling in `web/flutter_bootstrap.js` and `web/index.html` (`Code: ERR_WEBGL`) that preserves single transient CanvasKit canvas recreation and active OAuth callbacks.
- **Shared `app-ui` Components & Regression Coverage:** Exported `AppDiscussionUpvoteButton`, `AppDiscussionRowCard`, `AppDiscussionRowSkeleton`, `AppDiscussionReplySkeleton`, `AppDiscussionDetailSkeleton`, `AppDiscussionShareCard`, `AppDiscussionConsensusMeter`, `AppCommunityIcon`, `AppQuietDockIconOverlay`, and `AppDesktopWindowFrame` via `lib/core/app-ui/app_ui.dart`, backed by backend RLS/migration tests, Node startup/WebGL tests, and Flutter widget regression suites (`shell_and_discussions_polish_test.dart`, `desktop_window_bar_test.dart`, `ui_select_and_callout_test.dart`, `community_discussions_test.dart`, `discussion_linking_everywhere_test.dart`, `community_rendering_tags_and_interactions_test.dart`).
- **Discussion Skeletons, Pagination & Lazy Loading:** Added realistic `AppDiscussionRowSkeleton`, `AppDiscussionReplySkeleton`, and `AppDiscussionDetailSkeleton` loading states across the Discussions board and detail reader; bounded offset pagination (`defaultPageSize: 12`, `defaultReplyPageSize: 25`, `limit + 1` lookahead, 45s per-page TTL cache, in-flight deduplication); `UiPagination` footer controls; and lazy `ListView.builder` / `SliverList.builder` reply windowing with scroll-near-bottom auto-load.

### Changed

- **Unified Brand Logo & App Icons Everywhere:** Replaced the legacy glossy glass/aurora icon across `assets/icon/`, `web/` (favicons, PWA icons, Google OAuth logo, `nav_transition.js` sidebar badge), Android mipmaps & notification status-bar icon (`ic_stat_alphajournal.xml`), iOS AppIcon (opaque sRGB), macOS HIG AppIcon, and Windows multi-size `app_icon.ico` with the canonical `AppLogoMark` design used in the left sidebar.
- **Minimal Two-Tier Left Sidebar & Polished Surfaces:** Refined the desktop left sidebar into a `56px` primary icon rail + `252px` secondary sublist panel, redesigned responsive `UiCallout` / `UiToast` / `AppLiveNotificationBanner` layouts, and tightened dropdown arrow spacing in `UiSelect` / `UiSelectNative`.
- **Desktop Settings Direct Sub-Section Entry:** On desktop (`> 1024px`), Settings now opens directly onto the active sub-section (`Profile` for Trader/Affiliate, `App settings` for Admin) with accurate breadcrumbs instead of repeating the chooser already shown in the secondary sidebar; mobile and tablet retain the overview list.
- **Unified Global Header Icon Sizing:** Matched `AppTopBar` icon sizes to the desktop sidebar rail (`19px` responsive) and mobile/tablet `QuietDock` (`AppMobileDockMetrics.iconSize`) with aligned `32–36px` button extents and notification badge positioning.
- **Responsive Community Discussions Toolbar:** Tailored mobile (`< 560px`), tablet (`560–819px`), and desktop (`>= 820px`) toolbars built on `context.uiText` Appearance tokens with an active-filter `Reset` button.
- **Post-Style Discussion Reactions, Card Alignment & Detail Redesign:** Replaced the vertical discussion reaction menu with a horizontal floating emoji pill (`UiDropdownMenu(axis: Axis.horizontal)` with desktop hover scale and descriptive tooltips matching feed posts); anchored `#N` and `Share to Post` flush right inside `AppDiscussionRowCard` (with compact overflow-safe mobile stacking); and redesigned the `CommunityDiscussionDetailView` body/action card with unified desktop control heights (`>= 44dp` mobile touch targets), singular/plural tabular stats, split desktop meta & engagement/tools rows, restrained `UiVariant.soft` active tints, and a non-truncated `Cite` trigger.
- **Free-Tier-Only Upgrade Button:** Restricted the sidebar header and user-menu `Upgrade` CTA strictly to Free-tier customers (hidden on Basic, Pro, Affiliate, and Admin).
- Bumped application version to `1.0.0-beta.5+6` (Android Google Play `versionCode: 6`) and synchronized `web/app-update.json` across all target platforms.
- Added Appearance `Reduce Motion` toggle and cross-subdomain Appearance zoom / text-size / `NotoSans` synchronization across `*.alphajournal.in`.

### Fixed

- **Search Button "Page Not Found" & Dead Skeleton:** Replaced broken `/search` fallback routing on Settings, Calculators, Notifications, Affiliate, and Admin screens with the interactive global `AppCommandPalette` (`showDialog` on desktop, `UiDrawer` on mobile/tablet) and registered `search` and `notifications` as valid single-segment routes kept on the active subdomain.
- **Community Initial Load "Loading workspace" Flash:** Made `AccountAccessGate` destination-aware (rendering `UiSkeleton.community()` on Community routes and `community.*` hosts) and guarded persisted `'workspace'` restoration on `community.*` hosts during initial login/load.
- **Mobile/Tablet Discussions Appearance, Inset & Narrow Overflow:** Added floating header top safe-area clearance on `CommunityDiscussionsBoardView` and `CommunityDiscussionDetailView`, removed hardcoded `fontSize` overrides so Appearance scaling applies cleanly, and fixed a `36px` author-row overflow at `320px` width in `AppDiscussionRowCard`.
- **Discussion Composer Desktop Trade Setup Layout:** Fixed unbounded `Expanded` / `UiField` constraints on desktop trade setup inputs.
- **Desktop Discussion Disposed-Repository Crash, Duplicate Overlay & Stale URLs:** Promoted `CommunityDiscussionsRepository` ownership to `AppScaffold` (lazy `autoFetch: false`), added `deactivate()`/`activate()` scope cleanup and `isDisposed` teardown guards so same-frame sidebar tab swaps never dispose a borrowed repo; added single-panel tracking and route-echo deduplication so desktop discussion overlays never stack twice; restored the active destination URL when collapsing desktop/mobile Discussion, Post, Market, Messages, and Writing Desk overlays (with stacked Post ↔ Discussion URL restoration and browser Back overlay dismissal); and routed `AppLinkKind.communityDiscussion` deep links to `community_discussions`.
- **Community Feed PostgREST & Anonymous Read Hardening:** Added explicit `!community_poll_options_poll_id_fkey` embed hint and `onConflict: 'poll_id,option_id,user_id'` on single-vote upserts alongside forward-only RLS/index hardening to eliminate HTTP 300 (`PGRST201`) and anon admin-helper read errors.
- **Reduced GPU Blur Framebuffer Pressure:** Grouped `QuietDock` quick-grid and landing preview FAB backdrop blurs with `BackdropGroup` / `BackdropFilter.grouped` and guarded degenerate `0`-sigma blurs in `UiDialog` and landing scrims to reduce WebGL2/GLES3 shader and framebuffer load.
- **Desktop Post Overlay `•••` Dropdown Positioning:** Resolved trigger coordinates and viewport clamping inside `UiDropdownMenu`, `UiPopover`, and `UiSelect` in the target `Overlay` coordinate space so comment/post option menus inside desktop side-sheet overlays open directly above the trigger instead of shifting onto the background feed pane.
- **Desktop Floating Notifications Overlay & Smooth Fade Transitions:** Restored floating outer padding (`theme.spacing.md`) and all-corner `theme.radii.xl` rounding on desktop/tablet `AppNotificationsOverlay`, and added smooth `FadeTransition` + subtle glide/scale enter & exit animations honoring `Reduce Motion`.
- **Mobile Notification Overlay Appearance Parity:** Ensured mobile `AppNotificationsOverlay`, `AppLiveNotificationBanner`, and `AppCompactBottomSheet` inherit Appearance zoom, text size, `NotoSans` typography, and `Reduce Motion` settings cleanly.
- **Markdown & Social Token Rendering:** Unified Markdown + `@mention` + `#hyphen-tag` + `$TICKER` (`$M&M`, `$BAJFINANCE.NS`) rendering while protecting email addresses (`trader@gmail.com`) from false mentions and currency ranges (`$100-$120`) from false LaTeX math parsing.

## [1.0.0-beta.4] - 2026-12-06

### Added

- **Rich mobile & web push notifications:** Android monochrome status bar icon (`ic_stat_alphajournal`), `#10B981` notification accent, 5 Android notification channel groups and 13 channels matching FCM payloads (`flutter_local_notifications` 22.3.3 + core library desugaring), iOS `aps-environment` entitlement and 9 `UNNotificationCategory` quick-action sets (`Open`, `Mark as read`, `Snooze trader 7d`, `Snooze 1h`, `Join Live`, `View Profile`, `View Chart`, `Rate App`, `Review Security`), and native OS notification settings / App Info bridges.
- **Per-trader follower alert bells:** `AppTraderNotifyBellButton` and compact `AppTraderNotifySheet` (`All posts`, `Highlights`, `Off`, `Live rooms`, `Shared notes & setups`, and 7-day snooze) integrated across trader profiles, follow lists, post options sheets, and follow-back notification rows.
- **Watchlist price alerts:** `WatchlistAlertsRepository` and `AppTickerAlertSheet` (`Rises above` / `Drops below` + optional repeat after 4h cooldown) on market instrument views with tier-aware caps (Free: 3 active alerts; Basic / Pro: 50 active alerts) mirrored on the server.
- **Unified Notification Center & live glassmorphic banner:** `AppNotificationsCenterBody`, `AppNotificationTile` (stacked multi-actor avatars, thumbnails, swipe-right read/unread, swipe-left archive with Undo, long-press quick-actions peek sheet, inline `Follow back` / `Join Live` / `Rate` CTAs), filter pills (`All`, `Following`, `Replies & @`, `Follows`, `Live`, `Messages`, `Markets`, `System`), `Unread only`, search, 1-tap **Desk Focus Mode** (2h), `Mark tab read`, `Archive read`, and top-floating `AppLiveNotificationBanner` with touch-to-pause auto-dismiss.
- **Upgraded Notification Settings:** 4-point Delivery Health diagnostics (`Device permission`, `Push credentials`, `Android notification channels`, detected timezone offset), server rate-limited **Send test notification** check, registered devices manager with remove action, collapsible Android OEM battery optimization guide (Xiaomi, Samsung, OnePlus, Vivo, Realme), lock-screen preview selector (`Full`, `Sender only`, `Private` with strict E2EE redaction), instant vs. evening digest cadence, Followed Trader & Active Price Alerts managers, 17 fine-grained event switches, and on-device IST weekend / NSE holiday-aware trading desk reminders (pre-market, post-market, weekly reflection, streak saver, consecutive-loss discipline guard).
- **Compact floating bottom popup sheets & 2-hour experience rating system:** `AppCompactBottomSheet`, foreground-only `AppUsageTracker` (7,200s active time + `>= 2` sessions + `>= 3` meaningful actions + 24h friction grace period + 14d snooze / 30d dismiss / 180d post-submit cooldowns), `AppEngagementPromptCoordinator`, and store-policy-compliant `AppExperienceReviewSheet` (backed by native Google Play Review SDK `2.0.2` and Apple `StoreKit` method channel bridges for full AGP 9 built-in Kotlin compatibility) with equal Google Play / App Store rating and private feedback options across all `1★–5★` ratings, plus manual access in **Help and policies** and an Admin ratings summary card.
- **Timed DM thread mute:** Per-conversation mute durations (`1 hour`, `8 hours`, `7 days`, `Until I turn it back on`, and `Unmute`) backed by `chat_participants.muted_until`.
- **Unified deep-link `NotificationRouter`:** Single routing hub across cold-start/resume FCM, local notification actions, foreground banners, Web Push clicks, Notification Center taps, and `/open/notification/:id` & `/open/review` universal/custom-scheme links with 3-second deduplication, 10-minute auth-replay queue, active-context banner suppression, and strict Free-tier / admin role checks.
- **Mobile production audit & hardening regressions:** `ScreenPrivacyShield` on sensitive Android screens, native secure-only `AuthSessionStorage`, automatic temp PDF export cleanup, and comprehensive unit/widget/security test coverage (`notification_router_test.dart`, `notification_ui_test.dart`, `usage_and_review_test.dart`).

### Changed

- Bumped application version to `1.0.0-beta.4+5` (Android Google Play `versionCode: 5`) and synchronized `web/app-update.json` across all target platforms.
- Replaced duplicate mobile **Copilot** heading and local action row with compact icons mounted in the global `AppTopBar` (with mobile Library subpage back navigation).
- Exported public `WEB_PUSH_PUBLIC_KEY` and `FIREBASE_*` identifiers via `scripts/prepare_client_config.py`, `EnvConfig`, and release packaging scripts while keeping private push/Firebase credentials strictly server-side; added `no-cache` headers for `/push-sw.js` and `/push_notifications.js` and neutral `/open/` routing in `worker/index.js`.
- Updated native notification copy to use platform-appropriate device wording instead of browser-specific wording on Android/iOS.

### Fixed

- Removed the 6 hardcoded sample system alerts (`AAPL`, `BTC`, `NVDA`, `MSFT`, `Binance`, `Order #TX-88291`) from `AppGlobalNotificationsPage` so the Notification Center renders exclusively live user notifications.
- Fixed the first-click calculator flash-back bug where `_DeferredFeatureViewState` briefly unmounted newly opened calculators/screens during the initial post-frame rebuild.
- Fixed bottom quiet-dock auto-cover spacing on scroll-hide, keyboard open/dismiss, and close across Copilot, Messages, Journal/Notes/Strategies editors, and toast overlays (`AppDockChromeBuilder` + resize ping-pong guard).
- Fixed coarse notification category toggles so turning off a top-level category cascades cleanly to child event switches, and eliminated duplicate reply snippet text inside notification tiles.
- Improved cold-start state recovery, Android predictive back handling (`PopScope`), voice-note 5-minute cap & lazy audio player loading, HTTPS validation on voice calls, per-run AI request cancellation, dialog controller disposal, and tablet `CommunityFloatingTabShell` clearance.

## [1.0.0-beta.3] - 2026-12-05

### Added

- Right-side calendar date picker icon button (`UiIconButton` + year-first `showDatePicker`) on the Date of Birth (18+) input in both `SignupPage` and `OAuthLegalOnboardingPage`, while preserving full manual `DD/MM/YYYY` entry.
- Regression tests for singular `scenario` / `scenario_matrix` / `scenario_tree` / `bull`-`bear` JSON card rendering (`test/core/markdown_kit_scenario_rendering_test.dart`), mobile DOB calendar picker & manual input (`test/features/auth/dob_picker_widget_test.dart`), and anon email-signup security boundaries.

### Changed

- Bumped application version to `1.0.0-beta.3+4` (Android Google Play `versionCode: 4`) and synchronized `web/app-update.json` across all target platforms.
- Separated confidential backend infrastructure, database migrations, operational scripts, and internal docs into the private `alphajournal-private` repository while keeping the public Flutter client, Cloudflare Worker routing, and GitHub Releases pipeline in `NK2552003/TradeX`.

### Fixed

- Fixed email + password signup failing with `"Authentication service is unavailable. Please try again later."` when email verification is pending (`session == null`), caused by selecting authenticated-only `notification_settings` from `profiles` as `anon` after security hardening.
- Fixed AI outputs and saved Notes rendering raw JSON instead of interactive Scenario Matrix cards when payloads use the singular `scenario` tag/key, `scenario_matrix` / `scenario_tree` tags, `bull`/`base`/`bear` maps, or trailing-comma JSON (fixed `replaceAllMapped` in `PerplexityAnswerParser.parseFlexibleJson`).
- Fixed Date of Birth input usability on mobile keyboards (switching from `TextInputType.datetime` to `TextInputType.text` so `/` is always reachable) and resolved a mobile header `RenderFlex` overflow on `OAuthLegalOnboardingPage`.

## [1.0.0-beta.2] - 2026-12-04

### Added

- Shared `AppFloatingTabShell` and `AppPillTabBar` primitives in `app-ui` so opened calculators on mobile screens follow the same floating capsule tab bar and full-bleed scroll inset strategy as Community Feed.
- Google Play Store update handoff for Android mobile devices in Settings (`Application version`) and in-app update prompts, linking directly to `com.nk2552003.alphajournal` on Google Play instead of external APK downloads.
- Standalone, publicly accessible Child Safety Standards (CSAE & CSAM) policy page served at `/help/child-safety` for Google Play policy compliance.
- Automated Android AAB pre-flight verification in `scripts/release/package_android.sh` confirming DWARF symbol stripping, 16 KB ELF page alignment on 64-bit native libraries, upload-key signing (blocking accidental debug-signed production bundles), and R8 `mapping.txt` export for Play Console.
- Automatic GitHub release triggering in `.github/workflows/tag-release.yml` with PR-ruleset-safe release metadata preparation and automatic Play Console R8 `mappingFile` upload in `.github/workflows/release.yml`.
- Regression coverage for calculator mobile/tablet header clearance, Android Google Play update UI, Child Safety Standards routing, avatar storage paths, and release hygiene.

### Changed

- Upgraded Android plugins to Built-in Kotlin–compatible versions (`file_picker` 13.4.1, `firebase_core` 5.2.0, `firebase_messaging` 17.1.0, `package_info_plus` 10.2.2, `purchases_flutter` & `purchases_ui_flutter` 12.1.0, `share_plus` 13.3.1, `speech_to_text` 7.5.0), enabled `android.builtInKotlin=true`, and added `cupertino_icons` for clean icon font tree-shaking.
- Enabled `android:enableOnBackInvokedCallback="true"` in `AndroidManifest.xml` for Android 13+ predictive back support.
- Refined native mobile billing UX by clarifying store billing error messages and removing unsupported web checkout options on mobile.
- Improved community post management with deletion handling, updated timestamps, and mobile feed/explore padding polish.

### Fixed

- Fixed opened calculator screens overlapping the floating global header on mobile and tablet dock-shell viewports.
- Eliminated Gradle JDK 24/25 `NativeLibraryLoader` restricted native-access warnings (`--enable-native-access=ALL-UNNAMED`), missing `CupertinoIcons` font tree-shaking warnings, obsolete Java 8 subproject option warnings, and KGP warnings across upgraded plugins.
- Bumped Android `versionCode` to `3` (`1.0.0-beta.2+3`) so Play Console releases cleanly upgrade existing testers from earlier builds.
- Made `scripts/generate_app_update_manifest.py` preserve `generated_at` when manifest content is unchanged and added PR fallback handling in `.github/workflows/tag-release.yml` for protected `main` branches.

## [1.0.0-beta] - 2026-12-02

### Added

- Automatic release checks for web, Android, iOS, macOS, Windows, and Linux.
- A static, database-free `app-update.json` release manifest with latest and minimum-supported version/build values per platform.
- Recommended-update prompts that can be postponed per release and non-dismissible required-update prompts for unsupported builds.
- Secure web refresh behavior that removes obsolete Flutter caches and the legacy Flutter service worker before loading the newest deployment without removing AlphaJournal push workers or unrelated application caches.
- Store/download handoff for native platforms; Android, Apple, and desktop binaries remain subject to their signed store or installer update flow.
- A Help and policies version card showing the installed semantic version, build number, package identifier, platform, and manual update-check action.
- Six-hour successful update-check caching, 15-minute failure retries, streamed 64 KiB response limits, and concurrent-request deduplication to avoid repeated network traffic.
- A release-manifest generator that synchronizes public release metadata from `pubspec.yaml` without querying Supabase.
- Professional GitHub Issue Forms for security hardening, bugs, frontend/accessibility, authentication, database/egress, billing/entitlements, market data, Unified AI, community/messages, mobile/deep links, performance, deployment, features, and documentation.
- Private vulnerability disclosure policy, public issue-routing guide, contribution guide, pull-request checklist, and evidence-based AlphaJournal release command center.
- Automated multi-platform CI/CD release pipeline (`.github/workflows/release.yml`) and one-click Tag & Release automation (`.github/workflows/tag-release.yml`) with SemVer bumping, changelog promotion, annotated tagging, SHA-256 checksums (`SHA256SUMS.txt`), and GitHub Release publishing.
- Cross-platform packaging scripts (`scripts/release/`) producing local unsigned/ad-hoc macOS `.dmg` & `.zip`, Windows Inno Setup `.exe`, portable `.zip`, & `.msix`, Linux `.AppImage`, `.deb`, `.rpm`, & `.tar.gz`, Android universal + split-ABI APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) & Play `.aab`, Web archives (`.tar.gz` & `.zip`), and unsigned iOS `.ipa`.
- Upgraded in-app **Check for updates** (`lib/core/update/`) supporting prerelease channels (`alpha`/`beta`/`rc`/`stable`), release tags, changelog highlights, per-platform direct installer downloads, SHA-256 verification links, unsigned-beta guidance, and resilient HTTPS manifest fallback.
- Threads-style Community upgrades including audio attachments with album-art extraction and spinning vinyl playback, collapsible desktop/mobile composer, topic hubs, media carousels, live follow counts, stale-while-revalidate caching, delta sync, and tablet QuietDock shell.

### Application capabilities

- **Accounts and access:** email/password and OTP flows, recovery, authenticated sessions, role switching, cross-subdomain session continuity, account/device controls, profile privacy, blocked-user management, account deletion, and public/private record visibility.
- **Installation and navigation:** installable PWA support, Android/iOS/native application identity `com.nk2552003.alphajournal`, verified HTTPS deep-link preparation, installed-related-app detection, route-preserving app handoff, browser fallback, global search, breadcrumbs, and contextual record links.
- **Writing Desk and workspace:** date-based activity, quick creation, linked trades/notes/playbooks, responsive workspace panes, command-palette navigation, recent activity, and reusable record previews.
- **Trade Journal:** structured execution templates, long/short entries, entry/exit/stop/target/quantity/fees, P&L and R-multiple calculations, conviction/emotion/mistake tags, attachments, strategy links, analytics windows, public/private sharing, and eligible PDF export.
- **Trading Notes:** Markdown authoring and preview, templates, tables/checklists/code/math/flow content, `$TICKER` chips, `[[wiki links]]`, attachments, dictation, backlinks, AI refactoring, publication links, sharing, and eligible PDF export.
- **Strategy Playbooks:** setup templates, entry/exit/risk rules, Draft/Backtesting/Live/Archived lifecycle, revision history, linked journal evidence, performance telemetry, AI review, sharing, and tier-aware active-playbook limits.
- **Calculators:** Position Size, Risk/Reward, Brokerage & Charges, Margin, Pivot Points, Fibonacci Levels, Profit & Loss, Options P&L, Black-Scholes Greeks, Contract Value, SIP, Lumpsum, Fixed Deposit, CAGR, Inflation Impact, PPF, EMI, Currency Converter, Pip Value, STCG, LTCG, and Trading Turnover, including journal-draft handoff where supported.
- **Market Intelligence:** global and Indian market overview, World Indices, Assets, movers, instruments, news, screeners, coverage status, quote history, valuation/fundamental details, holders, option snapshots, symbol search, canonical instrument links, and shareable ticker previews.
- **Community:** public feeds and profiles, handles, posts, trade-setup cards, articles, charts, media and audio, cashtags/mentions/hashtags, polls, reactions, bookmarks, reposts, quote posts, nested replies, follows, notifications, moderation/reporting, live spaces, snapshot sharing, and clipping community research into private workspace records.
- **Private Messages:** Basic/Pro-only direct and group conversations, encrypted message envelopes, recovery-key workflow, attachments, voice notes, typing/read state, forwarding, requests, blocking, and shared Journal/Note/Strategy/Market/Community record cards.
- **Unified AI:** gateway-first multi-provider AI with preserved fallbacks, streaming chat, Auto/Live Search/Deep Research modes, citations, specialist trader workflows, tool approvals, workspace-aware actions, memory controls, schedules, voice input/output, call history, and saved research pages.
- **Notifications:** in-app activity inbox, unread state, mentions/replies/security events, route-aware navigation, device subscription controls, and web push delivery support.
- **Subscriptions and billing:** Free, Basic, and Pro plan definitions, trusted entitlement refresh, quota/usage displays, upgrade notices, billing management, purchase restoration, RevenueCat mobile integration, Razorpay server checkout preparation, webhook reconciliation, invoices, cancellation/refund guidance, and server-enforced access expectations. Paid monthly checkout remains disabled until production provider products, signing, webhooks, and store review are complete.
- **Affiliate workspace:** partner applications, referral codes and `/r/:slug` links, consent-aware cross-subdomain attribution, UTM campaign tracking, referral/conversion views, marketing assets, payout profiles, approval state, and administrative review.
- **Admin console:** server-verified admin entry, analytics, users, records, subscriptions, team seats, affiliate approvals/payouts, publishing, moderation, risk/compliance, audit logs, account-deletion oversight, and platform settings.
- **Help, legal, and privacy:** searchable publication library, release notes, installation help, support requests, cookie/consent preferences, privacy and data controls, trading/AI risk notices, accessibility guidance, and public help routes.
- **Experience and accessibility:** AlphaJournal shared UI components, responsive mobile/tablet/desktop layouts, light/dark themes, density/zoom/text-size controls, keyboard and focus behavior, safe areas, reduced-motion support, loading/empty/error states, animated overlays, and full-width data workspaces.

### Changed

- Replaced the obsolete scaffold README with a complete AlphaJournal project guide covering current capabilities, plan enforcement, architecture, setup, secrets, Supabase/RLS workflow, validation, versioning, deployment, release blockers, security reporting, contribution rules, and documentation links.
- Renamed product-facing TradeX/alphajournal references to **AlphaJournal** while retaining `NK2552003/TradeX` only as the GitHub repository-name exception.
- Standardized the Dart package slug as `alphajournal`, native URL scheme as `alphajournal://`, production hosts under `alphajournal.in`, and native application/bundle identifier as `com.nk2552003.alphajournal`.
- Replaced the frozen UI component inventory in `AGENTS.md` with a maintainable engineering contract based on the real `app_ui.dart` and `flutter_ui.dart` exports.
- Kept intentional cross-subdomain authentication for approved `*.alphajournal.in` hosts with explicit origin validation instead of wildcard CORS.
- Preserved the Unified AI gateway-first provider order, streaming behavior, bounded timeouts, and provider fallbacks.
- Consolidated World Indices and Assets into a single complete detail table per view instead of three competing tables.
- Updated plan copy and route policy so Free includes Community, core calculators, limited Community market previews, and limited workspace/AI quotas; Basic and Pro unlock full Market Intelligence, Private Messages, and advanced calculators; Pro adds the highest limits and eligible advanced exports/analytics.

### Fixed

- Animated the scroll-driven dock visibility transition so the dock no longer disappears abruptly.
- Corrected full-width layouts and table constraints that left unused horizontal space or clipped content.
- Added installed-app detection and route-preserving native handoff while retaining the same web route when no supported app is installed.
- Added World Indices and Assets to scheduled market synchronization and validation coverage.
- Prevented Free users from mounting or directly navigating into full Market Intelligence, Private Messages, or advanced calculators; blocked attempts receive a consistent upgrade notification.
- Prevented paid-only market/message/database/realtime work from starting when the active entitlement is ineligible.
- Reduced repeated market, image, storage, and database reads through bounded selection, pagination, shared freshness windows, concurrent-request deduplication, and lazy/deferred loading.
- Hardened update parsing against malformed, unsupported, insecure, oversized, and unavailable manifests; update-check failures do not block normal application startup.
- Corrected Git ignore rules so the Android Gradle wrapper, release/update sources, CI workflows, tests, and documentation are publishable while build output, generated registrants, local Supabase state, IDE metadata, environment secrets, signing keys, and service credentials remain excluded.

### Security

- Enforced entitlement checks before navigation, before expensive screens mount, in repositories/services, and in server/database boundaries where applicable.
- Required trusted server-side subscription state rather than client-editable role/tier metadata for paid access.
- Preserved ownership-aware RLS, storage operation coverage, privileged-function authorization, input validation, secret separation, sensitive-log redaction, webhook verification, idempotency, and replay protection requirements.
- Public security reports now require sanitized evidence with no credentials, tokens, personal data, private messages, payment data, active bypass instructions, or weaponized exploit details.
- Confirmed or plausibly exploitable vulnerabilities are routed to GitHub Private Security Advisories.
- Security, privacy, billing, and entitlement changes require negative regression tests demonstrating that direct-route and direct-API bypasses remain closed.

## Release and version operations

1. Update `version: X.Y.Z+BUILD` in `pubspec.yaml`. Increase `X.Y.Z` according to semantic versioning and always increase the numeric build for each submitted native binary.
2. Move relevant entries from **Unreleased** into `## [X.Y.Z] - YYYY-MM-DD`.
3. Publish web metadata before the web build:

   ~~~bash
   python3 scripts/generate_app_update_manifest.py --platform web
   python3 scripts/prepare_client_config.py
   flutter build web --release
   ~~~

4. When a signed native release is actually live, publish only that platform's version metadata, for example:

   ~~~bash
   python3 scripts/generate_app_update_manifest.py --platform android
   python3 scripts/generate_app_update_manifest.py --platform ios
   ~~~

5. Use `--minimum-version` and `--minimum-build-number` only when older releases must be blocked for a verified security or compatibility reason.
6. Validate metadata before deployment:

   ~~~bash
   python3 scripts/generate_app_update_manifest.py --platform web --check
   flutter test test/core/update
   python3 test/scripts/test_generate_app_update_manifest.py
   node --test test/web/app_update_test.cjs
   ~~~

## Release entry template

~~~markdown
## [X.Y.Z] - YYYY-MM-DD

### Added

### Changed

### Deprecated

### Removed

### Fixed

### Security
~~~

Release notes must describe user-visible impact in plain language, identify migrations/entitlement/rollout requirements, avoid secrets and private advisory details, and state any rollback, compatibility, or minimum-version requirement.

[Unreleased]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.11...HEAD
[1.0.0-beta.11]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.10...v1.0.0-beta.11
[1.0.0-beta.10]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.9...v1.0.0-beta.10
[1.0.0-beta.9]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.7...v1.0.0-beta.9
[1.0.0-beta.7]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.6...v1.0.0-beta.7
[1.0.0-beta.6]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.5...v1.0.0-beta.6
[1.0.0-beta.5]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.4...v1.0.0-beta.5
[1.0.0-beta.4]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.3...v1.0.0-beta.4
[1.0.0-beta.3]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta.2...v1.0.0-beta.3
[1.0.0-beta.2]: https://github.com/NK2552003/TradeX/compare/v1.0.0-beta...v1.0.0-beta.2
[1.0.0-beta]: https://github.com/NK2552003/TradeX/releases/tag/v1.0.0-beta
