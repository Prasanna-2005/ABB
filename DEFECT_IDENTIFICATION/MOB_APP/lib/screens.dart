import 'dart:io';
import 'dart:typed_data';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shimmer/shimmer.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:image/image.dart' as img;

import 'pipeline.dart';

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 14 — CROP PREVIEW SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class CropPreviewScreen extends StatefulWidget {
  final String imagePath;
  const CropPreviewScreen({super.key, required this.imagePath});
  @override
  State<CropPreviewScreen> createState() => _CropPreviewScreenState();
}

class EnhancementPreviewScreen extends StatefulWidget {
  final String imagePath;
  const EnhancementPreviewScreen({super.key, required this.imagePath});
  @override
  State<EnhancementPreviewScreen> createState() => _EnhancementPreviewScreenState();
}

class _EnhancementPreviewScreenState extends State<EnhancementPreviewScreen> {
  Uint8List? _originalPng;
  Uint8List? _enhancedPng;
  List<String> _advice = [];
  bool _showEnhanced = true;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final bytes = await File(widget.imagePath).readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) throw Exception('Failed to decode image');
      final enhancedImage = await Future(() => enhanceImage(decoded));
      final enhancedPng = Uint8List.fromList(img.encodePng(enhancedImage));
      final advice = imageQualitySuggestions(decoded);
      if (!mounted) return;
      setState(() {
        _originalPng = bytes;
        _enhancedPng = enhancedPng;
        _advice = advice;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<String> _saveTempPng(Uint8List bytes) async {
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/enhanced_${DateTime.now().millisecondsSinceEpoch}.png';
    await File(path).writeAsBytes(bytes);
    return path;
  }

  Future<void> _continue() async {
    final nextPath = _showEnhanced && _enhancedPng != null
        ? await _saveTempPng(_enhancedPng!)
        : widget.imagePath;
    if (!mounted) return;
    Navigator.pushReplacement(context, PageRouteBuilder(
      pageBuilder: (_, __, ___) => CropPreviewScreen(imagePath: nextPath),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      transitionDuration: 400.ms,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('Enhance Image',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text('Enhancement failed: $_error', style: const TextStyle(color: kFail)))
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Image enhancement preview',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
                      const SizedBox(height: 6),
                      const Text('Review the improved image clarity before cropping.',
                          style: TextStyle(fontSize: 12, color: kTextSecondary)),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => setState(() => _showEnhanced = false),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: !_showEnhanced ? const Color(0xFF3B82F6) : kSurface,
                            foregroundColor: !_showEnhanced ? Colors.white : kTextPrimary,
                            elevation: 0,
                            side: BorderSide(color: !_showEnhanced ? Colors.transparent : kBorder),
                          ),
                          child: const Text('Original'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => setState(() => _showEnhanced = true),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _showEnhanced ? const Color(0xFF3B82F6) : kSurface,
                            foregroundColor: _showEnhanced ? Colors.white : kTextPrimary,
                            elevation: 0,
                            side: BorderSide(color: _showEnhanced ? Colors.transparent : kBorder),
                          ),
                          child: const Text('Enhanced'),
                        ),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: InteractiveViewer(
                      constrained: false,
                      minScale: 0.5,
                      maxScale: 8.0,
                      child: Image.memory(
                        _showEnhanced ? _enhancedPng! : _originalPng!,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                      ),
                    ),
                  ),
                  Container(
                    width: double.infinity,
                    color: kSurface,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Suggested tips',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kTextPrimary)),
                      const SizedBox(height: 8),
                      if (_advice.isEmpty)
                        const Text('No major issues detected. Proceed to crop when ready.',
                            style: TextStyle(color: kTextSecondary))
                      else
                        ..._advice.map((tip) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Text('• ', style: TextStyle(color: kTextSecondary)),
                            Expanded(child: Text(tip, style: const TextStyle(color: kTextSecondary, fontSize: 13))),
                          ]),
                        )),
                      const SizedBox(height: 12),
                      Text('This preview enhances clarity only — it does not alter defect content.',
                          style: const TextStyle(fontSize: 11, color: kTextSecondary)),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _continue,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF3B82F6),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            elevation: 0,
                          ),
                          child: Text(_showEnhanced ? 'Continue with enhanced image' : 'Continue with original image',
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ]),
                  ),
                ]),
    );
  }
}

class _CropPreviewScreenState extends State<CropPreviewScreen> {
  GridDetectionResult? _detection;
  bool _loading = true;
  String? _error;
  bool _manualMode = false;

  int _imgW = 1, _imgH = 1;

  // Eight points of the crop boundary, normalised 0-1 in image-pixel space.
  // Indices 0..3: TL, TR, BR, BL (Corners). Indices 4..7: TopMid, RightMid, BottomMid, LeftMid.
  List<Offset> _points = [
    const Offset(0.05, 0.05), const Offset(0.95, 0.05),
    const Offset(0.95, 0.95), const Offset(0.05, 0.95),
    const Offset(0.50, 0.05), const Offset(0.95, 0.50),
    const Offset(0.50, 0.95), const Offset(0.05, 0.50),
  ];

  @override
  void initState() { super.initState(); _detectGrid(); }

