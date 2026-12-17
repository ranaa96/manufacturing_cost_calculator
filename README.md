# Manufacturing Cost Calculator (Android-first)

Flutter starter project for an Android-first sheet-metal manufacturing cost calculator.

## Included in this starter
- Arabic RTL-friendly initial UI
- Editable material prices stored locally on the device (SharedPreferences)
- Editable process prices
- Manual first-pass costing for material weight, laser minutes, bending hits, paint area, assembly, waste and profit
- Basic result for unit cost, batch cost and suggested unit selling price

## Not implemented yet
- Image/DXF/STEP/DWG/SolidWorks upload and parsing
- AI vision / OCR / engineering analysis
- Automatic nesting, laser time estimation, bend recognition, or paint surface calculation
- Production-grade validation and test suite

These require a backend/API and engineering file-processing libraries. Never put an AI provider secret key inside the Android app; call the AI service through a secured backend.

## Run
1. Install Flutter SDK.
2. Run `flutter pub get`.
3. Run `flutter run` on an Android device or emulator.

This scaffold has not been compiled in this environment because Flutter SDK is not installed here.
