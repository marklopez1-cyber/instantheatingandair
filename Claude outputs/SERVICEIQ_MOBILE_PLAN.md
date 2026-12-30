# ServiceIQ Native App — Build Plan & Runbook

Goal: ship a native mobile app for ServiceIQ that keeps the existing web codebase, adds
**Bluetooth Stripe card readers** and **always-on background location**, is distributed on the
**Apple App Store** and **Google Play**, plus a **directly-downloadable Android APK**, and is built
by **cloud CI** (no local build machine required).

---

## 1. The decision: why native, and which framework

Two of your hard requirements — a **Bluetooth Stripe Terminal reader** and **background location**
— are only reachable through native device APIs. A PWA or a plain WebView wrapper cannot do either.
So the app must be native. The choice is *how* native:

- **Capacitor (recommended).** A thin native shell wraps your existing live web app and adds native
  plugins. You keep one codebase (the Next.js app you already run) and only write small native
  bridges for the reader and location. Fastest path, least duplication.
- React Native. Stripe's Terminal SDK has an official React Native package, but you'd rebuild the
  entire UI natively — a months-long rewrite of everything you already have. Not worth it here.

**We go with Capacitor in "server mode":** the native app loads `https://serviceiq.appdepot.net`
directly, so every screen you already have appears instantly and updates the moment you deploy the
web app — no app rebuild for normal UI/feature changes. Native code is only touched for the reader,
background location, and push. A rebuild + store submission is only needed when the *native* layer
changes (new plugin, permission, or icon), not for everyday web changes.

```
┌─────────────────────────── Native app (iOS / Android) ───────────────────────────┐
│  Capacitor shell                                                                  │
│   ├─ WebView → https://serviceiq.appdepot.net   (your entire existing web app)    │
│   └─ Native plugins, called from the web app through a JS bridge:                 │
│        • Stripe Terminal (Bluetooth reader: M2 / WisePad 3)                        │
│        • Background geolocation (always-on tech tracking)                          │
│        • Push (FCM / APNs) — you already have the server side                      │
└───────────────────────────────────────────────────────────────────────────────────┘
```

Your web app detects whether it is running inside the native shell (via the injected `Capacitor`
global). If yes, it uses the native reader/location; if not (a browser or the Add-to-Home-Screen
PWA), it falls back to the web behavior it has today. One codebase, two runtimes.

---

## 2. Distribution per platform

| Platform | Store | Direct download (no store) |
| --- | --- | --- |
| **Android** | Google Play (public listing) | ✅ Signed **APK** hosted on your site — sideload install |
| **iOS** | Apple App Store (public listing) | ⚠️ Not for the public. Only **Ad Hoc** (≤100 registered devices) or **TestFlight** (up to 10k testers via link, light review). A free public IPA download is not allowed by Apple. |

Net: Android gets both the Play listing *and* the downloadable APK you wanted. iPhone gets the App
Store listing (the only way to reach every tenant's techs) plus TestFlight/Ad Hoc for your own crew
during testing. There is no iPhone equivalent of the open APK download — that's an Apple platform
limit, not a build choice.

---

## 3. Accounts, hardware & costs (one-time setup you own)

| Item | Cost | Needed for |
| --- | --- | --- |
| Apple Developer Program | $99 / year | App Store + TestFlight + signing |
| Google Play Developer | $25 one-time | Play Store listing |
| Stripe Terminal reader (Stripe Reader **M2**, US) | ~$59 / unit | Bluetooth card reading |
| Background-location plugin | free (community) **or** ~$0 dev / paid per-app for the premium one | reliable always-on tracking |
| CI (GitHub Actions or Codemagic) | free tier is enough to start | cloud builds/signing |

I can't create these accounts for you (they need your identity, D-U-N-S/business info, banking, and
accepting legal terms). You create them; I wire everything else to them.

---

## 4. Plugins & the honest risk notes

