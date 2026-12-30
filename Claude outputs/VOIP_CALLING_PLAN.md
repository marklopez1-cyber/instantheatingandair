# ServiceIQ — Reliable Incoming Calls (VoIP Push + CallKit / ConnectionService)

Goal: when a call comes into the business line and is routed to a team member, their
phone **rings like a real phone call** — full-screen, answerable from the lock screen,
even if the app is closed. Tapping answer connects the call in the app.

---

## 1. Why the current app can't do this

The mobile app (Capacitor, "server mode") loads the hosted web app in a WebView, and the
softphone is the **JavaScript** `@telnyx/webrtc` SDK running inside that WebView.

When iOS/Android suspends a backgrounded app, the WebView and its JavaScript stop
executing. A normal push notification can display a banner, but it cannot keep a WebRTC
socket alive, and by the time a tap reopens the app and the JS softphone re-registers
(2–5s), the inbound call has usually already rung out. This is a hard platform limit, not
a bug — reliable background call answering must be handled in **native** code.

## 2. Recommended architecture

Move the mobile **call leg only** to Telnyx's native mobile SDKs + VoIP push. Everything
else (screens, texting, scheduling) stays exactly as it is in the WebView.

```
Incoming call → Telnyx SIP connection (with a Push Credential attached)
   → Telnyx sends a VoIP push:
        iOS   : APNs VoIP push  → PushKit wakes the app → CallKit shows the native call UI
        Android: high-priority FCM → app shows a full-screen ConnectionService call UI
   → user taps Answer → Telnyx native SDK connects the audio → call is live
```

Telnyx supports this natively: you register a **push credential** (an Apple VoIP cert and
an FCM server key) in the Telnyx portal and attach it to the SIP connection the mobile
client logs in with. The Telnyx iOS SDK ships CallKit integration; the Android SDK ships
ConnectionService integration. This is the standard, supported path.

Important: the Telnyx **JS** WebRTC SDK does **not** support mobile push / CallKit. So the
mobile softphone must switch to the native SDK. The desktop/PWA softphone can keep using
the JS SDK unchanged.

## 3. Prerequisites you must set up (external — I can't do these from here)

**Apple (iOS):**
- Apple Developer account (you have one — the app is already on the store path).
- A **VoIP Services certificate** (or APNs auth key) for `net.appdepot.serviceiq`.
- Add the **Push Notifications** and **Background Modes → Voice over IP** capabilities/entitlements.

**Telnyx:**
- Create a **Push Credential** for iOS (upload the VoIP cert) and one for Android (FCM key
  from your existing Firebase project — `google-services.json` is already in the repo).
- Attach those push credentials to the **SIP Connection / Credential** the mobile app logs
  in with (the same identity `/api/telnyx/rtc-token` issues today).
- Confirm the connection is a **Credential** connection compatible with the mobile SDKs.

**Android:** the Firebase project is already wired (`@capacitor-firebase/messaging`,
`google-services.json`), so no new account is needed — just the FCM key in Telnyx.

## 4. What I can build in this repo

- **DB + endpoint** to register each device's VoIP push token against the user/company
  (mirrors the existing `native_tokens_*` tables/RPCs used for regular push).
- **Token registration flow**: the native layer hands the VoIP push token to the web
  bridge; a new `POST /api/telnyx/voip-token` stores it.
- **rtc-token** endpoint adjustments if the native SDK needs a different login shape than
  the JS SDK currently gets.
- **Server call-log hooks** so native-answered calls are logged like the JS ones.
- Wiring/config in `mobile/native-bridge.ts` and `capacitor.config.ts` for the new plugin.

## 5. What needs native code (I can scaffold; you build via Codemagic)

There is no maintained drop-in Capacitor plugin for Telnyx CallKit, so this is custom
native work:

- **iOS (Swift):** PushKit registration in `AppDelegate`, a `CXProvider` (CallKit) that
  presents the incoming call, and the **Telnyx iOS SDK** to accept/decline and carry audio.
  Bridge answer/decline events to the WebView.
- **Android (Kotlin):** a `ConnectionService` + high-priority FCM receiver, a full-screen
  incoming-call Activity, and the **Telnyx Android SDK** for the call.
- A small **Capacitor plugin** that surfaces "incoming call / answered / ended" to the web
  app so the existing in-app call UI and call log stay in sync.

The `ios/` and `android/` native folders aren't committed — they're generated in CI
(`codemagic.yaml`). The native call code would live in committed native source that CI
copies into the generated projects during the build.

## 6. Phased rollout

1. **Foundation (in-repo, low risk):** VoIP-token table + `/api/telnyx/voip-token`
   endpoint + bridge stub. Ships without changing behavior.
2. **Telnyx + Apple setup (you):** push credentials, VoIP cert, entitlements.
3. **Android first** (simpler than iOS CallKit): FCM high-priority + ConnectionService +
   Telnyx Android SDK. Validate end-to-end on a real device via Codemagic build.
4. **iOS:** PushKit + CallKit + Telnyx iOS SDK.
5. **Cutover:** mobile shell uses the native call leg; desktop/PWA keeps the JS softphone.
   Keep `softphone_inbound` as the master on/off switch.

## 7. Effort & honest risks

- This is a multi-week native effort, not a quick change, and the first device tests
  usually take a few iterations (push certs, entitlements, and background modes are fiddly).
- Apple review scrutinizes VoIP background mode — the app must genuinely place/receive
  calls (it does), so this is justifiable but adds a review round.
- Ongoing: the native SDK versions and push certs need maintenance (certs expire annually).

## 8. Immediate next steps

- **You:** start the Apple VoIP certificate and the Telnyx push credential (longest lead
  time; everything else waits on these).
- **Me (on your go-ahead):** build Phase 1 — the VoIP-token table, the registration
  endpoint, and the bridge stub — so the foundation is in place and ready for the native
  layer. Then scaffold the Android ConnectionService + FCM path first.

A pragmatic middle ground if the full native build is more than you want to take on right
now: enable `softphone_inbound` and add the notification deep-link so tapping an incoming
call opens straight to the in-app dialer. It won't ring like a native call, but it's a
zero-native-code improvement that catches many calls while they're still ringing.
