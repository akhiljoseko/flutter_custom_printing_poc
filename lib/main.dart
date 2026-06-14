import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'dart:io';

import 'android_printing_service.dart';
import 'print_controller.dart';
import 'printing_domain.dart';
import 'printing_services.dart';
import 'windows_printing_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MultiProvider(
      providers: [
        Provider<DocumentGenerator>(create: (_) => PdfDocumentGenerator()),
        Provider<PrintService>(
          create: (_) {
            if (Platform.isWindows) {
              return WindowsPrintingService();
            } else {
              return AndroidPrintingService();
            }
          },
        ),
        ChangeNotifierProvider<PrintController>(
          create: (context) => PrintController(
            documentGenerator: context.read<DocumentGenerator>(),
            printService: context.read<PrintService>(),
          ),
        ),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Printing Custom Sheet POC',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: Brightness.dark,
        ),
      ),
      themeMode: ThemeMode.dark,
      home: const PrintingScreen(),
    );
  }
}

class PrintingScreen extends StatefulWidget {
  const PrintingScreen({super.key});

  @override
  State<PrintingScreen> createState() => _PrintingScreenState();
}

class _PrintingScreenState extends State<PrintingScreen> {
  final _sheetWidthCtrl = TextEditingController();
  final _sheetHeightCtrl = TextEditingController();
  final _rectXCtrl = TextEditingController();
  final _rectYCtrl = TextEditingController();
  final _rectWidthCtrl = TextEditingController();
  final _rectHeightCtrl = TextEditingController();

