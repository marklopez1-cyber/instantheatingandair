# Native permission config (added during Phase 1 scaffolding)

These are the exact keys the app needs for background location + Bluetooth reader. Kept here for
reference; I'll wire them into the generated iOS/Android projects.

## iOS — `ios/App/App/Info.plist`

```xml
<!-- Location: foreground + always-on (background) -->
<key>NSLocationWhenInUseUsageDescription</key>
<string>ServiceIQ uses your location to route jobs and confirm arrivals.</string>
<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>ServiceIQ tracks your location in the background so dispatch can route jobs and confirm
on-site arrivals while you're driving between calls.</string>
<key>UIBackgroundModes</key>
<array>
  <string>location</string>
  <string>bluetooth-central</string>   <!-- Stripe Terminal Bluetooth reader -->
  <string>remote-notification</string>
</array>

<!-- Bluetooth (card reader) -->
<key>NSBluetoothAlwaysUsageDescription</key>
<string>ServiceIQ connects to your Stripe card reader over Bluetooth to accept payments on site.</string>

<!-- Stripe Terminal also requires location permission to be granted before connecting a reader. -->
```

## Android — `android/app/src/main/AndroidManifest.xml`

```xml
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_BACKGROUND_LOCATION" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION" />
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />

<!-- Bluetooth (card reader). BLUETOOTH_SCAN with neverForLocation is required on Android 12+. -->
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
<uses-permission android:name="android.permission.BLUETOOTH_SCAN"
    android:usesPermissionFlags="neverForLocation" />
```

Notes:
- Android 10+ requires requesting foreground/coarse+fine location **first**, then separately
  prompting for "Allow all the time" (background). The transistorsoft plugin handles this two-step
  flow; we surface a clear consent screen before it.
- Google Play requires the **background location** use to be declared in the Play Console with a
  short justification video. The directly-downloaded APK is not subject to that review.
