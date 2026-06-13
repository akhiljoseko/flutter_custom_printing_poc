import 'package:flutter/foundation.dart';

import 'printing_domain.dart';
import 'printing_services.dart';

class PrintController extends ChangeNotifier {
  final DocumentGenerator _documentGenerator;
  final PrintService _printService;

  // Measurement state
  MeasurementUnit _unit = MeasurementUnit.cm;

  // Sheet dimensions
  double _sheetWidth = 15.0;
  double _sheetHeight = 15.0;

  // Rectangle dimensions
  double _rectX = 2.0;
  double _rectY = 2.0;
  double _rectWidth = 5.0;
  double _rectHeight = 5.0;

  // Printers state
  List<PrinterDevice> _printers = [];
  PrinterDevice? _selectedPrinter;

  // Status state
  bool _isLoading = false;
  String? _errorMessage;
  String? _infoMessage;

  PrintController({
    required this._documentGenerator,
    required this._printService,
  }) {
    _init();
  }

  Future<void> _init() async {
    await refreshPrinters();
  }

  // Getters
  MeasurementUnit get unit => _unit;
  double get sheetWidth => _sheetWidth;
  double get sheetHeight => _sheetHeight;
  double get rectX => _rectX;
  double get rectY => _rectY;
  double get rectWidth => _rectWidth;
  double get rectHeight => _rectHeight;

  List<PrinterDevice> get printers => _printers;
  PrinterDevice? get selectedPrinter => _selectedPrinter;

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String? get infoMessage => _infoMessage;

  /// Validates if the rectangle fits within the sheet and all values are positive.
  bool get isValid {
    if (_sheetWidth <= 0 || _sheetHeight <= 0) return false;
    if (_rectWidth <= 0 || _rectHeight <= 0) return false;
    if (_rectX < 0 || _rectY < 0) return false;
    return (_rectX + _rectWidth <= _sheetWidth) &&
        (_rectY + _rectHeight <= _sheetHeight);
  }

  String get validationErrorReason {
    if (_sheetWidth <= 0 || _sheetHeight <= 0) {
      return 'Sheet dimensions must be greater than zero.';
    }
    if (_rectWidth <= 0 || _rectHeight <= 0) {
      return 'Rectangle dimensions must be greater than zero.';
    }
    if (_rectX < 0 || _rectY < 0) {
      return 'Rectangle coordinates cannot be negative.';
    }
    if (_rectX + _rectWidth > _sheetWidth) {
      return 'Rectangle width + X offset exceeds the sheet width.';
    }
    if (_rectY + _rectHeight > _sheetHeight) {
      return 'Rectangle height + Y offset exceeds the sheet height.';
    }
    return '';
  }

  SheetSize get sheetSize =>
      SheetSize(width: _sheetWidth, height: _sheetHeight, unit: _unit);
  RectangleBounds get rectBounds => RectangleBounds(
    x: _rectX,
    y: _rectY,
    width: _rectWidth,
    height: _rectHeight,
    unit: _unit,
  );

  // Setters & Updaters
  void setUnit(MeasurementUnit newUnit) {
    if (_unit == newUnit) return;

    // Convert all dimensional parameters to retain physical sizes
    _sheetWidth = double.parse(
      newUnit.fromPoints(_unit.toPoints(_sheetWidth)).toStringAsFixed(2),
    );
    _sheetHeight = double.parse(
      newUnit.fromPoints(_unit.toPoints(_sheetHeight)).toStringAsFixed(2),
    );
    _rectX = double.parse(
      newUnit.fromPoints(_unit.toPoints(_rectX)).toStringAsFixed(2),
    );
    _rectY = double.parse(
      newUnit.fromPoints(_unit.toPoints(_rectY)).toStringAsFixed(2),
    );
    _rectWidth = double.parse(
      newUnit.fromPoints(_unit.toPoints(_rectWidth)).toStringAsFixed(2),
    );
    _rectHeight = double.parse(
      newUnit.fromPoints(_unit.toPoints(_rectHeight)).toStringAsFixed(2),
    );


    _unit = newUnit;
    clearMessages();
    notifyListeners();
  }

  void updateSheetWidth(double val) {
    _sheetWidth = val;
    clearMessages();
    notifyListeners();
  }

  void updateSheetHeight(double val) {
    _sheetHeight = val;
    clearMessages();
    notifyListeners();
  }