  PrintController? _activeController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _setupControllerListener();
    });
  }

  void _setupControllerListener() {
    if (!mounted) return;
    _activeController = Provider.of<PrintController>(context, listen: false);
    _activeController?.addListener(_onControllerChanged);
    _onControllerChanged(); // Initial values populate
  }

  @override
  void dispose() {
    _activeController?.removeListener(_onControllerChanged);
    _sheetWidthCtrl.dispose();
    _sheetHeightCtrl.dispose();
    _rectXCtrl.dispose();
    _rectYCtrl.dispose();
    _rectWidthCtrl.dispose();
    _rectHeightCtrl.dispose();
    super.dispose();
  }

  /// Synchronize the UI text fields with the controller's values.
  /// This prevents the cursor from jumping during editing by only updating if the value actually differs.
  void _onControllerChanged() {
    if (!mounted) return;
    final controller = _activeController;
    if (controller == null) return;

    _updateFieldIfChanged(_sheetWidthCtrl, controller.sheetWidth);
    _updateFieldIfChanged(_sheetHeightCtrl, controller.sheetHeight);
    _updateFieldIfChanged(_rectXCtrl, controller.rectX);
    _updateFieldIfChanged(_rectYCtrl, controller.rectY);
    _updateFieldIfChanged(_rectWidthCtrl, controller.rectWidth);
    _updateFieldIfChanged(_rectHeightCtrl, controller.rectHeight);
  }

  void _updateFieldIfChanged(TextEditingController ctrl, double val) {
    final currentVal = double.tryParse(ctrl.text);
    if (currentVal == null || (currentVal - val).abs() > 0.001) {
      // Format number cleanly without trailing zeros if possible
      ctrl.text = val
          .toStringAsFixed(2)
          .replaceAll(RegExp(r'\.00$'), '')
          .replaceAll(RegExp(r'(\.\d)0$'), r'\1');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PrintController>();
    final double screenWidth = MediaQuery.of(context).size.width;
    final bool isLargeScreen = screenWidth > 850;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Flutter Printing: Custom Sheet POC'),
        elevation: 4,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Printers',
            onPressed: controller.isLoading ? null : controller.refreshPrinters,
          ),
        ],
      ),
      body: Row(
        children: [
          if (isLargeScreen) ...[
            // Left pane: Controls
            SizedBox(width: 380, child: _buildControlsPane(controller)),
            const VerticalDivider(width: 1, thickness: 1),
            // Right pane: Preview Canvas
            Expanded(child: _buildPreviewPane(controller)),
          ] else ...[
            // Responsive mobile/narrow screen layout
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    _buildControlsPane(controller, shrinkWrap: true),
                    const Divider(height: 1, thickness: 1),
                    SizedBox(height: 400, child: _buildPreviewPane(controller)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildControlsPane(
    PrintController controller, {
    bool shrinkWrap = false,
  }) {
    final theme = Theme.of(context);

    return Container(
      color: theme.colorScheme.surfaceContainerLowest,
      child: ListView(
        shrinkWrap: shrinkWrap,
        physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.all(16.0),
        children: [
          // Unit Selection
          _buildCard(
            title: 'Measurement Unit',
            icon: Icons.square_foot,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select the unit for sheet and shape dimensions.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                SegmentedButton<MeasurementUnit>(
                  segments: const [
                    ButtonSegment(
                      value: MeasurementUnit.cm,
                      label: Text('Centimeters (cm)'),
                    ),
                    ButtonSegment(
                      value: MeasurementUnit.mm,
                      label: Text('Millimeters (mm)'),
                    ),
                  ],
                  selected: {controller.unit},
                  onSelectionChanged: (units) {
                    if (units.isNotEmpty) {
                      controller.setUnit(units.first);
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Sheet Size Card
          _buildCard(
            title: 'Sheet Size Configuration',
            icon: Icons.aspect_ratio,
            child: Row(
              children: [
                Expanded(
                  child: _buildTextField(
                    label: 'Width (${controller.unit.label})',
                    controller: _sheetWidthCtrl,
                    onChanged: (val) => controller.updateSheetWidth(val),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildTextField(
                    label: 'Height (${controller.unit.label})',
                    controller: _sheetHeightCtrl,
                    onChanged: (val) => controller.updateSheetHeight(val),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Rectangle Card
          _buildCard(
            title: 'Rectangle Offset & Size',
            icon: Icons.interests,
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _buildTextField(
                        label: 'Position X (${controller.unit.label})',
                        controller: _rectXCtrl,
                        onChanged: (val) => controller.updateRectX(val),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildTextField(
                        label: 'Position Y (${controller.unit.label})',
                        controller: _rectYCtrl,
                        onChanged: (val) => controller.updateRectY(val),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _buildTextField(
                        label: 'Width (${controller.unit.label})',
                        controller: _rectWidthCtrl,
                        onChanged: (val) => controller.updateRectWidth(val),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildTextField(
                        label: 'Height (${controller.unit.label})',
                        controller: _rectHeightCtrl,
                        onChanged: (val) => controller.updateRectHeight(val),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Printer Card
          _buildCard(
            title: 'Target Printer',
            icon: Icons.print,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (controller.printers.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8.0),
                    child: Text(
                      'No system printers found. Try refreshing.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.orangeAccent,
                      ),
                    ),
                  )
                else
                  DropdownButtonFormField<PrinterDevice>(
                    isExpanded: true,
                    initialValue: controller.selectedPrinter,
                    decoration: const InputDecoration(
                      labelText: 'Select Printer',
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    items: controller.printers.map((p) {
                      return DropdownMenuItem<PrinterDevice>(
                        value: p,
                        child: Text(
                          p.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      );
                    }).toList(),
                    onChanged: controller.isLoading
                        ? null
                        : (p) => controller.setSelectedPrinter(p),
                  ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: controller.isLoading
                      ? null
                      : () => controller.printDocumentWithDialog(),
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('Open System Print Dialog'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed:
                      (controller.isLoading ||
                          controller.selectedPrinter == null)
                      ? null
                      : () => controller.printDocumentDirect(),
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Direct Print (No Dialog)'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: controller.isLoading
                      ? null
                      : () => controller.exportPdfFile(),
                  icon: const Icon(Icons.save_alt),
                  label: const Text('Save as PDF File'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ],
            ),
          ),

          // Warnings and Info messages
          if (controller.errorMessage != null) ...[
            const SizedBox(height: 12),
            _buildAlertBox(
              message: controller.errorMessage!,
              color: Colors.redAccent,
              icon: Icons.error_outline,
            ),
          ],
          if (controller.infoMessage != null) ...[
            const SizedBox(height: 12),
            _buildAlertBox(
              message: controller.infoMessage!,
              color: Colors.greenAccent,
              icon: Icons.check_circle_outline,
            ),
          ],
          if (controller.isLoading) ...[
            const SizedBox(height: 16),
            const Center(child: CircularProgressIndicator()),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewPane(PrintController controller) {
    final theme = Theme.of(context);

    return Container(
      color: theme.colorScheme.surfaceContainerHigh,
      padding: const EdgeInsets.all(24.0),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Interactive Layout Preview',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              Chip(
                label: Text(
                  'Sheet: ${controller.sheetWidth.toStringAsFixed(1)}x${controller.sheetHeight.toStringAsFixed(1)} ${controller.unit.label}',
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: controller.isValid
                ? LayoutBuilder(
                    builder: (context, constraints) {
                      // Visual calculations to fit the custom sheet into the layout limits.
                      final sheetW = controller.sheetWidth;
                      final sheetH = controller.sheetHeight;

                      final scaleX = constraints.maxWidth / sheetW;
                      final scaleY = constraints.maxHeight / sheetH;
                      // Keep 10% padding for aesthetic layout spacing
                      final scale = min(scaleX, scaleY) * 0.85;

                      final visualWidth = sheetW * scale;
                      final visualHeight = sheetH * scale;

                      final rectX = controller.rectX * scale;
                      final rectY = controller.rectY * scale;
                      final rectW = controller.rectWidth * scale;
                      final rectH = controller.rectHeight * scale;

                      return Center(
                        child: Container(
                          width: visualWidth,
                          height: visualHeight,
                          decoration: BoxDecoration(
                            color: Colors.white, // Representing paper
                            borderRadius: BorderRadius.circular(4),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.3),
                                blurRadius: 16,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Stack(
                            children: [
                              // Grid overlay background (simulating guide sheet)
                              Positioned.fill(
                                child: CustomPaint(painter: GridPainter()),
                              ),
                              // Custom shape: Rectangle
                              Positioned(
                                left: rectX,
                                top: rectY,
                                width: rectW,
                                height: rectH,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.blue.withValues(alpha: 0.15),
                                    border: Border.all(
                                      color: Colors.blue.shade700,
                                      width: 2,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Padding(
                                    padding: const EdgeInsets.all(4.0),
                                    child: Text(
                                      '${controller.rectWidth.toStringAsFixed(1)} x ${controller.rectHeight.toStringAsFixed(1)} ${controller.unit.label}',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: Colors.blue.shade900,
                                        fontWeight: FontWeight.bold,
                                        fontSize: min(
                                          12.0,
                                          max(6.0, rectW / 8),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              // Visual helper: coordinates text overlay
                              Positioned(
                                left: max(0.0, rectX - 5),
                                top: max(0.0, rectY - 18),
                                child: Text(
                                  '(${controller.rectX.toStringAsFixed(1)}, ${controller.rectY.toStringAsFixed(1)})',
                                  style: TextStyle(
                                    color: Colors.grey.shade800,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w600,
                                    backgroundColor: Colors.white.withValues(
                                      alpha: 0.7,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  )
                : Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          size: 64,
                          color: Colors.amber,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Invalid Dimensions',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          controller.validationErrorReason,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.grey.shade800, width: 0.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: Colors.blue.shade300),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            const Divider(height: 16, thickness: 0.5),
            child,
          ],
        ),
      ),
    );
  }

  Widget _buildTextField({
    required String label,
    required TextEditingController controller,
    required Function(double) onChanged,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
      ],
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        isDense: true,
      ),
      style: const TextStyle(fontSize: 13),
      onChanged: (text) {
        final val = double.tryParse(text) ?? 0.0;
        onChanged(val);
      },
    );
  }

  Widget _buildAlertBox({
    required String message,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: color, fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

class GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.grey.withValues(alpha: 0.15)
      ..strokeWidth = 0.5;

    // Draw vertical grid lines every 20 pixels
    const step = 20.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    // Draw horizontal grid lines every 20 pixels
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }

    // Outer border of the sheet paper
    final borderPaint = Paint()
      ..color = Colors.grey.shade400
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), borderPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