  Future<void> _detectGrid() async {
    setState(() { _loading = true; _error = null; _manualMode = false; });
    try {
      final r = await runGridDetection(widget.imagePath);
      if (!mounted) return;
      setState(() {
        _detection = r;
        _imgW = r.imageWidth; _imgH = r.imageHeight;
        final l = r.bbox[0] / _imgW, t = r.bbox[1] / _imgH;
        final ri = r.bbox[2] / _imgW, b = r.bbox[3] / _imgH;
        final xm = (l + ri) / 2, ym = (t + b) / 2;
        _points = [
          Offset(l, t), Offset(ri, t), Offset(ri, b), Offset(l, b),
          Offset(xm, t), Offset(ri, ym), Offset(xm, b), Offset(l, ym),
        ];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  // Bounding box of all 8 points → used as crop bbox for pipeline
  List<int> _bbox() {
    final xs = _points.map((p) => p.dx).toList();
    final ys = _points.map((p) => p.dy).toList();
    return [
      (xs.reduce(min) * _imgW).round(),
      (ys.reduce(min) * _imgH).round(),
      (xs.reduce(max) * _imgW).round(),
      (ys.reduce(max) * _imgH).round(),
    ];
  }

  void _confirm() => Navigator.push(context, PageRouteBuilder(
    pageBuilder: (_, __, ___) =>
        NormalizationPreviewScreen(imagePath: widget.imagePath, points: _points),
    transitionsBuilder: (_, a, __, child) =>
        FadeTransition(opacity: a, child: child),
    transitionDuration: 400.ms,
  ));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('Crop Grid',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: [
          if (!_loading && _error == null)
            TextButton(
              onPressed: () => setState(() {
                _manualMode = !_manualMode;
                if (_manualMode && _detection != null) {
                  final l = _detection!.bbox[0] / _imgW;
                  final t = _detection!.bbox[1] / _imgH;
                  final r = _detection!.bbox[2] / _imgW;
                  final b = _detection!.bbox[3] / _imgH;
                  final xm = (l + r) / 2, ym = (t + b) / 2;
                  _points = [
                    Offset(l, t), Offset(r, t), Offset(r, b), Offset(l, b),
                    Offset(xm, t), Offset(r, ym), Offset(xm, b), Offset(l, ym),
                  ];
                }
              }),
              child: Text(_manualMode ? 'Auto' : 'Manual',
                  style: const TextStyle(color: Color(0xFF22C55E),
                      fontWeight: FontWeight.w600)),
            ),
        ],
      ),
      body: _loading
          ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Shimmer.fromColors(baseColor: kBorder, highlightColor: kTextSecondary,
                child: Container(width: 200, height: 100,
                  decoration: BoxDecoration(color: kSurface,
                      borderRadius: BorderRadius.circular(12)))),
              const SizedBox(height: 20),
              const Text('Detecting nozzle grid...',
                  style: TextStyle(color: kTextSecondary)),
            ]))
          : _error != null
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.error_outline, color: kFail, size: 48),
                  const SizedBox(height: 16),
                  Text('Error: $_error',
                      style: const TextStyle(color: kTextSecondary),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  ElevatedButton(onPressed: _detectGrid, child: const Text('Retry')),
                ]))
              : Column(children: [
                  // Image area — constrained above buttons so handles
                  // are never hidden behind the button bar.
                  // Horizontal padding keeps edge handles away from
                  // the system back-swipe gesture zone.
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _manualMode
                          ? _DocScannerCropWidget(
                              imagePath: widget.imagePath,
                              imgW: _imgW, imgH: _imgH,
                              points: _points,
                              onUpdate: (pts) => setState(() => _points = pts),
                            )
                          : Image.memory(_detection!.previewPng,
                              fit: BoxFit.contain),
                    ),
                  ),
                  // Bottom buttons — sits below the image, never overlapping
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Row(children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _detectGrid,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Re-detect'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white38),
                              backgroundColor: Colors.black54,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(flex: 2,
                          child: ElevatedButton.icon(
                            onPressed: _confirm,
                            icon: const Icon(Icons.check_rounded, size: 20),
                            label: const Text('Confirm & Analyze'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF3B82F6),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                              elevation: 0,
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ]),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// DOC-SCANNER CROP WIDGET
//
// Renders the camera image full-screen (like a doc scanner app).
// Four corner handles define a quadrilateral crop area.
// Dark overlay masks everything outside the quad.
// Each corner moves independently — no aspect constraint whatsoever.
// ══════════════════════════════════════════════════════════════════════════════

class _DocScannerCropWidget extends StatefulWidget {
  final String imagePath;
  final int imgW, imgH;
  final List<Offset> points;
  final void Function(List<Offset> pts) onUpdate;
  const _DocScannerCropWidget({
    required this.imagePath,
    required this.imgW, required this.imgH,
    required this.points,
    required this.onUpdate,
  });
  @override
  State<_DocScannerCropWidget> createState() => _DocScannerCropWidgetState();
}

class _DocScannerCropWidgetState extends State<_DocScannerCropWidget> {
  late List<Offset> _points;
  static const double _hs = 28.0;       // visual handle diameter
  static const double _hitArea = 48.0;  // touch hit-test area (bigger = easier to grab)

  // ── Magnifier state ────────────────────────────────────────────────────────
  int? _activeCorner;                        // 0..7, null=idle
  Offset _activeScreenPos = Offset.zero;     // current finger position in screen px
  static const double _magDiameter = 130.0;
  static const double _magZoom     = 2.5;
  static const double _magOffsetY  = 90.0;  // loupe centre above finger

  @override
  void initState() {
    super.initState();
    _points = List.from(widget.points);
  }

  void _notify() => widget.onUpdate(_points);

  /// BoxFit.contain rect for the image inside container W×H
  Rect _imageRect(double W, double H) {
    final ia = widget.imgW / widget.imgH;
    final ba = W / H;
    double iw, ih;
    if (ia > ba) { iw = W; ih = W / ia; }
    else          { ih = H; iw = H * ia; }
    return Rect.fromLTWH((W - iw) / 2, (H - ih) / 2, iw, ih);
  }

  Offset _toScreen(Offset n, Rect ir) =>
      Offset(ir.left + n.dx * ir.width, ir.top + n.dy * ir.height);

  Offset _toNorm(Offset s, Rect ir) => Offset(
    ((s.dx - ir.left) / ir.width).clamp(0.01, 0.99),
    ((s.dy - ir.top)  / ir.height).clamp(0.01, 0.99),
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, c) {
      final W = c.maxWidth, H = c.maxHeight;
      final ir = _imageRect(W, H);

      final sp = _points.map((p) => _toScreen(p, ir)).toList();

      return Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: Image.file(File(widget.imagePath), fit: BoxFit.contain)),
        Positioned.fill(child: CustomPaint(painter: _QuadOverlayPainter(sp))),
        Positioned.fill(child: CustomPaint(painter: _QuadBorderPainter(sp))),

        for (int i = 0; i < 8; i++) _corner(i, sp[i], ir),

        if (_activeCorner != null)
          _buildMagnifier(ir, W, H),
      ]);
    });
  }

  Widget _corner(int index, Offset pos, Rect ir) {
    final active = _activeCorner == index;
    return Positioned(
      left: pos.dx - _hitArea / 2,
      top:  pos.dy - _hitArea / 2,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => setState(() {
          _activeCorner    = index;
          _activeScreenPos = pos;
        }),
        onPanUpdate: (d) {
          final newScreen = _activeScreenPos + d.delta;
          setState(() {
            _activeScreenPos = newScreen;
            _points[index] = _toNorm(newScreen, ir);
          });
          _notify();
        },
        onPanEnd:    (_) => setState(() => _activeCorner = null),
        onPanCancel: ()  => setState(() => _activeCorner = null),
        child: SizedBox(
          width: _hitArea, height: _hitArea,
          child: Center(
            child: Container(
              width: _hs, height: _hs,
              decoration: BoxDecoration(
                color: active
                    ? const Color(0xFF22C55E).withValues(alpha: 0.3)
                    : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0xFF22C55E),
                  width: active ? 3.5 : 3,
                ),
                boxShadow: [BoxShadow(
                  color: active
                      ? const Color(0xFF22C55E).withValues(alpha: 0.5)
                      : Colors.black.withValues(alpha: 0.5),
                  blurRadius: active ? 14 : 8,
                  offset: const Offset(0, 2),
                )],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Magnifier loupe centred above (or below) the active finger position.
  ///
  /// The fix: the Transform that zooms the image must be decomposed correctly.
  /// We want the pixel under the finger to appear at the centre of the loupe.
  ///
  /// The image child is sized to ir.width × ir.height (via OverflowBox).
  /// Inside that space the finger is at (fingerX, fingerY) where:
  ///   fingerX = _activeScreenPos.dx - ir.left
  ///   fingerY = _activeScreenPos.dy - ir.top
  ///
  /// To centre that point in the loupe at zoom Z:
  ///   1. Scale around origin:  point moves to (fingerX*Z, fingerY*Z)
  ///   2. Translate so that scaled point hits loupe centre (R/2, R/2):
  ///      tx = R/2 - fingerX*Z
  ///      ty = R/2 - fingerY*Z
  ///
  /// Matrix4 in Flutter applies translate THEN scale (column-major), so we
  /// must write it as a combined matrix rather than chaining ..translate..scale,
  /// which would apply scale THEN translate in the wrong coordinate space.
  Widget _buildMagnifier(Rect ir, double W, double H) {
    const R = _magDiameter;
    const Z = _magZoom;

    // Finger position relative to the image's top-left corner
    final fingerX = _activeScreenPos.dx - ir.left;
    final fingerY = _activeScreenPos.dy - ir.top;

    // Loupe position: above finger, flip below if too close to top
    double magX = _activeScreenPos.dx - R / 2;
    double magY = _activeScreenPos.dy - _magOffsetY - R;
    if (magY < 4) magY = _activeScreenPos.dy + _magOffsetY;
    magX = magX.clamp(4, W - R - 4);
    magY = magY.clamp(4, H - R - 4);

    return Positioned(
      left: magX,
      top:  magY,
      child: IgnorePointer(
        child: Container(
          width: R, height: R,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFF22C55E), width: 2.5),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.6),
                  blurRadius: 16, spreadRadius: 2),
              BoxShadow(color: const Color(0xFF22C55E).withValues(alpha: 0.25),
                  blurRadius: 20, spreadRadius: 1),
            ],
          ),
          child: ClipOval(
            child: Stack(children: [
              // ── Zoomed image region ──────────────────────────────────────
              // Correct transform: scale around the finger point so that
              // finger maps to loupe centre (R/2, R/2).
              Transform(
                transform: Matrix4.identity()
                  ..translate(R / 2 - fingerX * Z, R / 2 - fingerY * Z)
                  ..scale(Z),
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth:  ir.width,  maxWidth:  ir.width,
                  minHeight: ir.height, maxHeight: ir.height,
                  child: Image.file(
                    File(widget.imagePath),
                    width:  ir.width,
                    height: ir.height,
                    fit: BoxFit.fill,           // exact size — no re-fitting
                    filterQuality: FilterQuality.high,
                  ),
                ),
              ),
              // ── Crosshair ────────────────────────────────────────────────
              CustomPaint(
                size: Size(R, R),
                painter: _CrosshairPainter(),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Crosshair drawn at centre of magnifier loupe
class _CrosshairPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2, cy = size.height / 2;
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.7)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(cx - 14, cy), Offset(cx - 4, cy), line);
    canvas.drawLine(Offset(cx + 4,  cy), Offset(cx + 14, cy), line);
    canvas.drawLine(Offset(cx, cy - 14), Offset(cx, cy - 4), line);
    canvas.drawLine(Offset(cx, cy + 4),  Offset(cx, cy + 14), line);
    canvas.drawCircle(Offset(cx, cy), 2.0,
        Paint()..color = const Color(0xFF22C55E));
  }
  @override
  bool shouldRepaint(covariant CustomPainter _) => false;
}

/// Fills outside the quadrilateral with semi-transparent black
class _QuadOverlayPainter extends CustomPainter {
  final List<Offset> points;
  const _QuadOverlayPainter(this.points);
  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 4) return;
    final path = Path()..moveTo(points[0].dx, points[0].dy);
    final order = [0, 4, 1, 5, 2, 6, 3, 7];
    for (final i in order.skip(1)) path.lineTo(points[i].dx, points[i].dy);
    path.close();

    final full = Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final outside = Path.combine(PathOperation.difference, full, path);
    canvas.drawPath(outside,
        Paint()..color = Colors.black.withValues(alpha: 0.62));
  }
  @override
  bool shouldRepaint(covariant _QuadOverlayPainter o) => true;
}

