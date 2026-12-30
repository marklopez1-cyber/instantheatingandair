# ServiceIQ Mobile App — Build & Launch Plan

**Goal:** Native iOS + Android apps for the *field technician* experience, built on React, with GPS, on-site payments, offline support, push notifications, and over-the-air (OTA) updates that skip App Store review for most changes.

**Guiding decision:** The app covers **mobile/tech views only**. All admin / back-office screens stay **web-only**. This keeps the app focused, small, easier to approve, and lets the admin side keep evolving on the web with no mobile impact.

---

## 1. Scope — what's in the app vs. web-only

**In the mobile app (field-tech workflows):**

- **My Day / Dashboard** — today's jobs, tech's own pay card, quick status
- **Schedule** — calendar / day view of assigned jobs
- **Jobs** + **Job detail** + **Finish job** — the core on-site workflow
- **Messaging** — inbox, conversation threads, call log (tap-to-call/text via your Telnyx setup)
- **Customers** — look up, view history/invoices, add/edit on site
- **Invoicing** — create an invoice, view/generate PDF, **collect payment on site**
- (Optional) **Voicemail**, and a light **parts/resupply** view if techs need it in the field

**Web-only (unchanged, not in the app):**

- Business Setup / Settings (pricing, tax, Comfort Club, phone, timezone, etc.)
- Reports & payouts / commissions
- Inventory reporting & resupply management
- Memberships (Comfort Club) configuration
- Customer imports (bulk / Housecall Pro)
- Appearance / branding
- Platform admin, subscriptions/billing (already the separate AppDepot Billing app)

If an admin/owner opens the mobile app, they get the tech views; for admin work the app points them to the web dashboard.

---

## 2. Recommended architecture

**Capacitor + a dedicated mobile web bundle + your existing Supabase backend.**

- **Capacitor** wraps a web (React) front-end in genuine native iOS/Android shells and exposes native device APIs (GPS, camera, payments, push, biometrics, Bluetooth, etc.) through plugins.
- Because the app is **mobile-views-only**, we build a **focused client-rendered React bundle** for just the ~6 tech areas above, rather than trying to wrap the whole server-rendered Next.js site. That bundle is packaged *inside* the app (local assets), which is what enables true offline + clean native plugins + fast OTA.
- **No backend rewrite.** The mobile bundle talks directly to the **Supabase** database you already have — the same tables, RLS policies, and RPCs (`my_company`, `has_feature`, booking/job functions, etc.) — plus your existing Next.js API routes where needed. The phone becomes another authenticated client of the same backend.

**Why not just wrap the live site (`server.url`)?** It's faster to stand up but gives weak offline (bad for techs in basements/rural areas) and draws more App Store "this is just a website" scrutiny. The dedicated bundle is the durable choice, and scoping to mobile-only is exactly what makes it affordable to build.

---

## 3. Over-the-air updates & the review nuance

- The mobile bundle is JavaScript/web, so **JS/UI/logic changes ship over-the-air** (via Capacitor Live Updates / Ionic Appflow) and reach users on next launch — **no store resubmission.** Bug fixes, workflow tweaks, new screens built from existing capabilities, pricing logic: all OTA.
- **What still needs a store submission:** any *native* change — turning on a new permission, adding a new native SDK/plugin, or a framework upgrade. Apple permits OTA JS updates as long as you don't change the app's core purpose or add un-reviewed functionality.
- Net: you submit for the initial launch and for the two native-heavy features below, and everything else flows out over-the-air.

> ⚠️ Apple's exact guideline wording shifts over time — confirm the current App Store Review Guideline on interpreted-code updates before launch. The approach itself is standard.

---

## 4. Feature toggles from Business Setup stay live in the app

The app must keep working correctly and reflect features being turned **on/off** from the web Business Setup screens — with no rebuild and no store review.

- **Single source of truth.** The app reads the same feature state the web app and billing sync already write: `company_features` / `has_feature(...)` and the relevant `company_settings` / `settings` flags (VoIP phone & texting, email notifications, online booking, etc.). An admin toggling a feature on the web updates that data, and the app honors it.
- **No push, no review.** Because entitlements are *data*, not native code, a toggle change is never an OTA update or a store submission — it's simply state the app reads.
- **Fast propagation.** Fetch feature state on launch and on every app foreground/resume; ideally subscribe via **Supabase Realtime** to the company's feature rows so a toggle flips the app's UI within seconds while it's open.
- **Graceful on/off.** When a feature is disabled, its UI hides/disables cleanly with no crashes or dead buttons; when enabled, it appears on next fetch. Anything mid-flow respects the current entitlement.
- **Offline-safe.** Cache the last-known feature state so the app stays usable with no signal, then reconcile the moment it reconnects.

