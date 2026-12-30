# ServiceIQ — Google Play Console Listing (v1)

Copy-and-paste worksheet for your first Play submission. Everything here is matched to the app you
actually built (v1.0.x): a Capacitor shell that loads the live ServiceIQ web app, requesting
**camera, foreground location, notifications, and biometric** — no background location, no Bluetooth
card reader, no offline mode yet. Those are later phases; a "Add back when it ships" section at the
end lists the copy to restore when you get there.

Character limits are in parentheses. Fill the `<< >>` items yourself.

---

## Store settings (basics)

- **App name (30):** `ServiceIQ`
- **Package name:** `net.appdepot.serviceiq`
- **Default language:** English (United States) – en-US
- **App or game:** App
- **Free or paid:** Free (it's a B2B tool; billing happens in your platform, not via Play)
- **Category:** Business
- **Tags:** field service, business management
- **Contact email:** `admin@appdepot.net`
- **Website:** `https://serviceiq.appdepot.net`
- **Privacy Policy URL:** `https://serviceiq.appdepot.net/privacy`  *(confirm this page loads before submitting)*

---

## Short description (80)

```
Field-service jobs, scheduling, navigation and invoicing for home-service pros.
```
*(78 characters)*

---

## Full description (4000)

```
ServiceIQ is the field companion app for home-service businesses — HVAC, plumbing, electrical, and more. It connects to the same ServiceIQ platform your office runs on, so your schedule, customers, and invoices stay in sync in real time.

IN THE FIELD, TECHNICIANS CAN:
• See today's assigned jobs, routed in order from your current location
• Open a job for the customer, address, service history, and one-tap call, text, or directions
• Capture job photos on site and attach them to the work order
• Collect the customer's sign-off on completed work
• Turn a finished job into an itemized invoice on the spot, with parts and labor from the work order
• Get a push notification the moment a job is assigned or changes
• Sign in fast and securely with fingerprint or face unlock

RUN BY THE OFFICE, USED IN THE FIELD
Admin and back-office tools — pricing, dispatch, reporting, and business setup — live in the ServiceIQ web dashboard. This app puts the technician's day in their pocket and keeps it synced with the office.

A ServiceIQ account is required. ServiceIQ is a business tool provided to technicians by their employer; it is not a consumer app, and accounts are created by your company, not through the app.
```

---

## What's new (release notes)

```
First release: your assigned jobs, navigation, on-site photos and customer sign-off, invoicing, push notifications, and secure fingerprint / face sign-in — now on Android.
```

---

## Data safety form (Play Console → App content → Data safety)

Answer the wizard like this. It's built from what the app actually does.

**Does your app collect or share any of the required user data types?** → **Yes, collects.**
**Is all user data encrypted in transit?** → **Yes.**
**Do you provide a way for users to request that their data be deleted?** → **Yes** (via `admin@appdepot.net`, and through their account/employer).

For **every** type below, the answers are: **Collected = Yes · Shared = No · Processed ephemerally = No ·
Required (not optional) = Yes · Purpose = App functionality.** (Nothing is used for advertising or
tracking, and nothing is sold or shared with third parties other than service providers acting on
your behalf, which Play does not count as "sharing.")

| Data type (Play category) | Specific data | Notes |
|---|---|---|
| Personal info | Name, email address, phone number | Account + customer records |
| Photos and videos | Photos | Job photos taken on site |
| Location | Approximate location, Precise location | **While-in-use only** — for navigating to jobs. **Do NOT check "background location."** |
| Financial info | Purchase history / payment info | Invoicing; card processing handled by Stripe, not stored by ServiceIQ |
| App activity | App interactions / diagnostics | Basic logs for reliability |
| Device or other IDs | Device ID / push token | To deliver push notifications |

**Not collected / do not list:** biometric data (fingerprint/face verification happens on-device via
Android; it never reaches your servers).

---

## App access (for reviewers)

The whole app is behind a login, so Play will ask how reviewers sign in.

- **All or some functionality is restricted** → choose this.
- Provide **test credentials** in the "App access" section: a demo technician **username and
  password**. Enter these directly in the Play Console field — **do not put the password in any file
  or email.** (You can reuse the demo login you set up for Apple review.)
- Instructions to add: *"ServiceIQ is a B2B field-service app; a company account is required. Use the
  demo technician login provided. Location is used only while the app is in use, to navigate to jobs
  — there is no background location tracking in this version."*

---

## Content rating

Complete the IARC questionnaire. For a business tool with no objectionable content, answer "No" to
all violence/sexual/gambling/etc. questions → you'll receive **Everyone / PEGI 3**.

## Target audience & content

- **Target age group:** 18 and over (it's a workplace tool; do not target children).
- **Ads:** **No**, the app contains no ads.
- **Government app:** No. **News app:** No.

---

## Graphics you need to upload

| Asset | Size | Notes |
|---|---|---|
| App icon | 512 × 512 px, PNG (32-bit) | Your ServiceIQ mark on the brand navy (#0a1b2e) |
| Feature graphic | 1024 × 500 px | Required; shown at top of the listing |
| Phone screenshots | min 2, up to 8; 16:9 or 9:16; each side 320–3840 px | See shot-list below |
| (Optional) 7" & 10" tablet screenshots | — | Only if you support tablets |

### Screenshot shot-list (capture from the running app or Appetize, using demo data — no real customers)

1. **Today's jobs** — the day's list routed in order
2. **Job detail** — customer, contact bar, finish-job button
3. **Job photos** — before/after grid on a job
4. **Customer sign-off** — signature step
5. **Invoice** — itemized invoice generated from a job
6. **Secure sign-in** — fingerprint / face unlock

---

## Before you upload — quick checklist

- [ ] **Target API level:** Google Play requires new apps to target a recent Android API level
      (currently API 35 / Android 15 for new submissions). Capacitor 6 defaults to a lower target,
      so the AAB may be rejected on upload. If Play flags it, this is a one-line build change —
      ask me and I'll bump the target SDK in the workflow and rebuild.
- [ ] **Privacy policy page loads** at `https://serviceiq.appdepot.net/privacy`.
- [ ] **Every feature you listed is actually reachable** in the app (reviewers do check — if photos
      or signatures aren't wired in the web app yet, trim those bullets before submitting).
- [ ] **Demo login works** and is entered in the App access field (not stored anywhere in text).
- [ ] **First upload is manual** in the Play Console — create the app, upload `app-release.aab`, and
      accept **Play App Signing** when prompted.
- [ ] Closed testing: line up your **12 testers** early — that 14-day clock is the long pole.

---

## Add back when it ships (later phases — do NOT include now)

Restore these to the copy and the data-safety form only once the features are actually in the build,
because each changes what Play reviews:

- **Offline mode** — "works with no signal; syncs when you reconnect." Only true once offline
  caching is built (today the app needs a connection).
- **Background location / arrival tracking** — adds `ACCESS_BACKGROUND_LOCATION`, which triggers
  Play's **background-location declaration + demo video** review. Only declare it when the
  always-on tracking feature ships.
- **Bluetooth card reader (Stripe Terminal)** — "accept card payments on site with a Bluetooth
  reader." Adds Bluetooth permissions; include only after Phase 2 wires the reader.
- **Barcode / serial scanning** — include once that's live in the app.
```