- **Background location** — recommend `@transistorsoft/capacitor-background-geolocation` (the
  industry-standard, battery-smart, handles iOS "Always" + Android foreground-service correctly).
  It has a paid license for production but is the reliable choice for a "must-have" requirement.
  Free alternative: `@capacitor-community/background-geolocation` (works, rougher edges). **This is
  the piece most likely to cause store-review questions** (see §6).
- **Stripe Terminal (Bluetooth)** — there is **no official Capacitor plugin**; Stripe ships iOS /
  Android / React Native SDKs. Options, in order of preference:
  1. Use the community `capacitor-stripe-terminal` plugin if its version supports current Capacitor
     + current Terminal SDK.
  2. If it's stale, write a **thin custom Capacitor plugin** (~a few hundred lines each side) that
     wraps Stripe's native iOS/Android Terminal SDK for the calls we need (discover reader, connect,
     collect payment). This is the **highest-risk, highest-effort item** and I'd tackle it as its
     own phase after the shell + location are proven.
- **Push** — `@capacitor/push-notifications` + your existing FCM/APNs server code.

---

## 5. Cloud CI (what "set up cloud CI builds" means here)

- **Android:** GitHub Actions on a Linux runner builds and signs the APK/AAB from your repo. Outputs
  the downloadable APK (for your site) and the AAB (for Play). Signing keystore + passwords live in
  encrypted CI secrets. Fully cloud, no Mac needed.
- **iOS:** iOS builds legally require macOS. Either GitHub Actions `macos` runners (included) with
  fastlane + App Store Connect API key for signing, or **Codemagic** (purpose-built for Capacitor/
  Flutter, simplest iOS signing). I'll scaffold GitHub Actions and note the Codemagic alternative.

A starter `.github/workflows/mobile-build.yml` is included in this bundle (Android job ready; iOS job
stubbed with the exact secrets it needs).

---

## 6. Store-review gotchas to plan for (so we're not surprised)

- **Background location is the sensitive one.** Google Play requires a separate **Permissions
  Declaration form + a short demo video** justifying "all the time" location, and Apple requires a
  clear "Always" purpose string and will test that the app genuinely needs it. Our justification is
  legitimate (dispatch/routing/tech safety), but we must show location is tied to an obvious user
  benefit and is disclosed with a prominent consent screen. The *sideloaded APK* skips Play review,
  but the Play-listed version does not.
- **Stripe Terminal / payments** — both stores allow Stripe's in-person card reading; we declare it
  properly. Card data never touches your app (the reader encrypts it).
- **First submission** typically takes a few review rounds. Budget for iteration, not one-shot.

---

## 7. Phased rollout (how we'll actually build it)

1. **Phase 1 — Shell + CI + background location (Android first).** Scaffold the Capacitor project in
   server mode, wire background geolocation with a consent screen, get a signed APK out of CI you can
   install and test. Proves the whole pipeline end-to-end. *(This is where we start.)*
2. **Phase 2 — Bluetooth Stripe Terminal.** Integrate the reader (community plugin or custom native
   bridge), pair an M2, take a live test payment that lands on the job's invoice.
3. **Phase 3 — iOS.** Same shell + plugins on iOS, macOS CI signing, TestFlight build for your crew.
4. **Phase 4 — Store submissions.** Play listing + App Store listing, permission declarations, review.

Each phase is its own set of sessions with real device testing on your side (native features can only
be truly verified on a physical phone + reader).

---

## 8. What I need from you to start Phase 1

1. Create the **Google Play** ($25) and **Apple Developer** ($99) accounts.
2. Confirm the app identifiers I should use, e.g. bundle id `net.appdepot.serviceiq` and app name
   "ServiceIQ".
3. Tell me the repo location for the mobile project — a new `mobile/` folder inside `instant-quote`,
   or a separate repo. (A subfolder in the existing repo is simplest for shared CI.)
4. Order one **Stripe Reader M2** so we have hardware for Phase 2.

Once those exist, I'll generate the full Capacitor project, the native permission configs, the
consent/onboarding screen, and the CI pipeline, and walk you through the first signed APK.
