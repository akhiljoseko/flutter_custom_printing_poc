import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import 'printing_domain.dart';
import 'printing_services.dart';

/// Concrete implementation of [PrintService] tailored for Android OS.
class AndroidPrintingService implements PrintService {
  @override
  Future<List<PrinterDevice>> getAvailablePrinters() async {
    // Android security sandbox restricts programmatic system printer discovery.
    // Return empty list; printer selection is handled natively in the print preview.
    return const [];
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
    // Silent direct printing is blocked by Android OS.
    // Fall back to layoutPdf with the custom page format pre-populated.
    return await printWithDialog(docBytes, sheetSize);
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
    // Android doesn't allow querying printer capabilities programmatically.
    // Return true; the Android print spooler will handle formatting at layout time.
    return true;
  }
}
