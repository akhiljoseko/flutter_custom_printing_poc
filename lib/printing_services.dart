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
    try {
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

      return await Printing.directPrintPdf(
        printer: targetPrinter,
        onLayout: (PdfPageFormat format) async => docBytes,
        format: pageFormat,
        usePrinterSettings: true,
      );
    } catch (e) {
      return false;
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
      await scriptFile.writeAsString('''
param (
    [string]\$PrinterName
)
[System.Reflection.Assembly]::LoadWithPartialName("System.Drawing") | Out-Null
\$settings = New-Object System.Drawing.Printing.PrinterSettings
\$settings.PrinterName = \$PrinterName
\$settings.PaperSizes | ForEach-Object {
    [PSCustomObject]@{
        Name = \$_.PaperName
        Width = [Math]::Round(\$_.Width * 0.254, 1)
        Height = [Math]::Round(\$_.Height * 0.254, 1)
    }
} | ConvertTo-Json
''');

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
}