/// Green border lines + subtle rule-of-thirds inside the quad
class _QuadBorderPainter extends CustomPainter {
  final List<Offset> points;
  const _QuadBorderPainter(this.points);
  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 4) return;
    final border = Paint()
      ..color = const Color(0xFF22C55E)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    final path = Path()..moveTo(points[0].dx, points[0].dy);
    final order = [0, 4, 1, 5, 2, 6, 3, 7];
    for (final i in order.skip(1)) path.lineTo(points[i].dx, points[i].dy);
    path.close();
    canvas.drawPath(path, border);

    // Rule-of-thirds lines inside quad (interpolated from corners)
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.18)
      ..strokeWidth = 0.8;
    final tl = points[0], tr = points[1], br = points[2], bl = points[3];
    for (final t in [1/3, 2/3]) {
      final lEdge = Offset.lerp(tl, bl, t)!;
      final rEdge = Offset.lerp(tr, br, t)!;
      final tEdge = Offset.lerp(tl, tr, t)!;
      final bEdge = Offset.lerp(bl, br, t)!;
      canvas.drawLine(lEdge, rEdge, gridPaint);
      canvas.drawLine(tEdge, bEdge, gridPaint);
    }
  }
  @override
  bool shouldRepaint(covariant _QuadBorderPainter o) => true;
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 15 — NORMALISATION PREVIEW SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class NormalizationPreviewScreen extends StatefulWidget {
  final String imagePath;
  final List<Offset> points;
  const NormalizationPreviewScreen(
      {super.key, required this.imagePath, required this.points});
  @override
  State<NormalizationPreviewScreen> createState() =>
      _NormalizationPreviewScreenState();
}