  void updateRectX(double val) {
    _rectX = val;
    clearMessages();
    notifyListeners();
  }

  void updateRectY(double val) {
    _rectY = val;
    clearMessages();
    notifyListeners();
  }

  void updateRectWidth(double val) {
    _rectWidth = val;
    clearMessages();
    notifyListeners();
  }

  void updateRectHeight(double val) {
    _rectHeight = val;
    clearMessages();
    notifyListeners();
  }



  void setSelectedPrinter(PrinterDevice? printer) {
    _selectedPrinter = printer;
    clearMessages();
    notifyListeners();
  }

  void clearMessages() {
    _errorMessage = null;
    _infoMessage = null;
  }

  // Business actions
  Future<void> refreshPrinters() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _printers = await _printService.getAvailablePrinters();
      if (_printers.isNotEmpty) {
        // Find default or first
        final defaultPrinter = _printers.firstWhere(
          (p) => p.isDefault,
          orElse: () => _printers.first,
        );
        _selectedPrinter = defaultPrinter;
      } else {
        _selectedPrinter = null;
      }
    } catch (e) {
      _errorMessage = 'Failed to load printers: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> printDocumentWithDialog() async {
    if (!isValid) {
      _errorMessage = validationErrorReason;
      notifyListeners();
      return;
    }

    _isLoading = true;
    _errorMessage = null;
    _infoMessage = null;
    notifyListeners();

    try {
      final printerToCheck = _selectedPrinter;
      if (printerToCheck != null) {
        final isSupported = await _printService.verifyPaperSizeSupported(printerToCheck, sheetSize);
        if (!isSupported) {
          _errorMessage = 'Error: The custom sheet size ($sheetWidth x $sheetHeight ${unit.label}) is not configured on printer "${printerToCheck.name}". Please create a custom paper form in Windows Printer Properties.';
          _isLoading = false;
          notifyListeners();
          return;
        }
      }

      final docBytes = await _documentGenerator.generateDocument(
        sheetSize,
        rectBounds,
      );
      final success = await _printService.printWithDialog(docBytes, sheetSize);
      if (success) {
        _infoMessage = 'Print preview closed successfully.';
      } else {
        _errorMessage = 'Print job cancelled or failed.';
      }
    } catch (e) {
      _errorMessage = 'Error printing document: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> printDocumentDirect() async {
    if (!isValid) {
      _errorMessage = validationErrorReason;
      notifyListeners();
      return;
    }

    if (_selectedPrinter == null) {
      _errorMessage = 'No printer selected for direct printing.';
      notifyListeners();
      return;
    }

    _isLoading = true;
    _errorMessage = null;
    _infoMessage = null;
    notifyListeners();

    try {
      final isSupported = await _printService.verifyPaperSizeSupported(_selectedPrinter!, sheetSize);
      if (!isSupported) {
        _errorMessage = 'Error: The custom sheet size ($sheetWidth x $sheetHeight ${unit.label}) is not configured on printer "${_selectedPrinter!.name}". Please create a custom paper form in Windows Printer Properties.';
        _isLoading = false;
        notifyListeners();
        return;
      }

      final docBytes = await _documentGenerator.generateDocument(
        sheetSize,
        rectBounds,
      );
      final success = await _printService.directPrint(
        _selectedPrinter!,
        docBytes,
        sheetSize,
      );
      if (success) {
        _infoMessage =
            'Document successfully sent to printer "${_selectedPrinter!.name}".';
      } else {
        _errorMessage = 'Direct printing failed. Verify printer connection.';
      }
    } catch (e) {
      _errorMessage = 'Error in direct printing: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> exportPdfFile() async {
    if (!isValid) {
      _errorMessage = validationErrorReason;
      notifyListeners();
      return;
    }

    _isLoading = true;
    _errorMessage = null;
    _infoMessage = null;
    notifyListeners();

    try {
      final docBytes = await _documentGenerator.generateDocument(
        sheetSize,
        rectBounds,
      );
      final defaultName =
          'custom_sheet_${_sheetWidth.toStringAsFixed(1)}x${_sheetHeight.toStringAsFixed(1)}_${_unit.label}.pdf';
      final success = await _printService.exportToFile(docBytes, defaultName);
      if (success) {
        _infoMessage = 'PDF successfully exported.';
      } else {
        _infoMessage = 'PDF export cancelled.';
      }
    } catch (e) {
      _errorMessage = 'Error exporting PDF: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
