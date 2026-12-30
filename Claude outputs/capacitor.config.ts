import type { CapacitorConfig } from "@capacitor/cli";

// ServiceIQ native shell (Capacitor, "server mode").
// The app loads the live web app directly, so every existing screen works and updates on deploy.
// Native plugins (Bluetooth Stripe Terminal, background geolocation, push) are bridged into the
// web app and used only when running inside this shell.
const config: CapacitorConfig = {
  appId: "net.appdepot.serviceiq",
  appName: "ServiceIQ",
  // No local web assets — we point the WebView at the hosted app.
  webDir: "public",
  server: {
    url: "https://serviceiq.appdepot.net",
    // Only the app's own origin loads in-app; everything else (Stripe, maps) opens in the system
    // browser. Keep this list tight.
    allowNavigation: ["serviceiq.appdepot.net"],
    androidScheme: "https",
    cleartext: false,
  },
  ios: {
    // Let the WebView keep a persistent session so techs aren't logged out between opens.
    limitsNavigationsToAppBoundDomains: false,
  },
  plugins: {
    // Firebase/APNs push — pairs with the server-side notifyTech* code you already have.
    PushNotifications: { presentationOptions: ["badge", "sound", "alert"] },
    // transistorsoft background geolocation is configured at runtime in native-bridge.ts, not here.
  },
};

export default config;