class _NormalizationPreviewScreenState
    extends State<NormalizationPreviewScreen> {
  Uint8List? _preview;
  String? _error;

  @override
  void initState() { super.initState(); _generate(); }

  Future<void> _generate() async {
    try {
      final p = await runCroppedPreview(widget.imagePath, widget.points);
      if (!mounted) return;
      setState(() => _preview = p);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Verify Crop',
          style: TextStyle(fontSize: 16))),
      body: _error != null
          ? Center(child: Text(_error!, style: const TextStyle(color: kFail)))
          : _preview == null
              ? const Center(child: CircularProgressIndicator())
              : Column(children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Cropped grid region — verify your crop looks correct '
                      'before analysis.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: kTextSecondary, fontSize: 13),
                    ),
                  ),
                  Expanded(child: Center(child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: InteractiveViewer(
                        child: Image.memory(_preview!, fit: BoxFit.contain)),
                  ))),
                  SafeArea(child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Row(children: [
                      Expanded(child: OutlinedButton.icon(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back_rounded),
                        label: const Text('Adjust Crop'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          side: const BorderSide(color: kBorder),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12))),
                      )),
                      const SizedBox(width: 16),
                      Expanded(child: ElevatedButton.icon(
                        onPressed: () => Navigator.pushReplacement(context,
                          MaterialPageRoute(builder: (_) => ProcessingScreen(
                              imagePath: widget.imagePath, points: widget.points))),
                        icon: const Icon(Icons.check_circle_rounded),
                        label: const Text('Analyze Image',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF3B82F6),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12))),
                      )),
                    ]),
                  )),
                ]),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 16 — PROCESSING SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class ProcessingScreen extends StatefulWidget {
  final String imagePath;
  final List<Offset> points;
  const ProcessingScreen({super.key, required this.imagePath, required this.points});
  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  String _status = 'Initializing...';

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(seconds: 2))
      ..repeat();
    _run();
  }

  Future<void> _run() async {
    try {
      setState(() { _status = 'Loading analysis engine…'; });
      await getSession();
      if (!mounted) return;
      setState(() => _status = 'Preparing image…');
      await Future.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;
      setState(() { _status = 'Analyzing printhead…'; });
      final result = await runInferencePipeline(widget.imagePath, widget.points);
      if (!mounted) return;
      if (result.error != null) { _showError(result.error!); return; }
      Navigator.pushReplacement(context, PageRouteBuilder(
        pageBuilder: (_, __, ___) => ResultsScreen(
          defects: result.defects,
          imagePath: widget.imagePath,
          modelInputPng: result.modelInputPng,
        ),
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
        transitionDuration: 400.ms,
      ));
    } catch (e) {
      if (!mounted) return;
      _showError(e.toString());
    }
  }

  void _showError(String msg) => showDialog(
    context: context,
    builder: (_) => AlertDialog(
      backgroundColor: kSurface,
      title: const Text('Error', style: TextStyle(color: kFail)),
      content: Text(msg, style: const TextStyle(color: kTextSecondary)),
      actions: [TextButton(
          onPressed: () { Navigator.pop(context); Navigator.pop(context); },
          child: const Text('OK'))],
    ),
  );

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: SafeArea(child: Column(
      mainAxisAlignment: MainAxisAlignment.center, children: [
      const Spacer(flex: 2),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 40),
        child: AspectRatio(aspectRatio: 16/5, child: Stack(children: [
          ClipRRect(borderRadius: BorderRadius.circular(12),
            child: Shimmer.fromColors(baseColor: kSurface, highlightColor: kBorder,
              child: Container(decoration: BoxDecoration(color: kSurface,
                  borderRadius: BorderRadius.circular(12))))),
          ClipRRect(borderRadius: BorderRadius.circular(12),
            child: CustomPaint(size: Size.infinite,
                painter: _GridPatternPainter())),
          AnimatedBuilder(animation: _ctrl, builder: (_, __) =>
            Positioned(left: 0, right: 0,
              top: _ctrl.value *
                  (MediaQuery.of(context).size.width - 80) / (16/5),
              child: Container(height: 3, decoration: BoxDecoration(
                gradient: LinearGradient(colors: [
                  const Color(0xFF3B82F6).withValues(alpha: 0),
                  const Color(0xFF3B82F6),
                  const Color(0xFF3B82F6).withValues(alpha: 0),
                ]),
                boxShadow: [BoxShadow(
                    color: const Color(0xFF3B82F6).withValues(alpha: 0.5),
                    blurRadius: 12, spreadRadius: 2)])))),
          Container(decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kBorder, width: 1.5))),
        ]))).animate().fadeIn(duration: 600.ms),
      const SizedBox(height: 40),
      Text(_status, style: const TextStyle(fontSize: 15,
          color: kTextPrimary, fontWeight: FontWeight.w500))
          .animate().fadeIn(duration: 300.ms),
      const SizedBox(height: 12),
      const Text('This may take a moment...',
          style: TextStyle(fontSize: 12, color: kTextSecondary)),
      const Spacer(flex: 3),
    ])));
  }
}