This mirrors how the web app and AppDepot Billing already gate features — the phone just becomes one more authenticated client of the same entitlement system, so toggles stay consistent everywhere.

---

## 5. Native capabilities & submission waves

Build everything in code up front (no user risk today), but split the **store submissions** so the two review-heavy items don't gate your first launch.

### Wave 1 — first submission (low-friction, easy to justify & test)

| Capability | Field-tech use |
|---|---|
| Foreground GPS / maps | Navigate to job, show job location, "on my way" (manual) |
| Camera & photos | Before/after photos, equipment nameplates, attach to invoice/estimate |
| Push notifications (APNs/FCM) | New job assigned, appointment reminders, customer text replies |
| Offline mode + sync | Keep working with no signal; sync when back online |
| Biometric login (Face ID / fingerprint) | Fast, secure tech sign-in |
| Secure token storage (Keychain/Keystore) | Safer than browser storage |
| Tap-to-call / tap-to-text | Contact customers via native dialer + your Telnyx flows |
| QR / barcode scan | Equipment serials, parts |
| Native calendar & contacts | Push appointments / save customers to the phone |
| On-screen signature capture | Customer sign-off at completion |
| Local notifications | Reminders that work offline |

### Wave 2 — fast follow (needs external approval or real hardware)

| Capability | Why it's separate |
|---|---|
| **Background location / geofencing** (auto en-route/arrived, mileage) | Apple scrutinizes "Always" location hard; needs a clearly demonstrated in-app reason. Don't stack it on the first review. |
| **In-person payments** — Tap to Pay on iPhone / Android, Stripe Terminal | Requires **entitlement applications** (Apple for Tap to Pay, Stripe for Terminal) with lead time; ties into the Stripe you already run. |
| Bluetooth (receipt/label printers, card readers), NFC | Need the physical hardware in hand to test. |

**Apply for the Wave 2 entitlements on day one** (Apple Tap to Pay entitlement, Stripe Terminal / Tap to Pay onboarding) so their lead time runs in parallel and never sits on the critical path.

---

## 6. Prerequisites / accounts

- **Apple Developer Program** — ~$99/year (required to ship to the App Store + TestFlight).
- **Google Play Developer** — ~$25 one-time.
- **Push setup** — APNs key (iOS) + Firebase project/FCM (Android).
- **OTA service** — Ionic Appflow (or self-host Capacitor Live Updates).
- **Payments** — Apple Tap to Pay entitlement request + Stripe Terminal/Tap to Pay onboarding (start early).
- App icons, splash screen, store listing copy + screenshots, privacy policy URL (required by both stores), and per-permission usage-description strings.

---

## 7. Phased execution

1. **Foundation** — Capacitor project; auth against Supabase on device; app shell + mobile navigation for the tech areas; load real data; **wire feature-flag reads (`has_feature`/`company_features`) + Supabase Realtime so Business-Setup toggles drive the UI from day one.**
2. **Core field workflow** — Schedule → Job detail → Finish job; customer lookup; invoice create + PDF. Get it usable end-to-end on a real device.
3. **Wave 1 native** — GPS, camera, push, biometrics, offline/sync, tap-to-call/text, QR, signatures.
4. **Store submission #1 (Wave 1)** — TestFlight/internal testing → App Store + Play Store.
5. **Wave 2 native** — background location + geofencing, Tap to Pay / Stripe Terminal (once entitlements clear), Bluetooth/NFC as hardware allows.
6. **Store submission #2 (Wave 2)** — then steady OTA cadence for everything non-native.

---

## 8. Risks & mitigations

- **Apple 4.2 "minimum functionality"** → mitigated by real native features (GPS, camera, payments, offline), not a bare site wrapper.
- **"Always" location rejection** → isolate to Wave 2 with a clear in-app justification and a foreground-first fallback.
- **Payment entitlement lead time** → apply on day one, keep off the critical path.
- **Offline data conflicts** → design a simple sync queue (last-write + server authority) for jobs/invoices created offline.
- **Auth/session on device** → biometric + secure token storage; refresh handling for long-lived tech sessions.

---

## 9. Open decisions

- Confirm the exact tech-view route list (draft in §1) and whether parts/resupply and voicemail are in-scope for v1.
- OTA host: Ionic Appflow (managed) vs. self-hosted Capacitor Live Updates.
- Offline depth for v1: read-mostly cache vs. full offline job/invoice creation with sync.
- Payments: Tap to Pay on iPhone vs. Stripe Terminal hardware vs. both.

---

*Prepared for ServiceIQ (AppDepot LLC). Field-tech mobile app; admin remains web-only.*
