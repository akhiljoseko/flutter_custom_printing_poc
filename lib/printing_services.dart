import 'dart:async';
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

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