class _GridPatternPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = kBorder.withValues(alpha: 0.3)
      ..strokeWidth = 0.5;
    const s = 12.0;
    for (double x = 0; x < size.width; x += s)
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    for (double y = 0; y < size.height; y += s)
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
  }
  @override
  bool shouldRepaint(covariant CustomPainter _) => false;
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 17 — YOLO OVERLAY SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class YoloOverlayScreen extends StatefulWidget {
  final Uint8List modelInputPng;
  final List<NozzleDefect> defects;
  final double confidenceThreshold;
  const YoloOverlayScreen(
      {super.key, required this.modelInputPng, required this.defects,
       this.confidenceThreshold = 0.45});
  @override
  State<YoloOverlayScreen> createState() => _YoloOverlayScreenState();
}

class _YoloOverlayScreenState extends State<YoloOverlayScreen> {
  Uint8List? _overlayLabeledPng;
  Uint8List? _overlayBoxesOnlyPng;
  bool _showLabels = true;
  bool _loading = true;

  Uint8List? get _currentOverlayPng =>
      _showLabels ? _overlayLabeledPng : _overlayBoxesOnlyPng;

  @override
  void initState() { super.initState(); _build(); }

  Future<void> _build() async {
    final decoded = img.decodeImage(widget.modelInputPng);
    if (decoded == null) { setState(() => _loading = false); return; }
    
    // Filter defects by threshold
    final filtered = widget.defects
        .where((d) => d.confidence >= widget.confidenceThreshold)
        .toList();
    
    final labeled = await Future(() => renderYoloOverlay(
        decoded, filtered, showLabels: true));
    final boxesOnly = await Future(() => renderYoloOverlay(
        decoded, filtered, showLabels: false));
    if (!mounted) return;
    setState(() {
      _overlayLabeledPng = labeled;
      _overlayBoxesOnlyPng = boxesOnly;
      _loading = false;
    });
  }

