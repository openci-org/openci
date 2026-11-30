import 'dart:ui' show Size;

/// Logical viewport sizes from the Chrome DevTools device presets.
enum GoldenViewport {
  phone(Size(390, 844)), // iPhone 12 Pro, portrait
  tablet(Size(768, 1024)), // iPad Mini, portrait
  web(Size(1440, 900)); // Laptop with HiDPI screen, landscape

  const GoldenViewport(this.size);

  final Size size;
}
