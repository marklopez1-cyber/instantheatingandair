// ServiceIQ web ⇄ native bridge.
//
// Import this in the web app. Every function degrades gracefully: inside the native shell it uses
// the real device plugin; in a plain browser / PWA it no-ops or falls back, so the SAME web code
// runs everywhere. This is the single seam between your existing web app and the native features.
//
// Requires (native builds only):
//   @capacitor/core
//   @transistorsoft/capacitor-background-geolocation   (background location)
//   capacitor-stripe-terminal (or a custom Terminal plugin)   (Bluetooth reader)

let _cap: any = null;
function cap(): any | null {
  if (_cap) return _cap;
  try { _cap = (globalThis as any).Capacitor ?? null; } catch { _cap = null; }
  return _cap;
}

/** True only when running inside the ServiceIQ native app (not a browser or PWA). */
export function isNativeApp(): boolean {
  const c = cap();
  return !!c && typeof c.isNativePlatform === "function" && c.isNativePlatform();
}

export function platform(): "ios" | "android" | "web" {
  const c = cap();
  return (c?.getPlatform?.() as any) ?? "web";
}

// ─────────────────────────────── Background location ───────────────────────────────
// Starts always-on tracking after the tech grants "Always" permission. Each fix is POSTed to your
// server (add an /api/tech/location route that writes to a tech_locations table). Foreground-only
// web falls back to a single Geolocation reading so nothing breaks in the browser.

export type LocationFix = { lat: number; lng: number; accuracy?: number; at: string };

export async function startBackgroundLocation(postUrl = "/api/tech/location"): Promise<{ ok: boolean; reason?: string }> {
  if (!isNativeApp()) {
    // Browser/PWA: no true background tracking available — caller should show foreground-only UI.
    return { ok: false, reason: "not_native" };
  }
  try {
    const BG = (await import("@transistorsoft/capacitor-background-geolocation")).default as any;
    BG.onLocation((loc: any) => {
      const fix: LocationFix = {
        lat: loc.coords.latitude, lng: loc.coords.longitude,
        accuracy: loc.coords.accuracy, at: new Date(loc.timestamp || Date.now()).toISOString(),
      };
      // Best-effort upload; the plugin also has its own durable HTTP queue you can enable instead.
      fetch(postUrl, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(fix) }).catch(() => {});
    });
    await BG.ready({
      desiredAccuracy: BG.DESIRED_ACCURACY_HIGH,
      distanceFilter: 50,            // meters between fixes
      stopOnTerminate: false,        // keep tracking if the app is killed
      startOnBoot: true,             // resume after reboot
      foregroundService: true,       // Android persistent notification (required for background)
      backgroundPermissionRationale: {
        title: "Allow ServiceIQ to track location in the background?",
        message: "So dispatch can route jobs and confirm arrivals while you're on the road.",
        positiveAction: "Change to \"Allow all the time\"",
      },
    });
    await BG.start();
    return { ok: true };
  } catch (e: any) {
    return { ok: false, reason: String(e?.message || e) };
  }
}

export async function stopBackgroundLocation(): Promise<void> {
  if (!isNativeApp()) return;
  try { const BG = (await import("@transistorsoft/capacitor-background-geolocation")).default as any; await BG.stop(); } catch { /* ignore */ }
}

// ─────────────────────────────── Bluetooth Stripe Terminal ───────────────────────────────
// Discover + connect a Bluetooth reader (Stripe Reader M2) and collect a card-present payment.
// The web app calls collectCardPayment(); the native plugin drives the reader. In a browser this
// returns not_supported so the UI can fall back to the existing Stripe Checkout (card-entry) flow.
//
// Your server must expose a connection-token endpoint for Terminal, e.g. POST /api/terminal/token
// returning { secret } from stripe.terminal.connectionTokens.create() (on the connected account).

export async function readerAvailable(): Promise<boolean> {
  return isNativeApp(); // Bluetooth readers require the native shell.
}

export async function collectCardPayment(opts: {
  amountCents: number;
  paymentIntentClientSecret: string;   // created server-side for the invoice
  tokenUrl?: string;
}): Promise<{ ok: boolean; reason?: string }> {
  if (!isNativeApp()) return { ok: false, reason: "not_supported_use_web_checkout" };
  try {
    // NOTE: this is the integration seam for Phase 2. Wire it to the chosen Terminal plugin:
    //   1. fetch a connection token from opts.tokenUrl (default /api/terminal/token)
    //   2. discoverReaders({ discoveryMethod: bluetoothProximity })
    //   3. connectBluetoothReader(reader)
    //   4. collectPaymentMethod(opts.paymentIntentClientSecret) → processPayment()
    // Left as a typed stub until the plugin is added in Phase 2.
    return { ok: false, reason: "terminal_not_wired_yet" };
  } catch (e: any) {
    return { ok: false, reason: String(e?.message || e) };
  }
}