  Future<void> _shareOverlay() async {
    final overlay = _currentOverlayPng;
    if (overlay == null) return;
    final filtered = widget.defects
        .where((d) => d.confidence >= widget.confidenceThreshold)
        .toList();
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/overlay_${DateTime.now().millisecondsSinceEpoch}.png');
      await f.writeAsBytes(overlay);
      await SharePlus.instance.share(ShareParams(
          files: [XFile(f.path)],
          text: 'Detection overlay — ${filtered.length} defects'));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Share failed: $e'), backgroundColor: kFail));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('Detection Overlay',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
        actions: [
          if (_currentOverlayPng != null)
            IconButton(
              icon: const Icon(Icons.share_rounded),
              tooltip: 'Share image',
              onPressed: _shareOverlay,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _currentOverlayPng == null
              ? const Center(child: Text('Render failed',
                  style: TextStyle(color: kFail)))
              : Column(children: [
                  Padding(padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 10),
                    child: Row(children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => setState(() => _showLabels = true),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _showLabels
                                ? const Color(0xFF3B82F6)
                                : kSurface,
                            foregroundColor: _showLabels
                                ? Colors.white : kTextPrimary,
                            elevation: 0,
                            side: BorderSide(
                                color: _showLabels ? Colors.transparent : kBorder),
                          ),
                          child: const Text('Full overlay'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => setState(() => _showLabels = false),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: !_showLabels
                                ? const Color(0xFF3B82F6)
                                : kSurface,
                            foregroundColor: !_showLabels
                                ? Colors.white : kTextPrimary,
                            elevation: 0,
                            side: BorderSide(
                                color: !_showLabels ? Colors.transparent : kBorder),
                          ),
                          child: const Text('Boxes only'),
                        ),
                      ),
                    ])),
                  Expanded(child: InteractiveViewer(
                    constrained: false,
                    minScale: 0.3, maxScale: 8.0,
                    child: Image.memory(_currentOverlayPng!,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high),
                  )),
                  Container(
                    color: kSurface,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${widget.defects.length} detection'
                          '${widget.defects.length==1?'':'s'}'
                          '  ·  pinch to zoom',
                          style: const TextStyle(fontSize: 11,
                              color: kTextSecondary, fontFamily: 'monospace'),
                        ),
                        const SizedBox(height: 8),
                        Wrap(spacing: 12, runSpacing: 4,
                          children: classNames.map((name) {
                            final cnt = widget.defects
                                .where((d) => d.defectType == name).length;
                            return Row(mainAxisSize: MainAxisSize.min, children: [
                              Container(width: 12, height: 12,
                                decoration: BoxDecoration(
                                    color: defectColors[name],
                                    borderRadius: BorderRadius.circular(2))),
                              const SizedBox(width: 4),
                              Text('${name.replaceAll('_',' ')} ($cnt)',
                                style: TextStyle(fontSize: 11,
                                  fontFamily: 'monospace',
                                  color: cnt > 0
                                      ? defectColors[name] : kTextSecondary)),
                            ]);
                          }).toList()),
                      ],
                    ),
                  ),
                ]),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 18 — RESULTS SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class ResultsScreen extends StatefulWidget {
  final List<NozzleDefect> defects;
  final String imagePath;
  final Uint8List? modelInputPng;
  const ResultsScreen({super.key, required this.defects,
      required this.imagePath, this.modelInputPng});
  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tab;
  String _filter = 'All';
  double _confidenceThreshold = 0.45;
  final _time = DateTime.now();

  // Defects filtered by threshold only
  List<NozzleDefect> get _thresholdFiltered =>
      widget.defects.where((d) => d.confidence >= _confidenceThreshold).toList();

  Map<String, int> get _counts {
    final m = <String, int>{};
    for (final n in classNames) m[n] = 0;
    for (final d in _thresholdFiltered)
      m[d.defectType] = (m[d.defectType] ?? 0) + 1;
    return m;
  }

  List<NozzleDefect> get _filtered => _filter == 'All'
      ? _thresholdFiltered
      : _thresholdFiltered.where((d) => d.defectType == _filter).toList();

  Map<String, NozzleDefect> get _defMap {
    final m = <String, NozzleDefect>{};
    for (final d in _thresholdFiltered) m['${d.row}_${d.col}'] = d;
    return m;
  }

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
  }
  @override
  void dispose() { _tab.dispose(); super.dispose(); }

  Future<void> _promptExportName(String defaultName, Future<void> Function(String) onExport) async {
    final ctrl = TextEditingController(text: defaultName);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('Export Name', style: TextStyle(color: kTextPrimary)),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: kTextPrimary),
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: kBorder), borderRadius: BorderRadius.circular(8)),
            focusedBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFF3B82F6)), borderRadius: BorderRadius.circular(8)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: kTextSecondary))),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF3B82F6), foregroundColor: Colors.white),
              child: const Text('Export')),
        ],
      ),
    );
    if (confirmed == true && ctrl.text.isNotEmpty) {
      await onExport(ctrl.text);
    }
  }

  // ── Export CSV only ────────────────────────────────────────────────────────
  Future<void> _exportCsv(String filename) async {
    try {
      final buf = StringBuffer();
      buf.writeln('Nozzle Number,Defect Name,Confidence');
      for (final d in _thresholdFiltered) {
        buf.writeln('${d.nozzleId},${d.defectType.replaceAll('_', ' ')},${(d.confidence * 100).toStringAsFixed(1)}%');
      }
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/$filename.csv');
      await f.writeAsString(buf.toString());
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: 'Nozzle inspection CSV report'));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e'), backgroundColor: kFail));
    }
  }

  // ── Share YOLO overlay image only ─────────────────────────────────────────
  Future<void> _shareYolo(String filename) async {
    if (widget.modelInputPng == null) return;
    try {
      final decoded = img.decodeImage(widget.modelInputPng!);
      if (decoded == null) return;
      
      // Filter defects by threshold
      final filtered = _thresholdFiltered;
      
      final overlay = renderYoloOverlay(decoded, filtered);
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/$filename.png');
      await f.writeAsBytes(overlay);
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: 'Detection overlay'));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Share failed: $e'), backgroundColor: kFail));
    }
  }

  void _detail(NozzleDefect d) {
    showModalBottomSheet(
      context: context,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 40, height: 4,
            decoration: BoxDecoration(color: kBorder,
                borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 20),
          Text('Nozzle #${d.nozzleId}',
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold,
                fontFamily: 'monospace', color: kTextPrimary)),
          const SizedBox(height: 12),
          // Defect type badge — no severity
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: defectColors[d.defectType]!.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: defectColors[d.defectType]!.withValues(alpha: 0.3))),
            child: Text(d.defectType.replaceAll('_', ' ').toUpperCase(),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                  fontFamily: 'monospace',
                  color: defectColors[d.defectType]))),
          const SizedBox(height: 20),
          const Text('Confidence',
              style: TextStyle(fontSize: 12, color: kTextSecondary)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: d.confidence, minHeight: 10,
                backgroundColor: kBorder,
                valueColor: AlwaysStoppedAnimation(
                    defectColors[d.defectType]!)))),
            const SizedBox(width: 12),
            Text('${(d.confidence * 100).toStringAsFixed(1)}%',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold,
                  fontFamily: 'monospace', color: kTextPrimary)),
          ]),
          const SizedBox(height: 20),
          Row(children: [
            _InfoChip(label: 'Row',    value: '${d.row}'),
            const SizedBox(width: 12),
            _InfoChip(label: 'Column', value: '${d.col}'),
            const SizedBox(width: 12),
            _InfoChip(label: 'ID',     value: '${d.nozzleId}'),
          ]),
          const SizedBox(height: 16),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fail = widget.defects.isNotEmpty;
    final ts = '${_time.year}-${_time.month.toString().padLeft(2,'0')}-'
        '${_time.day.toString().padLeft(2,'0')} '
        '${_time.hour.toString().padLeft(2,'0')}:'
        '${_time.minute.toString().padLeft(2,'0')}:'
        '${_time.second.toString().padLeft(2,'0')}';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Inspection Results',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
        leading: IconButton(
          icon: const Icon(Icons.home_rounded),
          onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst)),
        actions: [
          IconButton(
            icon: const Icon(Icons.table_chart_rounded),
            tooltip: 'Export CSV',
            onPressed: () => _promptExportName(
              'nozzle_report_${_time.millisecondsSinceEpoch}',
              _exportCsv,
            ),
          ),
          if (widget.modelInputPng != null)
            IconButton(
              icon: const Icon(Icons.image_rounded),
              tooltip: 'Export Overlay Image',
              onPressed: () => _promptExportName(
                'overlay_${_time.millisecondsSinceEpoch}',
                _shareYolo,
              ),
            ),
        ],
        bottom: TabBar(
          controller: _tab,
          indicatorColor: const Color(0xFF3B82F6),
          labelColor: kTextPrimary,
          unselectedLabelColor: kTextSecondary,
          tabs: const [
            Tab(text: 'Grid', icon: Icon(Icons.grid_on_rounded, size: 18)),
            Tab(text: 'List', icon: Icon(Icons.list_alt_rounded, size: 18)),
            Tab(text: 'Overlay', icon: Icon(Icons.blur_on_rounded,  size: 18)),
          ],
        ),
      ),
      body: Column(children: [
        // ── Summary card ──
        Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: kSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kBorder)),
          child: Column(children: [
            Row(children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${_thresholdFiltered.length}',
                  style: const TextStyle(fontSize: 36,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace', color: kTextPrimary)),
                const Text('Defects Found',
                    style: TextStyle(fontSize: 11, color: kTextSecondary)),
              ]),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: (_thresholdFiltered.isNotEmpty ? kFail : kPass).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: (_thresholdFiltered.isNotEmpty ? kFail : kPass).withValues(alpha: 0.3))),
                child: Text(_thresholdFiltered.isNotEmpty ? 'FAIL' : 'PASS',
                  style: TextStyle(fontSize: 18,
                      fontWeight: FontWeight.w900,
                      fontFamily: 'monospace',
                      color: _thresholdFiltered.isNotEmpty ? kFail : kPass))),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6,
              children: classNames.map((n) {
                final c = _counts[n] ?? 0;
                return Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: defectColors[n]!
                        .withValues(alpha: c > 0 ? 0.15 : 0.05),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: defectColors[n]!
                        .withValues(alpha: c > 0 ? 0.3 : 0.1))),
                  child: Text('${n.replaceAll('_', ' ')}  $c',
                    style: TextStyle(fontSize: 11,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                      color: defectColors[n]!
                          .withValues(alpha: c > 0 ? 1 : 0.4))));
              }).toList()),
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight,
              child: Text(ts, style: const TextStyle(
                  fontSize: 10, fontFamily: 'monospace',
                  color: kTextSecondary))),
          ]),
        ).animate().fadeIn(duration: 400.ms),
        // ── Confidence threshold slider ──
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: kSurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: kBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Confidence Threshold',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: kTextPrimary,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B82F6).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: const Color(0xFF3B82F6).withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      '${(_confidenceThreshold * 100).toStringAsFixed(0)}%',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                        color: Color(0xFF3B82F6),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${widget.defects.length} total → ${_thresholdFiltered.length} shown',
                style: const TextStyle(
                  fontSize: 11,
                  color: kTextSecondary,
                ),
              ),
              SliderTheme(
                data: SliderThemeData(
                  trackHeight: 4.0,
                  activeTrackColor: const Color(0xFF3B82F6),
                  inactiveTrackColor: kBorder,
                  thumbColor: const Color(0xFF3B82F6),
                  overlayColor: const Color(0xFF3B82F6).withValues(alpha: 0.3),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 10.0,
                    elevation: 4.0,
                  ),
                ),
                child: Slider(
                  value: _confidenceThreshold,
                  min: 0.0,
                  max: 0.99,
                  divisions: 99,
                  onChanged: (v) => setState(() => _confidenceThreshold = v),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: TabBarView(controller: _tab, children: [
          _gridView(),
          _listView(),
          _yoloTab(),
        ])),
      ]),
    );
  }

  Widget _gridView() {
    final dm = _defMap;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const SizedBox(width: 28),
            for (int c = 1; c <= cols; c++)
              SizedBox(width: 7, child: c % 10 == 0
                  ? Text('$c', style: const TextStyle(fontSize: 6,
                      fontFamily: 'monospace', color: kTextSecondary))
                  : null),
          ]),
          const SizedBox(height: 2),
          for (int r = 0; r < rows; r++)
            Row(children: [
              SizedBox(width: 26, child: Text('$r',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 7,
                    fontFamily: 'monospace', color: kTextSecondary))),
              const SizedBox(width: 2),
              for (int c = 1; c <= cols; c++)
                _NozzleCell(defect: dm['${r}_$c'],
                  onTap: dm['${r}_$c'] != null
                      ? () => _detail(dm['${r}_$c']!) : null),
            ]),
        ]),
      ),
    );
  }

  Widget _listView() {
    final filtered = _filtered;
    return Column(children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          _FilterChip(label: 'All', count: widget.defects.length,
            selected: _filter == 'All',
            color: const Color(0xFF3B82F6),
            onTap: () => setState(() => _filter = 'All')),
          ...classNames.map((n) => _FilterChip(
            label: n.replaceAll('_', ' '), count: _counts[n] ?? 0,
            selected: _filter == n, color: defectColors[n]!,
            onTap: () => setState(() => _filter = n))),
        ]),
      ),
      Expanded(child: filtered.isEmpty
          ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.check_circle_outline_rounded,
                  color: kPass.withValues(alpha: 0.5), size: 48),
              const SizedBox(height: 12),
              const Text('No defects found',
                  style: TextStyle(color: kTextSecondary)),
            ]))
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: filtered.length,
              itemBuilder: (_, i) => _DefectListTile(
                defect: filtered[i], onTap: () => _detail(filtered[i]),
              ).animate().fadeIn(
                  delay: Duration(milliseconds: i * 30),
                  duration: 300.ms))),
    ]);
  }

  Widget _yoloTab() {
    if (widget.modelInputPng == null)
      return const Center(child: Text('No overlay available',
          style: TextStyle(color: kTextSecondary)));
    return Column(children: [
      const Padding(padding: EdgeInsets.all(12),
        child: Text('Tap to open full detection overlay on the original image.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: kTextSecondary))),
      Expanded(child: GestureDetector(
        onTap: () => Navigator.push(context, MaterialPageRoute(
          builder: (_) => YoloOverlayScreen(
              modelInputPng: widget.modelInputPng!,
              defects: widget.defects,
              confidenceThreshold: _confidenceThreshold))),
        child: InteractiveViewer(
          child: Image.memory(widget.modelInputPng!, fit: BoxFit.contain)))),
      Padding(padding: const EdgeInsets.all(16),
        child: SizedBox(width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(
              builder: (_) => YoloOverlayScreen(
                  modelInputPng: widget.modelInputPng!,
                  defects: widget.defects,
                  confidenceThreshold: _confidenceThreshold))),
            icon: const Icon(Icons.open_in_full_rounded),
            label: const Text('Open Full Overlay',
                style: TextStyle(fontWeight: FontWeight.w600)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF3B82F6),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              elevation: 0)))),
    ]);
  }
}

