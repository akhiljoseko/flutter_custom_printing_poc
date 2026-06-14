import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:print_demo/main.dart';
import 'dart:io';
import 'package:print_demo/android_printing_service.dart';
import 'package:print_demo/print_controller.dart';
import 'package:print_demo/printing_services.dart';
import 'package:print_demo/windows_printing_service.dart';

void main() {
  testWidgets('Printing POC main UI build and load test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<DocumentGenerator>(
            create: (_) => PdfDocumentGenerator(),
          ),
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

    // Verify title is present
    expect(find.text('Flutter Printing: Custom Sheet POC'), findsOneWidget);

    // Verify presence of configuration labels
    expect(find.text('Sheet Size Configuration'), findsOneWidget);
    expect(find.text('Rectangle Offset & Size'), findsOneWidget);

    // Verify print actions are rendered
    expect(find.text('Open System Print Dialog'), findsOneWidget);
    expect(find.text('Save as PDF File'), findsOneWidget);
  });
}
