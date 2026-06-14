# Windows Custom Sheet Size Direct Printing POC

This project is a Flutter desktop application demonstrating how to achieve **direct printing** (printing without user dialogs or manual page configuration) on custom sheet sizes (such as `180 x 300 mm` labels) on Windows standard office printers.

This document serves as an end-to-end technical explanation of how the project is implemented, the architectural design, challenges faced during development, and how they were solved.

---

## 🎯 Project Objective

When developing business applications, users often need to print on custom label sheets or specific forms (e.g. `180 x 300 mm` labels) multiple times a day. Forcing non-technical users to manually select paper sizes from a system print dialog or constantly modify their default printer properties is not practical.

**The goal of this project is to:**
1. Configure custom page dimensions (e.g., $180 \times 300\text{ mm}$) programmatically.
2. Directly submit the print job to a target printer with zero user interaction.
3. Automatically adapt to the printer's custom form settings without requiring Administrator/Elevated privileges.
4. Work **without** modifying third-party library source code (i.e. leaving the native C++ code of the `printing` Flutter package untouched).

---

## 🏗️ Architectural Overview

The codebase is built on **SOLID principles** and proper **Dependency Inversion** to keep the business logic clean and detached from native Windows APIs:

```mermaid
graph TD
    A[main.dart - UI Layer] -->|Uses| B[PrintController - State & Validation]
    B -->|Calls Abstraction| C[PrintService - Abstraction]
    B -->|Calls Abstraction| D[DocumentGenerator - Abstraction]
    C -->|Implemented on Windows| E[WindowsPrintingService]
    C -->|Implemented on Android| E2[AndroidPrintingService]
    D -->|Implemented by| F[PdfDocumentGenerator - PDF Generation]
    E -->|Writes & Runs| G[manage_devmode.ps1 - PowerShell Script]
    G -->|Modifies| H[HKCU Registry]
```

