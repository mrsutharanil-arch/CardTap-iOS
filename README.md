# CardTap (iOS)

Fast, offline SwiftUI iPhone application for scanning **any document or business card** with **auto-selection** of **Party Name (important)**, **Contact Name**, **Contact Number**, **Email Address**, and **Address** — plus flexible Contact Number options.

## Key Features

- **Scan Any Document or Business Card**:
  - **Fast Camera Scan**: Custom `AVFoundation` live viewfinder with continuous autofocus, flashlight toggle, and instant capture.
  - **Auto-Crop Doc**: Built-in `VNDocumentCameraViewController` with perspective correction.
  - **From Photos**: `PhotosPicker` for scanning saved photos or screenshots.
- **On-Device OCR & Auto-Selection** (`Vision` + `NaturalLanguage` + `NSDataDetector`):
  - Uses Vision text bounding-box height and business-card role heuristics (`Director`, `Proprietor`, `Partner`, `Manager`, etc.) to auto-select **Party Name**, **Contact Name**, **Contact Number**, **Email Address**, and **Address**.
  - **Auto-Selected Suggestion Chips** highlight active picks with checkmarks and include a 1-tap **Auto-Select Best** reset.
  - **Tap any scanned line** to assign it manually to any field.
- **Flexible Contact Number Options**:
  - Switch number labels inline (`Mobile`, `WhatsApp`, `Office`, `Work`, `Home`, `Main`, `Other`).
  - Per-number options menu (`...`) to **Set as Primary Number**, **Add/Remove `+91` Prefix**, **Add Another Copy**, or **Remove**.
  - **Add Number** & **Add Option** menu (including quick **Paste Number** from clipboard).
- **Direct WhatsApp Message Send**:
  - 1-tap WhatsApp message buttons on scanned contact numbers, bottom review bar (**Open WhatsApp Chat**, **Write Message & Send**, and **Save & Open WhatsApp**), **Recently Saved**, and **Saved iPhone Contacts**.
  - Automatically normalizes 10-digit numbers with `+91` (via `whatsapp://send` with `https://wa.me/` fallback).
- **iPhone Camera & Contacts Permissions (Read & Write)**:
  - Camera permission (`NSCameraUsageDescription` + `AVCaptureDevice.requestAccess`)
  - Contacts read & write permission (`NSContactsUsageDescription` + `CNContactStore.requestAccess`, including iOS 18 `.limited` support)
  - Duplicate check & merge against existing iPhone Contacts.

## Opening & Running in Xcode (Mac)

1. Copy the `BillContactScanner` folder to a Mac with Xcode 15+ installed.
2. Open `BillContactScanner.xcodeproj` in Xcode.
3. Select the **BillContactScanner** target -> **Signing & Capabilities** -> pick your Apple Developer **Team** and adjust the Bundle Identifier if needed (`com.atexh.billcontactscanner`).
4. Connect your iPhone and click **Run** (`Cmd + R`).

## Cloud Build Without a Mac (GitHub Actions)

1. Push the `BillContactScanner` folder contents to a GitHub repository (`main` branch).
2. Open the **Actions** tab and run **Build CardTap iOS** (`.github/workflows/build-ios.yml` on `macos-15`).
3. Download the generated `CardTap-unsigned-ipa` artifact (sign with Sideloadly / AltStore / Apple Developer certificate to install on an iPhone).
