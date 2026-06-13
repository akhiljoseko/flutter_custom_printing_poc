enum MeasurementUnit {
  cm('cm'),
  mm('mm');

  final String label;
  const MeasurementUnit(this.label);

  /// Converts a value from this unit to PDF points (1/72 inch).
  double toPoints(double value) {
    switch (this) {
      case MeasurementUnit.cm:
        // 1 inch = 2.54 cm = 72 points
        // 1 cm = 72 / 2.54 = 28.3464566929 points
        return value * (72.0 / 2.54);
      case MeasurementUnit.mm:
        // 1 mm = 0.1 cm
        // 1 mm = 72 / 25.4 = 2.83464566929 points
        return value * (72.0 / 25.4);
    }
  }

  /// Converts a value from PDF points (1/72 inch) to this unit.
  double fromPoints(double points) {
    switch (this) {
      case MeasurementUnit.cm:
        return points / (72.0 / 2.54);
      case MeasurementUnit.mm:
        return points / (72.0 / 25.4);
    }
  }
}

class SheetSize {
  final double width;
  final double height;
  final MeasurementUnit unit;

  const SheetSize({
    required this.width,
    required this.height,
    required this.unit,
  })  : assert(width > 0, 'Width must be greater than zero'),
        assert(height > 0, 'Height must be greater than zero');

  double get widthInPoints => unit.toPoints(width);
  double get heightInPoints => unit.toPoints(height);

  SheetSize convertTo(MeasurementUnit targetUnit) {
    if (unit == targetUnit) return this;
    final convertedWidth = targetUnit.fromPoints(widthInPoints);
    final convertedHeight = targetUnit.fromPoints(heightInPoints);
    return SheetSize(
      width: convertedWidth,
      height: convertedHeight,
      unit: targetUnit,
    );
  }

  @override
  String toString() => '${width.toStringAsFixed(2)} x ${height.toStringAsFixed(2)} ${unit.label}';
}

class RectangleBounds {
  final double x;
  final double y;
  final double width;
  final double height;
  final MeasurementUnit unit;

  const RectangleBounds({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.unit,
  })  : assert(width >= 0, 'Width cannot be negative'),
        assert(height >= 0, 'Height cannot be negative');

  double get xInPoints => unit.toPoints(x);
  double get yInPoints => unit.toPoints(y);
  double get widthInPoints => unit.toPoints(width);
  double get heightInPoints => unit.toPoints(height);

  RectangleBounds convertTo(MeasurementUnit targetUnit) {
    if (unit == targetUnit) return this;
    return RectangleBounds(
      x: targetUnit.fromPoints(xInPoints),
      y: targetUnit.fromPoints(yInPoints),
      width: targetUnit.fromPoints(widthInPoints),
      height: targetUnit.fromPoints(heightInPoints),
      unit: targetUnit,
    );
  }

  @override
  String toString() {
    return 'Rect[Pos:(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)}), Size:${width.toStringAsFixed(2)}x${height.toStringAsFixed(2)} ${unit.label}]';
  }
}

class PrinterDevice {
  final String name;
  final String url;
  final bool isDefault;

  const PrinterDevice({
    required this.name,
    required this.url,
    this.isDefault = false,
  });

  @override
  String toString() => '$name${isDefault ? ' (Default)' : ''}';
}
