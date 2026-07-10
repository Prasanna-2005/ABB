# nozzle_inspector

## Run the app on Android from Terminal

### Prerequisites

- Flutter SDK installed and available in your PATH.
- Android SDK installed.
- An Android device connected via USB or an Android emulator running.
- `adb` available in your PATH.
- If using a physical device, USB debugging enabled.

### Run the app

Place the onnx in asset dir of flutter project...
From the project root:

```bash
cd SRC
flutter clean
flutter pub get
flutter run
```

If you have multiple devices connected, select the target device from the list shown by `flutter run`.

### Optional device check

To verify Android devices:

```bash
adb devices
```