// ── Small reusable widgets ────────────────────────────────────────────────────

class _InfoChip extends StatelessWidget {
  final String label, value;
  const _InfoChip({required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Expanded(child: Container(
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
    decoration: BoxDecoration(color: kBgDark,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kBorder)),
    child: Column(children: [
      Text(label, style: const TextStyle(fontSize: 10, color: kTextSecondary)),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(fontSize: 16,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace', color: kTextPrimary)),
    ])));
}

class _NozzleCell extends StatelessWidget {
  final NozzleDefect? defect;
  final VoidCallback? onTap;
  const _NozzleCell({this.defect, this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(onTap: onTap,
    child: Container(width: 6, height: 6,
      margin: const EdgeInsets.all(0.5),
      decoration: BoxDecoration(
        color: defect != null
            ? defectColors[defect!.defectType] ?? kHealthy
            : kHealthy,
        borderRadius: BorderRadius.circular(1))));
}

class _FilterChip extends StatelessWidget {
  final String label; final int count;
  final bool selected; final Color color; final VoidCallback onTap;
  const _FilterChip({required this.label, required this.count,
      required this.selected, required this.color, required this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Material(
      color: selected ? color.withValues(alpha: 0.15) : kSurface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(borderRadius: BorderRadius.circular(20), onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(20),
            border: Border.all(
                color: selected
                    ? color.withValues(alpha: 0.4) : kBorder)),
          child: Text('$label ($count)', style: TextStyle(fontSize: 12,
            fontFamily: 'monospace',
            fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
            color: selected ? color : kTextSecondary))))));
}

class _DefectListTile extends StatelessWidget {
  final NozzleDefect defect; final VoidCallback onTap;
  const _DefectListTile({required this.defect, required this.onTap});
  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          SizedBox(width: 84, child: Text('Nozzle #${defect.nozzleId}',
            style: const TextStyle(fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace', color: kTextPrimary))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: defectColors[defect.defectType]!
                  .withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4)),
            child: Text(defect.defectType.replaceAll('_', ' '),
              style: TextStyle(fontSize: 10, fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                  color: defectColors[defect.defectType]))),
          const SizedBox(width: 10),
          Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: defect.confidence, minHeight: 6,
              backgroundColor: kBorder,
              valueColor: AlwaysStoppedAnimation(
                  defectColors[defect.defectType]!)))),
          const SizedBox(width: 8),
          Text('${(defect.confidence * 100).toStringAsFixed(0)}%',
            style: const TextStyle(fontSize: 11,
                fontFamily: 'monospace', color: kTextSecondary)),
          const SizedBox(width: 8),
          Text('R${defect.row}×C${defect.col}',
            style: const TextStyle(fontSize: 10,
                fontFamily: 'monospace', color: kTextSecondary)),
        ]))));
}