### Key Components:
1. **Domain Models ([printing_domain.dart](file:///g:/GitHub/print_demo/lib/printing_domain.dart))**:
   - `MeasurementUnit` (Enum): Handles conversions between centimeters (`cm`), millimeters (`mm`), and PDF Points ($1/72$ of an inch).
   - `SheetSize` & `RectangleBounds`: Pure data structures representing the coordinates.
2. **State Management ([print_controller.dart](file:///g:/GitHub/print_demo/lib/print_controller.dart))**:
   - Manages input configurations (width, height, X, Y bounds) and enforces boundaries (ensuring the rectangle shape fits within the configured sheet size).
3. **Document Generator ([printing_services.dart: PdfDocumentGenerator](file:///g:/GitHub/print_demo/lib/printing_services.dart#L43-L99))**:
   - Uses the `pdf` package to construct page structures and place vector drawings on coordinates in real-time.
4. **Windows Print Service ([windows_printing_service.dart: WindowsPrintingService](file:///g:/GitHub/print_demo/lib/windows_printing_service.dart))**:
   - Coordinates the Windows native print process by executing background scripts and temporarily modifying the user registry.
5. **Android Print Service ([android_printing_service.dart: AndroidPrintingService](file:///g:/GitHub/print_demo/lib/android_printing_service.dart))**:
   - Handles printing on Android devices, passing custom media sizes programmatically to the native print dialog spooler.

---

## 🧠 Challenges Faced & Solutions

During development, standard printing methods failed, resulting in alignment distortion, incorrect page scaling, and physical page offsets. Below is a breakdown of these challenges and how they were solved.

### Challenge 1: Third-Party library `usePrinterSettings` limitations
* **The Problem**: 
  - If we set `usePrinterSettings: false` in `Printing.directPrintPdf`, the package's C++ layer zeroes out the printer's `DEVMODE` structure, leaving driver-private fields (margins, resolution, tray configurations) uninitialized. This causes the printer driver to crash or ignore custom sizes.
  - If we set `usePrinterSettings: true`, the package uses the printer's default preferred settings. If the custom sheet is not set as the default/preferred paper size in the system properties, the printer prints using the default standard layout (A4/Letter).
* **The Solution**: 
  - Keep `usePrinterSettings: true` to preserve critical driver-private properties, but temporarily modify the user's default printer preferences in the registry right before submitting the print job, and restore them immediately after.
  - Registry paths modified (User-level, **requires NO administrative elevation**):
    - `HKCU:\Printers\DevModes2` (Modern Windows 10/11 path)
    - `HKCU:\Printers\DevModePerUser` (Legacy Windows path)

### Challenge 2: The 15 mm Sheet Shift (Registry A4 Fallback)
* **The Problem**: 
  - In initial tests, printing on a `180 x 300 mm` sheet shifted the print coordinates to the left by exactly **$15\text{ mm}$**, cropping the left edge.
  - *Mathematical Cause*: Standard A4 width is $210\text{ mm}$. If the driver falls back to A4 and centers it on a centered physical $180\text{ mm}$ guide, the shift is exactly:
    $$\frac{210\text{ mm} - 180\text{ mm}}{2} = 15\text{ mm}$$
  - *Registry Cause*: We were setting the `dmPaperSize` field in the registry `DEVMODE` to `0` (indicating custom page width/height). Many printer drivers reject `dmPaperSize = 0` or default `256` (User-Defined A4) and fallback to A4, ignoring the custom dimensions.
* **The Solution**: 
  - Custom sheets are registered as "Forms" in Windows Print Server Properties (e.g. named `"15-sticker-sheet"`). Each form has a unique system-assigned ID (`RawKind`), which is `10000` on the target printer.
  - The PowerShell script was updated to dynamically search the printer's supported configurations at print time, find the form matching $180 \times 300\text{ mm}$ (checking portrait and landscape rotations), extract its `RawKind` ID, and set `dmPaperSize = RawKind` (e.g. `10000`). This forces the driver to load the correct form configuration.

### Challenge 3: In-Process Spooler Caching
* **The Problem**: 
  - Windows Spooler client library (`winspool.drv`) caches printer preferences in memory when the Flutter app process starts. Even if we modify the registry, a call to `CreateDC` in our running process still retrieves the cached (A4) settings.
* **The Solution**: 
  - We compile a small C# helper class dynamically inside our PowerShell script and broadcast the `WM_DEVMODECHANGE` message using `SendNotifyMessage` after modifying the registry:
    ```csharp
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool SendNotifyMessage(IntPtr hWnd, uint Msg, IntPtr wParam, string lParam);
    
    // SendNotifyMessage(HWND_BROADCAST, WM_DEVMODECHANGE, 0, printerName)
    ```
  - This informs all running applications (including our Flutter process) to immediately invalidate their printer setting cache. The next `CreateDC` call pulls the fresh registry values.

### Challenge 4: Restoration Race Condition
* **The Problem**: 
  - The Flutter method channel `directPrintPdf` returns success as soon as the Device Context (`hDC`) is established in C++.
  - Because of this, the Dart `finally` block runs immediately and restores the registry settings to A4 **before the background spooler has finished reading the registry to print the document**. This caused the spooler to render pages as A4.
* **The Solution**:
  - We added a **5-second asynchronous delay** (`await Future.delayed(const Duration(seconds: 5))`) in our restoration helper function before running the restore PowerShell command. This ensures the spooler has fully processed the job settings.

### Challenge 5: Concurrency Registry Override Conflicts
* **The Problem**:
  - Because the printer preference registry key (`DevModes2`) is a single global state per printer, if the user triggers multiple direct print jobs concurrently, the settings of the different jobs will clash and overwrite each other (e.g. Job B restoring preferences while Job A is starting).
* **The Solution**:
  - We implemented a **Serialized Print Queue (Mutex)** inside `WindowsPrintingService` using a Future chain lock (`_printLock = _printLock.then(...)`).
  - This ensures that subsequent calls to `directPrint` queue themselves and only execute after the previous print job's 5-second restoration delay has completed and the registry is clean.

### Challenge 6: Unexpected Application Termination (App Crash)
* **The Problem**:
  - If the application crashes, gets terminated by the system, or suffers a power loss during the active 5-second print job setting override, the registry backup restore step is skipped. The user's printer is left in a state configured to the custom sheet layout permanently.
* **The Solution**:
  - **Self-Healing Registry Recovery on Startup**: During a print job's `set` operation, the PowerShell script writes the Base64 configuration backup to a dedicated backup registry key `HKCU:\Printers\DevModeBackup` matching the printer's name. It only deletes this entry upon successful restoration.
  - When `WindowsPrintingService` is instantiated on application startup, the constructor triggers `_healRegistryOnStartup()`, which runs a PowerShell script to scan `HKCU:\Printers\DevModeBackup`. If it finds any leftover entries, it restores them back to their printers and deletes the backup key.

---

## 🛠️ Step-by-Step Print Lifecycle

The direct print lifecycle follows these steps:

```mermaid
sequenceDiagram
    participant D as Dart Service
    participant PS as PowerShell Script
    participant R as Registry (DevModes2)
    participant B as Registry (DevModeBackup)
    participant N as Win32 Notification
    participant C as Print Plugin (C++)
    participant SP as Print Spooler
    
    D->>PS: Execute -Action set
    PS->>R: Read current settings
    PS->>PS: Query Form matching 180x300mm to get RawKind ID (10000)
    PS->>B: Write original DEVMODE backup (Self-Healing)
    PS->>R: Modify dimensions & dmPaperSize = 10000
    PS->>N: Broadcast WM_DEVMODECHANGE
    N-->>C: Clears winspool.drv Cache
    D->>C: Invoke directPrintPdf(usePrinterSettings: true)
    C->>C: CreateDC(WINSPOOL, Printer, nullptr) -> Loads 180x300mm settings
    C->>D: Trigger onLayout callback -> returns PDF bytes
    C->>SP: StartDoc & writeJob
    D->>D: Await Future.delayed(5 seconds)
    D->>PS: Execute -Action restore
    PS->>R: Re-apply Base64 backup
    PS->>B: Remove backup entry
    PS->>N: Broadcast WM_DEVMODECHANGE
```

---

## 📁 Key Files & Implementation Details

### 1. `lib/printing_services.dart`
Contains the core platform-agnostic service interfaces:
- **`DocumentGenerator`**: Abstraction for generating documents.
- **`PrintService`**: Abstraction for printer interactions.
- **`PdfDocumentGenerator`**: Implementation using the `pdf` package to generate layout PDFs.

### 2. `lib/windows_printing_service.dart`
Contains the Windows-specific implementation details (`WindowsPrintingService`):
- **`_powershellDevModeScript`**: The PowerShell script (embedded as a clean raw string `r'''` inside the class) containing Win32 C# type definitions, registry value manipulation, form lookup, self-healing backups under `DevModeBackup`, and `SendNotifyMessage` broadcast triggers.
- **`_powershellHealScript`**: Startup PowerShell script that checks `DevModeBackup` and restores any leftover preferences.
- **`_healRegistryOnStartup`**: Private helper method called in the `WindowsPrintingService` constructor to run the startup recovery script.
- **`_printLock`**: Asynchronous Mutex chain to serialize print jobs.
- **`_applyTemporaryPrinterSettings`**:
  - Compiles the PowerShell script to `manage_devmode.ps1` in the temporary folder.
  - Runs with `-Action set` to return the Base64 registry backup.
- **`_restorePrinterSettings`**:
  - Delays for 5 seconds.
  - Runs with `-Action restore` to revert changes and clean up `DevModeBackup`.
- **`directPrint`**:
  - Sequentially chains print execution behind the `_printLock` Mutex.
  - Calls the internal `_executeDirectPrint` which handles backup, layout creation, and restore.

### 3. `lib/android_printing_service.dart`
Contains the Android-specific implementation details (`AndroidPrintingService`):
- **`printWithDialog`**: Launches the native Android print preview dialog (`PrintActivity`) with the page attributes pre-configured to our custom width and height.
- **`directPrint`**: Bypasses silent printing block by falling back to `printWithDialog` since silent/headless PDF printing is prevented by the Android sandbox.
- **`getAvailablePrinters`**: Returns an empty list because printer discovery is blocked by the Android security subsystem. The user selects the printer within the native print preview window.
- **`verifyPaperSizeSupported`**: Defaults to `true` since printer capability checks are not supported programmatically under the Android API sandbox. The spooler automatically formats to the custom sheet attributes.

### 2. `lib/print_controller.dart`
Manages the user interface states, checks sheet size validity, and maps values:
- Prevent shapes from exceeding page margins:
  ```dart
  bool get isValid {
    return (_rectX + _rectWidth <= _sheetWidth) && (_rectY + _rectHeight <= _sheetHeight);
  }
  ```

### 4. `lib/main.dart`
Contains a dynamic preview canvas. It calculates a scaling factor based on screen space and draws the page grid and the custom rectangle in real-time, representing what will physically be output. It also selects the platform-aware print service using dynamic OS checks (`Platform.isWindows` vs `Platform.isAndroid`).

---

## 🏃 Verification and Testing

### Windows Verification
To verify the custom sheet printing on standard printers:
1. **Register Custom Page Size**: In Windows Print Server Properties, create a form matching your sheet dimensions (e.g. `180 x 300 mm`) named `"15-sticker-sheet"`.
2. **Start the Application**:
   ```bash
   flutter run -d windows
   ```
3. **Submit Job**: Configure coordinates (e.g. X = 25 mm, Y = 10 mm, Width = 25 mm, Height = 25 mm) and select your printer. Click **Direct Print (No Dialog)**.
4. **Inspect & Verify**:
   - The printout will align perfectly on the sheet with no 15 mm coordinate shift.
   - The print preferences in Windows settings remain completely untouched (confirming the backup/restore cycle completed successfully).

### Android Verification
To verify the custom sheet setup on Android:
1. **Start the Application**:
   ```bash
   flutter run -d android
   ```
2. **Submit Job**: Configure custom dimensions (e.g. `180 x 300 mm`) and click **Open System Print Dialog** (or **Direct Print**, which falls back to the dialog).
3. **Inspect & Verify**:
   - The Android print preview window launches.
   - **Custom Sheet Attributes**: The sheet size is dynamically set to our custom `180 x 300 mm` size programmatically. The user is *not* required to enter any custom paper dimensions or select them in settings.
   - **Automatic Layout Matching**: The print preview content automatically aligns inside the custom-shaped sticker canvas.
