import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'printing_domain.dart';

/// Service interface to generate the documents.
abstract interface class DocumentGenerator {
  /// Generates a document of the given sheet size with a rectangle printed on it.
  Future<Uint8List> generateDocument(
    SheetSize sheetSize,
    RectangleBounds rectBounds,
  );
}

/// Service interface to interact with printing APIs.
abstract interface class PrintService {
  /// Fetches the list of printers available on the system.
  Future<List<PrinterDevice>> getAvailablePrinters();

  /// Prints the document by showing the system print dialog.
  Future<bool> printWithDialog(Uint8List docBytes, SheetSize sheetSize);

  /// Direct prints the document to the specified printer without showing a dialog.
  Future<bool> directPrint(
    PrinterDevice printer,
    Uint8List docBytes,
    SheetSize sheetSize,
  );

  /// Exports the document to a PDF file on the filesystem using a save-file dialog.
  Future<bool> exportToFile(Uint8List docBytes, String defaultFileName);

  /// Checks if the printer has a custom sheet configured that matches the target sheet dimensions.
  Future<bool> verifyPaperSizeSupported(PrinterDevice printer, SheetSize sheetSize);
}

/// Concrete implementation of [DocumentGenerator] using the `pdf` package.
class PdfDocumentGenerator implements DocumentGenerator {
  @override
  Future<Uint8List> generateDocument(
    SheetSize sheetSize,
    RectangleBounds rectBounds,
  ) async {
    final pdf = pw.Document();

    // Set the format to matches the custom sheet size exactly.
    final pageFormat = PdfPageFormat(
      sheetSize.widthInPoints,
      sheetSize.heightInPoints,
      marginAll: 0,
    );

    pdf.addPage(
      pw.Page(
        pageFormat: pageFormat,
        build: (pw.Context context) {
          // Render the rectangle at the specified position.
          // Note: pw.Stack and pw.Positioned measure from top-left, matching Flutter's layout behavior.
          return pw.Stack(
            children: [
              pw.Positioned(
                left: rectBounds.xInPoints,
                top: rectBounds.yInPoints,
                child: pw.Container(
                  width: rectBounds.widthInPoints,
                  height: rectBounds.heightInPoints,
                  decoration: pw.BoxDecoration(
                    color: PdfColors.blue50, // light fill for visibility
                    border: pw.Border.all(color: PdfColors.blue900, width: 1.5),
                  ),
                  alignment: pw.Alignment.center,
                  padding: const pw.EdgeInsets.all(4),
                  child: pw.Text(
                    '${rectBounds.width.toStringAsFixed(1)}x${rectBounds.height.toStringAsFixed(1)} ${rectBounds.unit.label}\n'
                    '@ (${rectBounds.x.toStringAsFixed(1)}, ${rectBounds.y.toStringAsFixed(1)})',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: 8,
                      color: PdfColors.blue900,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );

    return pdf.save();
  }
}

/// Concrete implementation of [PrintService] using `printing` and `file_picker`.
class PdfPrintingService implements PrintService {
  /// Asynchronous lock used to serialize direct printing requests.
  /// Prevents concurrent registry modification conflicts during print execution.
  Future<void> _printLock = Future.value();

  /// Creates a [PdfPrintingService] and triggers a self-healing registry recovery on startup.
  PdfPrintingService() {
    if (Platform.isWindows) {
      _healRegistryOnStartup();
    }
  }

  @override
  Future<List<PrinterDevice>> getAvailablePrinters() async {
    try {
      final printers = await Printing.listPrinters();
      return printers
          .map(
            (p) =>
                PrinterDevice(name: p.name, url: p.url, isDefault: p.isDefault),
          )
          .toList();
    } catch (e) {
      // Return empty list or fall back gracefully
      return const [];
    }
  }

  @override
  Future<bool> printWithDialog(Uint8List docBytes, SheetSize sheetSize) async {
    final pageFormat = PdfPageFormat(
      sheetSize.widthInPoints,
      sheetSize.heightInPoints,
      marginAll: 0,
    );

    return await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => docBytes,
      name: 'Custom_Size_Print_Job',
      format: pageFormat,
    );
  }

  @override
  Future<bool> directPrint(
    PrinterDevice printer,
    Uint8List docBytes,
    SheetSize sheetSize,
  ) async {
    bool success = false;
    final previousLock = _printLock;
    final completer = Completer<void>();
    _printLock = completer.future;

    try {
      // Wait for any previous print job execution queue to clear
      await previousLock;
      success = await _executeDirectPrint(printer, docBytes, sheetSize);
    } catch (_) {
      success = false;
    } finally {
      // Release the lock for subsequent queued printing commands
      completer.complete();
    }

    return success;
  }

  /// Internal implementation of direct print execution.
  Future<bool> _executeDirectPrint(
    PrinterDevice printer,
    Uint8List docBytes,
    SheetSize sheetSize,
  ) async {
    String? backupBase64;
    final bool isWindows = Platform.isWindows;
    final tempDir = Directory.systemTemp;
    final scriptFile = File('${tempDir.path}/manage_devmode.ps1');

    try {
      if (isWindows) {
        // 1. Temporarily configure the custom sheet size in the registry
        backupBase64 = await _applyTemporaryPrinterSettings(
          printer: printer,
          sheetSize: sheetSize,
          scriptFile: scriptFile,
        );
      }

      final pageFormat = PdfPageFormat(
        sheetSize.widthInPoints,
        sheetSize.heightInPoints,
        marginAll: 0,
      );

      // We need to resolve the package's Printer object matching our PrinterDevice url.
      final printers = await Printing.listPrinters();
      final targetPrinter = printers.firstWhere(
        (p) => p.url == printer.url || p.name == printer.name,
        orElse: () => throw Exception('Printer not found'),
      );

      // 2. Direct print with default native configuration (usePrinterSettings: true)
      // which will now fetch our overridden custom settings.
      return await Printing.directPrintPdf(
        printer: targetPrinter,
        onLayout: (PdfPageFormat format) async => docBytes,
        format: pageFormat,
        usePrinterSettings: true,
      );
    } catch (e) {
      return false;
    } finally {
      if (isWindows && backupBase64 != null) {
        // 3. Restore the original DEVMODE back to registry
        await _restorePrinterSettings(
          printer: printer,
          backupBase64: backupBase64,
          scriptFile: scriptFile,
        );
      }
    }
  }

  @override
  Future<bool> exportToFile(Uint8List docBytes, String defaultFileName) async {
    try {
      final String? outputPath = await FilePicker.saveFile(
        dialogTitle: 'Export PDF Document',
        fileName: defaultFileName,
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );

      if (outputPath == null) {
        return false; // User cancelled
      }

      final file = File(outputPath);
      await file.writeAsBytes(docBytes);
      return true;
    } catch (e) {
      return false;
    }
  }

  @override
  Future<bool> verifyPaperSizeSupported(PrinterDevice printer, SheetSize sheetSize) async {
    // Only perform validation on Windows, since PowerShell is Windows-specific.
    // For other platforms, we default to true to allow printing.
    if (!Platform.isWindows) {
      return true;
    }

    try {
      final tempDir = Directory.systemTemp;
      final scriptFile = File('${tempDir.path}/list_papers.ps1');
      await scriptFile.writeAsString(_powershellListPapersScript);

      final result = await Process.run('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptFile.path,
        '-PrinterName',
        printer.name,
      ]);

      if (result.exitCode != 0) {
        return false;
      }

      final dynamic decoded = jsonDecode(result.stdout);
      List<dynamic> papers = [];
      if (decoded is List) {
        papers = decoded;
      } else if (decoded is Map) {
        papers = [decoded];
      }

      // Convert target dimensions to mm for exact matching.
      final targetMm = sheetSize.convertTo(MeasurementUnit.mm);
      final double targetW = targetMm.width;
      final double targetH = targetMm.height;

      // Check if any paper size matches within a 1.5mm tolerance.
      const double tolerance = 1.5;
      for (final paper in papers) {
        final double w = (paper['Width'] as num).toDouble();
        final double h = (paper['Height'] as num).toDouble();

        // Check both standard orientation and landscape/flipped matching
        final bool normalMatch = (w - targetW).abs() <= tolerance && (h - targetH).abs() <= tolerance;
        final bool flippedMatch = (w - targetH).abs() <= tolerance && (h - targetW).abs() <= tolerance;

        if (normalMatch || flippedMatch) {
          return true;
        }
      }

      return false;
    } catch (e) {
      // Fallback to true if scripting fails, to avoid blocking print jobs on permission issues.
      return true;
    }
  }

  /// Scans for and restores any leftover print preferences backups on application startup.
  /// This ensures that if the application was unexpectedly terminated during a print job,
  /// the user's printer registry settings are healed back to their original state.
  Future<void> _healRegistryOnStartup() async {
    try {
      final tempDir = Directory.systemTemp;
      final scriptFile = File('${tempDir.path}/heal_devmode.ps1');
      await scriptFile.writeAsString(_powershellHealScript);

      await Process.run('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptFile.path,
      ]);
    } catch (_) {
      // Fallback silently on startup
    }
  }

  /// Helper function to configure temporary custom sheet settings in the registry.
  /// Modifies the standard DEVMODE fields in both DevModes2 (active Win10/11 preferences)
  /// and DevModePerUser keys, then invalidates the spooler cache via WM_DEVMODECHANGE.
  ///
  /// Returns the Base64 backup representation if successful, or null otherwise.
  Future<String?> _applyTemporaryPrinterSettings({
    required PrinterDevice printer,
    required SheetSize sheetSize,
    required File scriptFile,
  }) async {
    try {
      await scriptFile.writeAsString(_powershellDevModeScript);

      final targetMm = sheetSize.convertTo(MeasurementUnit.mm);
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptFile.path,
        '-Action',
        'set',
        '-PrinterName',
        printer.name,
        '-WidthMm',
        targetMm.width.toString(),
        '-HeightMm',
        targetMm.height.toString(),
      ]);

      if (result.exitCode == 0) {
        final output = result.stdout.toString().trim();
        final match = RegExp(r'BACKUP:(.*)').firstMatch(output);
        if (match != null) {
          return match.group(1)?.trim();
        }
      }
    } catch (_) {
      // Fallback gracefully
    }
    return null;
  }

  /// Restores the original printer preferences from the backup payload and broadcasts another
  /// WM_DEVMODECHANGE notification to invalidate the system print spooler cache.
  Future<void> _restorePrinterSettings({
    required PrinterDevice printer,
    required String backupBase64,
    required File scriptFile,
  }) async {
    try {
      // Delay restoring registry to allow the spooler to fully process and lock the printing job settings
      await Future.delayed(const Duration(seconds: 5));

      await Process.run('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptFile.path,
        '-Action',
        'restore',
        '-PrinterName',
        printer.name,
        '-BackupBase64',
        backupBase64,
      ]);
    } catch (_) {
      // Fallback gracefully
    }
  }

  /// PowerShell script that backs up, modifies, and restores DEVMODE printer preferences
  /// in the registry (specifically HKCU:\Printers\DevModes2 and HKCU:\Printers\DevModePerUser)
  /// to apply a custom page size temporarily. It also invalidates the winspool printer cache
  /// in running processes by broadcasting the WM_DEVMODECHANGE window message.
  static const String _powershellDevModeScript = r'''
param (
    [string]$Action,
    [string]$PrinterName,
    [double]$WidthMm,
    [double]$HeightMm,
    [string]$BackupBase64
)

$code = @"
using System;
using System.Runtime.InteropServices;

public class Win32Printer {
    [DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern int OpenPrinter(string pPrinterName, out IntPtr phPrinter, IntPtr pDefault);

    [DllImport("winspool.drv", SetLastError = true)]
    public static extern int ClosePrinter(IntPtr hPrinter);

    [DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern int DocumentProperties(IntPtr hWnd, IntPtr hPrinter, string pDeviceName, IntPtr pDevModeOutput, IntPtr pDevModeInput, int fMode);

    public static byte[] GetDefaultDevMode(string printerName) {
        IntPtr hPrinter = IntPtr.Zero;
        try {
            int ret = OpenPrinter(printerName, out hPrinter, IntPtr.Zero);
            if (ret == 0) return null;

            int size = DocumentProperties(IntPtr.Zero, hPrinter, printerName, IntPtr.Zero, IntPtr.Zero, 0);
            if (size <= 0) return null;

            IntPtr pDevMode = Marshal.AllocCoTaskMem(size);
            ret = DocumentProperties(IntPtr.Zero, hPrinter, printerName, pDevMode, IntPtr.Zero, 2); // DM_OUT_BUFFER
            if (ret >= 0) {
                byte[] bytes = new byte[size];
                Marshal.Copy(pDevMode, bytes, 0, size);
                return bytes;
            }
            return null;
        } finally {
            if (hPrinter != IntPtr.Zero) ClosePrinter(hPrinter);
        }
    }
}
"@

$notifyCode = @"
using System;
using System.Runtime.InteropServices;

public class Win32Notifier {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool SendNotifyMessage(IntPtr hWnd, uint Msg, IntPtr wParam, string lParam);

    private static readonly IntPtr HWND_BROADCAST = (IntPtr)0xffff;
    private const uint WM_DEVMODECHANGE = 0x001B;

    public static void Notify(string printerName) {
        SendNotifyMessage(HWND_BROADCAST, WM_DEVMODECHANGE, IntPtr.Zero, printerName);
    }
}
"@

$regKeys = @("HKCU:\Printers\DevModes2", "HKCU:\Printers\DevModePerUser")
$backupPath = "HKCU:\Printers\DevModeBackup"

function Set-Int16($arr, $offset, $value) {
    $b = [System.BitConverter]::GetBytes([Int16]$value)
    $arr[$offset] = $b[0]
    $arr[$offset + 1] = $b[1]
}

function Get-Int32($arr, $offset) {
    return [System.BitConverter]::ToInt32($arr, $offset)
}

function Set-Int32($arr, $offset, $value) {
    $b = [System.BitConverter]::GetBytes([Int32]$value)
    $arr[$offset] = $b[0]
    $arr[$offset + 1] = $b[1]
    $arr[$offset + 2] = $b[2]
    $arr[$offset + 3] = $b[3]
}

if ($Action -eq "set") {
    $val = $null
    $valKey = $null
    
    foreach ($rk in $regKeys) {
        $v = (Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue).$PrinterName
        if ($v -ne $null) {
            $val = $v
            $valKey = $rk
            break
        }
    }
    
    $originalBackup = "NONE"
    if ($val -eq $null) {
        if (-not ([System.Management.Automation.PSTypeName]"Win32Printer").Type) {
            Add-Type -TypeDefinition $code -ErrorAction SilentlyContinue
        }
        $val = [Win32Printer]::GetDefaultDevMode($PrinterName)
    } else {
        $originalBackup = "$valKey|$([Convert]::ToBase64String($val))"
    }

    if ($val -eq $null) {
        Write-Error "Could not retrieve DEVMODE for printer $PrinterName"
        exit 1
    }

    # Query printer paper sizes to find the matched paper size RawKind ID
    $paperSizeId = 0
    try {
        [System.Reflection.Assembly]::LoadWithPartialName("System.Drawing") | Out-Null
        $settings = New-Object System.Drawing.Printing.PrinterSettings
        $settings.PrinterName = $PrinterName
        
        $targetW = $WidthMm
        $targetH = $HeightMm
        $tolerance = 1.5
        
        foreach ($ps in $settings.PaperSizes) {
            $wMm = [Math]::Round($ps.Width * 0.254, 1)
            $hMm = [Math]::Round($ps.Height * 0.254, 1)
            
            $matchNormal = [Math]::Abs($wMm - $targetW) -le $tolerance -and [Math]::Abs($hMm - $targetH) -le $tolerance
            $matchFlipped = [Math]::Abs($wMm - $targetH) -le $tolerance -and [Math]::Abs($hMm - $targetW) -le $tolerance
            
            if ($matchNormal -or $matchFlipped) {
                $paperSizeId = $ps.RawKind
                break
            }
        }
    } catch {}

    # Write backup entry in DevModeBackup key for self-healing
    if (-not (Test-Path $backupPath)) {
        New-Item -Path "HKCU:\Printers" -Name "DevModeBackup" -Force | Out-Null
    }
    Set-ItemProperty -Path $backupPath -Name $PrinterName -Value $originalBackup -Force | Out-Null

    $modifiedBytes = $val.Clone()
    $fields = Get-Int32 $modifiedBytes 72
    $fields = $fields -bor (0x1 -bor 0x2 -bor 0x4 -bor 0x8)
    Set-Int32 $modifiedBytes 72 $fields

    $w = [Int16][Math]::Round($WidthMm * 10)
    $h = [Int16][Math]::Round($HeightMm * 10)

    $orient = [Int16]1
    if ($w -gt $h) {
        $orient = [Int16]2
    }

    Set-Int16 $modifiedBytes 76 $orient
    Set-Int16 $modifiedBytes 78 $paperSizeId
    Set-Int16 $modifiedBytes 80 $h
    Set-Int16 $modifiedBytes 82 $w

    foreach ($rk in $regKeys) {
        Set-ItemProperty -Path $rk -Name $PrinterName -Value $modifiedBytes -ErrorAction SilentlyContinue
    }
    
    # Broadcast notification to invalidate winspool cache in running apps
    if (-not ([System.Management.Automation.PSTypeName]"Win32Notifier").Type) {
        Add-Type -TypeDefinition $notifyCode -ErrorAction SilentlyContinue
    }
    [Win32Notifier]::Notify($PrinterName)
    
    Write-Output "BACKUP:$originalBackup"
}
elseif ($Action -eq "restore") {
    # Remove backup key entry since we are restoring successfully
    if (Test-Path $backupPath) {
        Remove-ItemProperty -Path $backupPath -Name $PrinterName -ErrorAction SilentlyContinue
    }

    if ($BackupBase64 -eq "NONE" -or $BackupBase64 -eq $null -or $BackupBase64 -eq "") {
        foreach ($rk in $regKeys) {
            Remove-ItemProperty -Path $rk -Name $PrinterName -ErrorAction SilentlyContinue
        }
    } else {
        $parts = $BackupBase64.Split('|')
        if ($parts.Length -eq 2) {
            $keyPath = $parts[0]
            $bytes = [Convert]::FromBase64String($parts[1])
            Set-ItemProperty -Path $keyPath -Name $PrinterName -Value $bytes -ErrorAction SilentlyContinue
            
            foreach ($rk in $regKeys) {
                if ($rk -ne $keyPath) {
                    Remove-ItemProperty -Path $rk -Name $PrinterName -ErrorAction SilentlyContinue
                }
            }
        }
    }
    
    # Broadcast notification to invalidate winspool cache in running apps after restore
    if (-not ([System.Management.Automation.PSTypeName]"Win32Notifier").Type) {
        Add-Type -TypeDefinition $notifyCode -ErrorAction SilentlyContinue
    }
    [Win32Notifier]::Notify($PrinterName)
    
    Write-Output "RESTORED"
}
''';

  /// PowerShell script that lists all paper sizes (forms) supported by the printer,
  /// returning their names, width, and height in millimeters as a JSON array.
  static const String _powershellListPapersScript = r'''
param (
    [string]$PrinterName
)
[System.Reflection.Assembly]::LoadWithPartialName("System.Drawing") | Out-Null
$settings = New-Object System.Drawing.Printing.PrinterSettings
$settings.PrinterName = $PrinterName
$settings.PaperSizes | ForEach-Object {
    [PSCustomObject]@{
        Name = $_.PaperName
        Width = [Math]::Round($_.Width * 0.254, 1)
        Height = [Math]::Round($_.Height * 0.254, 1)
    }
} | ConvertTo-Json
''';

  /// PowerShell script that scans HKCU:\Printers\DevModeBackup and restores any leftover
  /// settings, then invalidates the caches, cleaning up the registry.
  static const String _powershellHealScript = r'''
$notifyCode = @"
using System;
using System.Runtime.InteropServices;

public class Win32Notifier {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool SendNotifyMessage(IntPtr hWnd, uint Msg, IntPtr wParam, string lParam);

    private static readonly IntPtr HWND_BROADCAST = (IntPtr)0xffff;
    private const uint WM_DEVMODECHANGE = 0x001B;

    public static void Notify(string printerName) {
        SendNotifyMessage(HWND_BROADCAST, WM_DEVMODECHANGE, IntPtr.Zero, printerName);
    }
}
"@

$backupPath = "HKCU:\Printers\DevModeBackup"
$regKeys = @("HKCU:\Printers\DevModes2", "HKCU:\Printers\DevModePerUser")

if (Test-Path $backupPath) {
    $item = Get-Item -Path $backupPath -ErrorAction SilentlyContinue
    if ($item -ne $null) {
        foreach ($prop in $item.Property) {
            $val = $item.GetValue($prop)
            if ($val -ne $null -and $val -ne "") {
                $parts = $val.Split('|')
                if ($parts.Length -eq 2) {
                    $keyPath = $parts[0]
                    $bytes = [Convert]::FromBase64String($parts[1])
                    
                    # Restore backup bytes to the correct key
                    Set-ItemProperty -Path $keyPath -Name $prop -Value $bytes -ErrorAction SilentlyContinue
                    
                    # Clean up the other registry keys
                    foreach ($rk in $regKeys) {
                        if ($rk -ne $keyPath) {
                            Remove-ItemProperty -Path $rk -Name $prop -ErrorAction SilentlyContinue
                        }
                    }
                }
            }
            # Remove from backup registry key
            Remove-ItemProperty -Path $backupPath -Name $prop -ErrorAction SilentlyContinue
            
            # Broadcast notification
            if (-not ([System.Management.Automation.PSTypeName]"Win32Notifier").Type) {
                Add-Type -TypeDefinition $notifyCode -ErrorAction SilentlyContinue
            }
            [Win32Notifier]::Notify($prop)
        }
    }
}
''';
}
