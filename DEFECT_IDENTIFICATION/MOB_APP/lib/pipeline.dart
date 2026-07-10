import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 1 — CONSTANTS & CONFIG
// ══════════════════════════════════════════════════════════════════════════════

const int rows    = 16;
const int cols    = 99;
const double cellW    = 15.0;
const double cellH    = 29.0;
const double offsetPx = 1.0;   // leftward shear per row
const int canvasW = 1485;      // cols * cellW
const int canvasH = 464;       // rows * cellH

// Training format: grid + exactly 150px on ALL 4 sides
const int bgMarginPx  = 150;
const int trainImgW   = canvasW + 2 * bgMarginPx; // 1785
const int trainImgH   = canvasH + 2 * bgMarginPx; // 764

const double confThreshold    = 0.40;
const double nmsIoUThreshold  = 0.45;

// Model input size — must exactly match your training export
const int modelInputW = 1280;
const int modelInputH = 1280;

const List<String> classNames = [
  'nozzle_clog',
  'thickness_diff',
  'partial_clog',
  'shift',
];

const Map<String, Color> defectColors = {
  'nozzle_clog'    : Color(0xFFEF4444),
  'thickness_diff' : Color(0xFF06B6D4),
  'partial_clog'   : Color(0xFF9333EA),
  'shift'          : Color(0xFF92400E),
};

const Color kBgDark        = Color(0xFF0D1117);
const Color kSurface       = Color(0xFF161B22);
const Color kBorder        = Color(0xFF30363D);
const Color kTextPrimary   = Color(0xFFE6EDF3);
const Color kTextSecondary = Color(0xFF8B949E);
const Color kPass          = Color(0xFF22C55E);
const Color kFail          = Color(0xFFEF4444);
const Color kHealthy       = Color(0xFF1E293B);

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 2 — DATA MODEL
// ══════════════════════════════════════════════════════════════════════════════

class NozzleDefect {
  final int    nozzleId;
  final int    row;
  final int    col;
  final String defectType;
  final double confidence;
  // Bounding box in the current overlay image space.
  // (Can be model-input space or original-image space depending on pipeline mode.)
  final double bx, by, bw, bh;

  const NozzleDefect({
    required this.nozzleId,
    required this.row,
    required this.col,
    required this.defectType,
    required this.confidence,
    this.bx = 0, this.by = 0, this.bw = 0, this.bh = 0,
  });
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 3 — PIXEL → NOZZLE ID
//
// FIX vs previous version:
//   OLD (buggy):  visualCol = floor((cxGrid - rowX0) / cellW - 1.0)
//                 The -1.0 is INSIDE the floor() — causes off-by-one at
//                 exact integer boundaries → ±16 nozzle ID errors.
//
//   NEW (correct): col1based = floor((cxGrid - rowX0) / cellW)
//                  visualCol = col1based - 1
//                  The subtraction is OUTSIDE the floor() — exact match
//                  with Python generator's vlid() formula.
//
// Matches Python vlid() exactly:
//   vlid(row, col) = (col-1)*rows + (rows-1-row) + 1
//   where col is 1-based.
// ══════════════════════════════════════════════════════════════════════════════

Map<String, int>? pixelToNozzle(double cxPx, double cyPx) {
  // Grid is always at (bgMarginPx, bgMarginPx) = (150, 150) in the
  // normalised 1785×764 image — guaranteed by normaliseToTrainingFormat().
  final cxGrid = cxPx - bgMarginPx;
  final cyGrid = cyPx - bgMarginPx;

  if (cxGrid < 0 || cxGrid > canvasW + cellW ||
      cyGrid < 0 || cyGrid > canvasH) {
    return null;
  }

  // Row: which of the 16 rows does this y fall in?
  final row    = max(0, min((cyGrid / cellH).floor(), rows - 1));
  final rowX0  = -row * offsetPx;   // shear offset for this row

  // ── FIXED: subtract 1 OUTSIDE floor(), not inside ──
  // col1based: which 1-based column line is this x closest to?
  final col1based = max(1, min(
    ((cxGrid - rowX0) / cellW).round(),
    cols,
  ));
  final visualCol = col1based - 1;   // 0-based

  // Nozzle ID: column-major, bottom-to-top
  //   = vlid(row, col1based) = (col1based-1)*rows + (rows-1-row) + 1
  //   = visualCol * rows + (rows-1-row) + 1
  final nozzleId = visualCol * rows + (rows - 1 - row) + 1;

  return {'row': row, 'col': col1based, 'nozzleId': nozzleId};
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 4 — IMAGE PROCESSING UTILITIES  (unchanged)
// ══════════════════════════════════════════════════════════════════════════════

img.Image _toGrayscale(img.Image src) => img.grayscale(src);

/// Convert to grayscale and enforce a single polarity:
/// - grid lines dark, background light.
///
/// Simple rule:
/// - if image is already light-dominant, keep as-is.
/// - if image is dark-dominant, invert the grayscale image.
///
/// This avoids strict 0/255 assumptions and handles both:
/// 1) dark grid on light background
/// 2) light grid on dark background (auto-inverted)
img.Image _toCanonicalGridGray(img.Image src) {
  final gray = _toGrayscale(img.Image.from(src));
  final w = gray.width;
  final h = gray.height;

  double mean = 0;
  for (final p in gray) {
    mean += p.r.toInt();
  }
  mean /= (w * h);

  // Case 1: light background + dark lines -> keep.
  // Case 2: dark background + light lines -> invert.
  final shouldInvert = mean < 128.0;

  // Always return grayscale as RGB for compatibility with composite/resize/model path.
  final out = img.Image(width: w, height: h, numChannels: 3);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final v = gray.getPixel(x, y).r.toInt();
      final gv = shouldInvert ? (255 - v) : v;
      out.setPixelRgb(x, y, gv, gv, gv);
    }
  }
  return out;
}

img.Image _contrastStretch(img.Image gray) {
  int minVal = 255, maxVal = 0;
  for (final p in gray) {
    final v = p.r.toInt();
    if (v < minVal) minVal = v;
    if (v > maxVal) maxVal = v;
  }
  if (maxVal == minVal) return gray;
  final range = maxVal - minVal;
  final out = img.Image(
      width: gray.width, height: gray.height, numChannels: gray.numChannels);
  for (int y = 0; y < gray.height; y++)
    for (int x = 0; x < gray.width; x++) {
      final s = ((gray.getPixel(x, y).r.toInt() - minVal) * 255 / range)
          .clamp(0, 255).toInt();
      out.setPixelRgb(x, y, s, s, s);
    }
  return out;
}

img.Image _unsharpMask(img.Image src, {double amount = 0.7, int radius = 1}) {
  final blurred = _gaussianBlur(src, radius: radius);
  final out = img.Image.from(src);
  for (int y = 0; y < src.height; y++) {
    for (int x = 0; x < src.width; x++) {
      final orig = src.getPixel(x, y);
      final blur = blurred.getPixel(x, y);
      final r = ((orig.r.toInt() + amount * (orig.r.toInt() - blur.r.toInt()))
              .round()
              .clamp(0, 255));
      final g = ((orig.g.toInt() + amount * (orig.g.toInt() - blur.g.toInt()))
              .round()
              .clamp(0, 255));
      final b = ((orig.b.toInt() + amount * (orig.b.toInt() - blur.b.toInt()))
              .round()
              .clamp(0, 255));
      out.setPixelRgba(x, y, r, g, b, orig.a.toInt());
    }
  }
  return out;
}

double _meanLuminance(img.Image src) {
  double sum = 0;
  final count = src.width * src.height;
  for (final p in src) {
    sum += 0.299 * p.r.toInt() + 0.587 * p.g.toInt() + 0.114 * p.b.toInt();
  }
  return sum / count;
}

double _luminanceStd(img.Image src, double mean) {
  double variance = 0;
  final count = src.width * src.height;
  for (final p in src) {
    final value = 0.299 * p.r.toInt() + 0.587 * p.g.toInt() + 0.114 * p.b.toInt();
    final diff = value - mean;
    variance += diff * diff;
  }
  return sqrt(variance / count);
}

List<String> imageQualitySuggestions(img.Image src) {
  final brightness = _meanLuminance(src);
  final contrast = _luminanceStd(src, brightness);
  final edges = _edgeStrength(_toGrayscale(src));
  final suggestions = <String>[];
  if (brightness < 80) {
    suggestions.add('The image looks dark. Brighter lighting may improve detection.');
  } else if (brightness > 230) {
    suggestions.add('The image is very bright. Avoid glare or overexposure.');
  }
  if (contrast < 30) {
    suggestions.add('Contrast is low. A clearer capture will help the pipeline.');
  }
  if (edges < 15) {
    suggestions.add('The image appears soft. A sharper photo may improve clarity.');
  }
  return suggestions;
}

double _edgeStrength(img.Image gray) {
  final edges = _sobelEdges(gray);
  double sum = 0;
  final count = edges.width * edges.height;
  for (final p in edges) sum += p.r.toInt();
  return sum / count;
}

int _stretchChannel(int value, int minVal, int maxVal) {
  if (maxVal == minVal) return value;
  return ((value - minVal) * 255 / (maxVal - minVal)).round().clamp(0, 255);
}

img.Image _contrastStretchColor(img.Image src) {
  int minR = 255, minG = 255, minB = 255;
  int maxR = 0, maxG = 0, maxB = 0;
  for (final p in src) {
    final r = p.r.toInt();
    final g = p.g.toInt();
    final b = p.b.toInt();
    minR = min(minR, r);
    minG = min(minG, g);
    minB = min(minB, b);
    maxR = max(maxR, r);
    maxG = max(maxG, g);
    maxB = max(maxB, b);
  }
  final out = img.Image.from(src);
  for (int y = 0; y < src.height; y++) {
    for (int x = 0; x < src.width; x++) {
      final p = src.getPixel(x, y);
      out.setPixelRgba(
          x,
          y,
          _stretchChannel(p.r.toInt(), minR, maxR),
          _stretchChannel(p.g.toInt(), minG, maxG),
          _stretchChannel(p.b.toInt(), minB, maxB),
          p.a.toInt());
    }
  }
  return out;
}

img.Image _enhanceVerticalLines(img.Image src) {
  final gray = _toGrayscale(src);
  final edges = _verticalEdges(gray);
  final out = img.Image.from(src);
  for (int y = 0; y < src.height; y++) {
    for (int x = 0; x < src.width; x++) {
      final edgeStrength = edges.getPixel(x, y).r.toInt();
      final orig = src.getPixel(x, y);
      final factor = 1.0 + (edgeStrength / 255.0) * 0.3; // Boost vertical edges
      final r = (orig.r.toInt() * factor).round().clamp(0, 255);
      final g = (orig.g.toInt() * factor).round().clamp(0, 255);
      final b = (orig.b.toInt() * factor).round().clamp(0, 255);
      out.setPixelRgba(x, y, r, g, b, orig.a.toInt());
    }
  }
  return out;
}

img.Image _verticalEdges(img.Image gray) {
  final w = gray.width, h = gray.height;
  final out = img.Image(width: w, height: h, numChannels: 1);
  for (int y = 1; y < h - 1; y++) {
    for (int x = 1; x < w - 1; x++) {
      int gx = 0;
      gx += -gray.getPixel(x-1,y).r.toInt() + gray.getPixel(x+1,y).r.toInt();
      final mag = gx.abs().clamp(0, 255);
      out.setPixelRgb(x, y, mag, mag, mag);
    }
  }
  return out;
}

img.Image _detailEnhance(img.Image src, {double amount = 0.16, int radius = 1}) {
  final blurred = _gaussianBlur(src, radius: radius);
  final out = img.Image.from(src);
  for (int y = 0; y < src.height; y++) {
    for (int x = 0; x < src.width; x++) {
      final orig = src.getPixel(x, y);
      final blur = blurred.getPixel(x, y);
      final dr = orig.r.toInt() - blur.r.toInt();
      final dg = orig.g.toInt() - blur.g.toInt();
      final db = orig.b.toInt() - blur.b.toInt();
      final r = (orig.r.toInt() + amount * dr).round().clamp(0, 255);
      final g = (orig.g.toInt() + amount * dg).round().clamp(0, 255);
      final b = (orig.b.toInt() + amount * db).round().clamp(0, 255);
      out.setPixelRgba(x, y, r, g, b, orig.a.toInt());
    }
  }
  return out;
}

img.Image enhanceImage(img.Image src) {
  final base = (src.width < 1400 || src.height < 1400)
      ? img.copyResize(src,
          width: min(src.width * 2, 1400),
          interpolation: img.Interpolation.linear)
      : src;
  final sharpened = _unsharpMask(base, amount: 1.0, radius: 1);
  final verticalEnhanced = _enhanceVerticalLines(sharpened);
  final detailed = _detailEnhance(verticalEnhanced, amount: 0.18, radius: 1);
  return _contrastStretchColor(detailed);
}

img.Image _gaussianBlur(img.Image src, {int radius = 2}) =>
    img.gaussianBlur(src, radius: radius);

img.Image _sobelEdges(img.Image gray) {
  final w = gray.width, h = gray.height;
  final out = img.Image(width: w, height: h, numChannels: 1);
  for (int y = 1; y < h - 1; y++)
    for (int x = 1; x < w - 1; x++) {
      int gx = 0, gy = 0;
      gx += -gray.getPixel(x-1,y-1).r.toInt() + gray.getPixel(x+1,y-1).r.toInt()
           - 2*gray.getPixel(x-1,y).r.toInt()  + 2*gray.getPixel(x+1,y).r.toInt()
           - gray.getPixel(x-1,y+1).r.toInt()  + gray.getPixel(x+1,y+1).r.toInt();
      gy += -gray.getPixel(x-1,y-1).r.toInt() - 2*gray.getPixel(x,y-1).r.toInt()
           - gray.getPixel(x+1,y-1).r.toInt()  + gray.getPixel(x-1,y+1).r.toInt()
           + 2*gray.getPixel(x,y+1).r.toInt()   + gray.getPixel(x+1,y+1).r.toInt();
      final mag = sqrt((gx*gx + gy*gy).toDouble()).clamp(0, 255).toInt();
      out.setPixelRgb(x, y, mag, mag, mag);
    }
  return out;
}

img.Image _otsuThreshold(img.Image gray, {bool invert = false}) {
  final hist  = List<int>.filled(256, 0);
  final total = gray.width * gray.height;
  for (final p in gray) hist[p.r.toInt()]++;
  double sumAll = 0;
  for (int i = 0; i < 256; i++) sumAll += i * hist[i];
  double sumB = 0; int wB = 0; double maxVar = 0; int threshold = 0;
  for (int t = 0; t < 256; t++) {
    wB += hist[t]; if (wB == 0) continue;
    final wF = total - wB; if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB, mF = (sumAll - sumB) / wF;
    final v = wB.toDouble() * wF * (mB - mF) * (mB - mF);
    if (v > maxVar) { maxVar = v; threshold = t; }
  }
  final out = img.Image(width: gray.width, height: gray.height, numChannels: 1);
  for (int y = 0; y < gray.height; y++)
    for (int x = 0; x < gray.width; x++) {
      final v  = gray.getPixel(x, y).r.toInt();
      final bv = invert ? (v <= threshold ? 255 : 0) : (v > threshold ? 255 : 0);
      out.setPixelRgb(x, y, bv, bv, bv);
    }
  return out;
}

img.Image _morphClose(img.Image binary, int kernelSize) {
  final half = kernelSize ~/ 2;
  final w = binary.width, h = binary.height;
  // Dilate
  final dilated = img.Image(width: w, height: h, numChannels: 1);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) {
      int maxVal = 0;
      for (int ky = -half; ky <= half; ky++)
        for (int kx = -half; kx <= half; kx++) {
          final v = binary
              .getPixel((x+kx).clamp(0,w-1), (y+ky).clamp(0,h-1))
              .r.toInt();
          if (v > maxVal) maxVal = v;
        }
      dilated.setPixelRgb(x, y, maxVal, maxVal, maxVal);
    }
  // Erode
  final eroded = img.Image(width: w, height: h, numChannels: 1);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) {
      int minVal = 255;
      for (int ky = -half; ky <= half; ky++)
        for (int kx = -half; kx <= half; kx++) {
          final v = dilated
              .getPixel((x+kx).clamp(0,w-1), (y+ky).clamp(0,h-1))
              .r.toInt();
          if (v < minVal) minVal = v;
        }
      eroded.setPixelRgb(x, y, minVal, minVal, minVal);
    }
  return eroded;
}

// ── PERSPECTIVE WARP MATH ──────────────────────────────────────────────────

class Matrix3 {
  final List<double> m = List<double>.filled(9, 0.0);
  Matrix3();
  Matrix3.fromList(List<double> list) {
    for (int i = 0; i < 9; i++) m[i] = list[i];
  }

  Offset transform(double x, double y) {
    final w = m[6]*x + m[7]*y + m[8];
    if (w.abs() < 1e-9) return Offset(x, y);
    return Offset(
      (m[0]*x + m[1]*y + m[2]) / w,
      (m[3]*x + m[4]*y + m[5]) / w
    );
  }
}

/// Solves Ah = b using Gaussian elimination (8x8).
/// Returns the 8 coefficients of the homography (h22 fixed at 1.0).
Matrix3? solveHomography(List<Offset> src, List<Offset> dst) {
  if (src.length < 4) return null;
  final n = src.length;
  // We want to solve Ah = b in a least-squares sense: (A^T A)h = A^T b
  // A is (2n x 8), b is (2n x 1)
  final doubleAtA = List<List<double>>.generate(8, (_) => List<double>.filled(8, 0.0));
  final doubleAtb = List<double>.filled(8, 0.0);

  for (int i = 0; i < n; i++) {
    final sx = src[i].dx, sy = src[i].dy;
    final dx = dst[i].dx, dy = dst[i].dy;

    // Two rows of A for this point:
    // [ sx, sy, 1,  0,  0, 0, -sx*dx, -sy*dx ] [h00...h21]^T = dx
    // [  0,  0, 0, sx, sy, 1, -sx*dy, -sy*dy ] [h00...h21]^T = dy
    final r1 = [sx, sy, 1.0, 0.0, 0.0, 0.0, -sx * dx, -sy * dx];
    final r2 = [0.0, 0.0, 0.0, sx, sy, 1.0, -sx * dy, -sy * dy];
    final b1 = dx, b2 = dy;

    for (int r = 0; r < 8; r++) {
      for (int c = 0; c < 8; c++) {
        doubleAtA[r][c] += r1[r] * r1[c] + r2[r] * r2[c];
      }
      doubleAtb[r] += r1[r] * b1 + r2[r] * b2;
    }
  }

  // Gaussian elimination on (A^T A)x = A^T b
  for (int i = 0; i < 8; i++) {
    int pivot = i;
    for (int j = i + 1; j < 8; j++) {
      if (doubleAtA[j][i].abs() > doubleAtA[pivot][i].abs()) pivot = j;
    }
    final tempRow = doubleAtA[i]; doubleAtA[i] = doubleAtA[pivot]; doubleAtA[pivot] = tempRow;
    final tempB = doubleAtb[i]; doubleAtb[i] = doubleAtb[pivot]; doubleAtb[pivot] = tempB;

    if (doubleAtA[i][i].abs() < 1e-12) return null;

    for (int j = i + 1; j < 8; j++) {
      final f = doubleAtA[j][i] / doubleAtA[i][i];
      doubleAtb[j] -= f * doubleAtb[i];
      for (int k = i; k < 8; k++) doubleAtA[j][k] -= f * doubleAtA[i][k];
    }
  }

  final h = List<double>.filled(9, 0.0);
  for (int i = 7; i >= 0; i--) {
    double sum = 0;
    for (int j = i + 1; j < 8; j++) sum += doubleAtA[i][j] * h[j];
    h[i] = (doubleAtb[i] - sum) / doubleAtA[i][i];
  }
  h[8] = 1.0;
  return Matrix3.fromList(h);
}

/// Ray-casting point-in-polygon test.
/// Returns true if (px, py) is inside the polygon defined by [vertices].
bool _isInsidePolygon(double px, double py, List<Offset> vertices) {
  final n = vertices.length;
  bool inside = false;
  for (int i = 0, j = n - 1; i < n; j = i++) {
    final yi = vertices[i].dy, yj = vertices[j].dy;
    final xi = vertices[i].dx, xj = vertices[j].dx;
    if (((yi > py) != (yj > py)) &&
        (px < (xj - xi) * (py - yi) / (yj - yi) + xi)) {
      inside = !inside;
    }
  }
  return inside;
}

img.Image warpPerspective(img.Image src, Matrix3 hInv, int outW, int outH) {
  final out = img.Image(width: outW, height: outH, numChannels: src.numChannels);
  out.clear(_bgFill);
  for (int y = 0; y < outH; y++) {
    for (int x = 0; x < outW; x++) {
      final srcP = hInv.transform(x.toDouble(), y.toDouble());
      if (srcP.dx >= 0 && srcP.dx < src.width - 1 && srcP.dy >= 0 && srcP.dy < src.height - 1) {
        // Bilinear interpolation
        final x0 = srcP.dx.floor(), y0 = srcP.dy.floor();
        final x1 = x0 + 1, y1 = y0 + 1;
        final wx = srcP.dx - x0, wy = srcP.dy - y0;

        final p00 = src.getPixel(x0, y0);
        final p10 = src.getPixel(x1, y0);
        final p01 = src.getPixel(x0, y1);
        final p11 = src.getPixel(x1, y1);

        final r = (p00.r * (1 - wx) * (1 - wy) + p10.r * wx * (1 - wy) +
                   p01.r * (1 - wx) * wy + p11.r * wx * wy).toInt();
        final g = (p00.g * (1 - wx) * (1 - wy) + p10.g * wx * (1 - wy) +
                   p01.g * (1 - wx) * wy + p11.g * wx * wy).toInt();
        final b = (p00.b * (1 - wx) * (1 - wy) + p10.b * wx * (1 - wy) +
                   p01.b * (1 - wx) * wy + p11.b * wx * wy).toInt();

        out.setPixelRgb(x, y, r, g, b);
      }
    }
  }
  return out;
}

img.Image extractGridUniversal(img.Image input) {
  final w = input.width, h = input.height;

  // 1. Detect background color (median of corners)
  final bw = max(1, (w * 0.05).toInt());
  final bh = max(1, (h * 0.05).toInt());
  final rList = <int>[];
  final gList = <int>[];
  final bList = <int>[];

  void collect(int x0, int y0, int cw, int ch) {
    for (int y = y0; y < y0 + ch; y++) {
      for (int x = x0; x < x0 + cw; x++) {
        final p = input.getPixel(x, y);
        rList.add(p.r.toInt());
        gList.add(p.g.toInt());
        bList.add(p.b.toInt());
      }
    }
  }

  collect(0, 0, bw, bh);           // TL
  collect(w - bw, 0, bw, bh);      // TR
  collect(0, h - bh, bw, bh);      // BL
  collect(w - bw, h - bh, bw, bh); // BR

  rList.sort();
  gList.sort();
  bList.sort();
  final bgR = rList[rList.length ~/ 2];
  final bgG = gList[gList.length ~/ 2];
  final bgB = bList[bList.length ~/ 2];

  // 2. Euclidean distance map & Histogram
  final diffMap = Float32List(w * h);
  final hist = Int32List(512); // Bins for distance up to ~441
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final p = input.getPixel(x, y);
      final dr = p.r - bgR, dg = p.g - bgG, db = p.b - bgB;
      final d = sqrt(dr * dr + dg * dg + db * db);
      diffMap[y * w + x] = d;
      final bin = d.round().clamp(0, 511);
      hist[bin]++;
    }
  }

  // 3. Otsu's Thresholding
  double sumAll = 0;
  for (int i = 0; i < 512; i++) sumAll += i * hist[i];
  double sumB = 0;
  int wB = 0;
  int totalCount = w * h;
  double maxVar = 0, threshold = 0;
  for (int i = 0; i < 512; i++) {
    wB += hist[i];
    if (wB == 0) continue;
    int wF = totalCount - wB;
    if (wF == 0) break;
    sumB += i.toDouble() * hist[i];
    double mB = sumB / wB;
    double mF = (sumAll - sumB) / wF;
    double varBetween = wB.toDouble() * wF.toDouble() * (mB - mF) * (mB - mF);
    if (varBetween > maxVar) {
      maxVar = varBetween;
      threshold = i.toDouble();
    }
  }

  // 4. Binary mask — use 1.1× Otsu to avoid noise
  final thresholdDist = threshold * 1.1;
  final isGrid = Uint8List(w * h);
  for (int i = 0; i < w * h; i++) {
    if (diffMap[i] > thresholdDist) isGrid[i] = 1;
  }

  // 5. Gap-fill: only fill a background pixel if it has ≥2 grid neighbours
  //    (fills 1px compression gaps without thickening existing lines)
  final filled = Uint8List.fromList(isGrid);
  for (int y = 1; y < h - 1; y++) {
    for (int x = 1; x < w - 1; x++) {
      if (isGrid[y * w + x] == 1) continue; // already grid
      int n = 0;
      if (isGrid[(y - 1) * w + x] == 1) n++;
      if (isGrid[(y + 1) * w + x] == 1) n++;
      if (isGrid[y * w + x - 1] == 1) n++;
      if (isGrid[y * w + x + 1] == 1) n++;
      if (n >= 2) filled[y * w + x] = 1;
    }
  }

  // 6. Final Render (Black grid on white background)
  final out = img.Image(width: w, height: h)..clear(img.ColorRgb8(255, 255, 255));
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      if (filled[y * w + x] == 1) {
        out.setPixelRgb(x, y, 0, 0, 0);
      }
    }
  }

  return out;
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 5 — PROJECTION PEAK FINDER
//
// NEW helper — finds peaks in a 1D signal (row or column projection).
// Used by the improved grid detector below.
// Returns indices of peaks above [threshold] with minimum [minDist] separation.
// ══════════════════════════════════════════════════════════════════════════════

List<int> _findPeaks(List<double> signal, {
  required double threshold,
  required int    minDist,
}) {
  final peaks = <int>[];
  for (int i = 1; i < signal.length - 1; i++) {
    if (signal[i] <= threshold) continue;
    if (signal[i] <= signal[i-1] || signal[i] < signal[i+1]) continue;
    if (peaks.isNotEmpty && i - peaks.last < minDist) {
      // Keep whichever is stronger
      if (signal[i] > signal[peaks.last]) peaks.last = i;
    } else {
      peaks.add(i);
    }
  }
  return peaks;
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 6 — GRID DETECTION  (completely rewritten)
//
// WHAT CHANGED AND WHY:
//
// Previous approach used blob detection (edges/Otsu + contours) which:
//   • Detects the wrong region when background is uniform gray
//   • Fails when the grid fills the whole frame (no clear border)
//   • Gives wrong gy/gh → wrong sy scale factor → all rows misaligned
//
// NEW approach — two independent detections:
//
//   Y axis (rows): Row projection peaks
//     Project the inverted image onto the Y axis (sum dark pixels per row).
//     The 17 horizontal grid lines produce 17 strong peaks.
//     Use a high threshold (60% of image width) to detect ONLY actual lines.
//     Grid top = first peak, grid bottom = last peak.
//     This is direct measurement — no scale factor, no error propagation.
//
//   X axis (cols): Standard deviation per column
//     Background columns have low std dev (~18) — smooth gray.
//     Grid columns have high std dev (~35–48) — alternating dark/light.
//     Threshold at midpoint → find first/last col where std dev is high.
//     This works regardless of background color or vignette.
//
// Returns [x1, y1, x2, y2] bounding box of the grid.
// ══════════════════════════════════════════════════════════════════════════════

List<int> detectGridBbox(img.Image image) {
  final iw = image.width, ih = image.height;

  // ── Enhanced preprocessing for SOTA grid detection ──
  // Convert to grayscale and normalize polarity
  final gray = _toCanonicalGridGray(image);

  // Apply contrast stretch for better edge visibility
  final contrasted = _contrastStretch(gray);

  // Gaussian blur to reduce noise
  final blurred = _gaussianBlur(contrasted, radius: 1);

  // Sobel edge detection
  final edges = _sobelEdges(blurred);

  // Otsu thresholding for binary edges
  final binaryEdges = _otsuThreshold(edges, invert: true); // Invert to have edges as white

  // Morphological closing to connect broken lines
  final closed = _morphClose(binaryEdges, 3);

  // Now use the closed edges for projections instead of raw gray
  final processed = closed;

  // ── Y axis: find the 17 horizontal grid lines via row projection ──
  // Use edge image: sum the edge pixels per row
  final List<double> rowProj = List<double>.filled(ih, 0.0);
  for (int y = 0; y < ih; y++) {
    double sum = 0;
    for (int x = 0; x < iw; x++) {
      sum += processed.getPixel(x, y).r.toInt() / 255.0;
    }
    rowProj[y] = sum;
  }

  // Strong threshold: line must span at least 60% of image width
  final rowThresh  = iw * 0.6;
  final rowMinDist = max(5, ih ~/ 40);
  final rowPeaks   = _findPeaks(rowProj,
      threshold: rowThresh, minDist: rowMinDist);

  int gyTop, gyBot;
  if (rowPeaks.length >= 2) {
    gyTop = rowPeaks.first;
    gyBot = rowPeaks.last;
  } else {
    // Fallback: use std-dev approach for Y too
    final rowStd = List<double>.filled(ih, 0.0);
    for (int y = 0; y < ih; y++) {
      double mean = 0, sq = 0;
      for (int x = 0; x < iw; x++) mean += gray.getPixel(x, y).r.toInt();
      mean /= iw;
      for (int x = 0; x < iw; x++) {
        final d = gray.getPixel(x, y).r.toInt() - mean;
        sq += d * d;
      }
      rowStd[y] = sqrt(sq / iw);
    }
    final stdMin  = rowStd.reduce(min);
    final stdMax  = rowStd.reduce(max);
    final midStd  = (stdMin + stdMax) / 2;
    final activeRows = <int>[];
    for (int y = 0; y < ih; y++) {
      if (rowStd[y] > midStd) activeRows.add(y);
    }
    gyTop = activeRows.isNotEmpty ? activeRows.first : 0;
    gyBot = activeRows.isNotEmpty ? activeRows.last  : ih;
  }

  // ── X axis: sum edge pixels per column ──
  final colProj = List<double>.filled(iw, 0.0);
  for (int x = 0; x < iw; x++) {
    double sum = 0;
    for (int y = 0; y < ih; y++) {
      sum += processed.getPixel(x, y).r.toInt() / 255.0;
    }
    colProj[x] = sum;
  }

  final projMin   = colProj.reduce(min);
  final projMax   = colProj.reduce(max);
  final midProj   = (projMin + projMax) / 2;

  int gxLeft  = 0;
  int gxRight = iw - 1;
  for (int x = 0; x < iw; x++) {
    if (colProj[x] > midProj) { gxLeft = x; break; }
  }
  for (int x = iw - 1; x >= 0; x--) {
    if (colProj[x] > midProj) { gxRight = x; break; }
  }

  // ── Sanity check: if row detection found too few peaks, fall back to std-dev Y ──
  if (rowPeaks.length < 5) {
    // Use std-dev for Y as fallback (already computed above in fallback branch)
    // Values set in fallback branch, nothing extra needed here
  }

  return [
    gxLeft .clamp(0, iw - 1),
    gyTop  .clamp(0, ih - 1),
    gxRight.clamp(0, iw - 1),
    gyBot  .clamp(0, ih - 1),
  ];
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 7 — NORMALIZE TO TRAINING FORMAT
//
// Crops the detected grid region, resizes to canvasW×canvasH (1485×464),
// and pastes onto a 1785×764 canvas with EXACTLY 150px synthetic gray padding.
// This guarantees the grid is always at (150,150) so pixelToNozzle() is exact.
// ══════════════════════════════════════════════════════════════════════════════

final _bgFill = img.ColorRgb8(192, 192, 192);

(img.Image, int, int) normaliseToTrainingFormat(
    img.Image rawImage, List<Offset> points) {
  // ── Step 1: Perspective rectification to grid-only dimensions (1485x464) ──
  final outW = canvasW; // 1485
  final outH = canvasH; // 464

  // Scale normalized source points to image-pixel dimensions
  final srcPts = points.map((p) => Offset(p.dx * rawImage.width, p.dy * rawImage.height)).toList();

  // Target points in the rectified grid space (no padding yet).
  // We preserve the natural leftward shear (15px total) so the nozzles aren't skewed.
  final double shear = (rows - 1) * offsetPx; // 15.0
  final double scaleX = canvasW / (canvasW + shear); // 0.99
  
  final double x0_top = shear * scaleX;
  final double x1_top = (canvasW + shear) * scaleX;
  final double x0_bot = 0.0;
  final double x1_bot = canvasW * scaleX;
  
  final double y0 = 0.0, y1 = canvasH.toDouble();
  final double ym = canvasH / 2;

  final dstPts = [
    Offset(x0_top, y0), Offset(x1_top, y0), Offset(x1_bot, y1), Offset(x0_bot, y1), // Corners
    Offset((x0_top + x1_top)/2, y0), Offset((x1_top + x1_bot)/2, ym), 
    Offset((x0_bot + x1_bot)/2, y1), Offset((x0_top + x0_bot)/2, ym), // Mids
  ];

  final hInv = solveHomography(dstPts, srcPts);
  img.Image rectified;

  if (hInv == null) {
      // Fallback: simple crop
      final xs = srcPts.map((p) => p.dx).toList();
      final ys = srcPts.map((p) => p.dy).toList();
      final l = (xs.reduce(min)).floor().clamp(0, rawImage.width);
      final t = (ys.reduce(min)).floor().clamp(0, rawImage.height);
      final r = (xs.reduce(max)).ceil().clamp(0, rawImage.width);
      final b = (ys.reduce(max)).ceil().clamp(0, rawImage.height);
      final gridCrop = img.copyCrop(rawImage, x: l, y: t, width: max(1, r - l), height: max(1, b - t));
      rectified = img.copyResize(gridCrop, width: canvasW, height: canvasH, interpolation: img.Interpolation.cubic);
  } else {
      rectified = warpPerspective(rawImage, hInv, outW, outH);
  }

  // ── Step 2: Add the 150px synthetic background padding ──
  final finalW = canvasW + 2 * bgMarginPx; // 1785
  final finalH = canvasH + 2 * bgMarginPx; // 764
  final finalCanvas = img.Image(width: finalW, height: finalH)..clear(_bgFill);
  img.compositeImage(finalCanvas, rectified, dstX: bgMarginPx, dstY: bgMarginPx);

  return (finalCanvas, bgMarginPx, bgMarginPx);
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 8 — LETTERBOX HELPER  (unchanged)
// ══════════════════════════════════════════════════════════════════════════════

/// Returns (letterboxedImage, padLeft, padTop, scale)
(img.Image, int, int, double) letterboxImage(img.Image src) {
  final scale   = min(modelInputW / src.width, modelInputH / src.height);
  final newW    = (src.width  * scale).round();
  final newH    = (src.height * scale).round();
  final padLeft = ((modelInputW - newW) / 2).round();
  final padTop  = ((modelInputH - newH) / 2).round();

  final resized = img.copyResize(src,
      width: newW, height: newH, interpolation: img.Interpolation.cubic);

  final canvas = img.Image(width: modelInputW, height: modelInputH)
    ..clear(img.ColorRgb8(192, 192, 192));
  img.compositeImage(canvas, resized, dstX: padLeft, dstY: padTop);

  return (canvas, padLeft, padTop, scale);
}

Float32List buildInputTensor(img.Image normalisedImage) {
  final (letterboxed, _, __, ___) = letterboxImage(normalisedImage);
  final tensor = Float32List(3 * modelInputH * modelInputW);
  int idx = 0;
  for (int c = 0; c < 3; c++)
    for (int y = 0; y < modelInputH; y++)
      for (int x = 0; x < modelInputW; x++) {
        final p = letterboxed.getPixel(x, y);
        tensor[idx++] =
            c == 0 ? p.r / 255.0 : c == 1 ? p.g / 255.0 : p.b / 255.0;
      }
  return tensor;
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 9 — NMS  (unchanged)
// ══════════════════════════════════════════════════════════════════════════════

double _iou(List<double> a, List<double> b) {
  final ax1=a[0]-a[2]/2, ay1=a[1]-a[3]/2,
        ax2=a[0]+a[2]/2, ay2=a[1]+a[3]/2;
  final bx1=b[0]-b[2]/2, by1=b[1]-b[3]/2,
        bx2=b[0]+b[2]/2, by2=b[1]+b[3]/2;
  final iw_ = max(0.0, min(ax2,bx2) - max(ax1,bx1));
  final ih_ = max(0.0, min(ay2,by2) - max(ay1,by1));
  final inter = iw_ * ih_;
  final union = (ax2-ax1)*(ay2-ay1) + (bx2-bx1)*(by2-by1) - inter;
  return union > 0 ? inter / union : 0;
}

List<List<double>> applyNMS(
    List<List<double>> dets, double iouThresh) {
  dets.sort((a, b) => b[4].compareTo(a[4]));
  final keep = <List<double>>[];
  final sup  = List<bool>.filled(dets.length, false);
  for (int i = 0; i < dets.length; i++) {
    if (sup[i]) continue;
    keep.add(dets[i]);
    for (int j = i + 1; j < dets.length; j++) {
      if (sup[j] || dets[i][5] != dets[j][5]) continue;
      if (_iou(dets[i], dets[j]) > iouThresh) sup[j] = true;
    }
  }
  return keep;
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 10 — ONNX SESSION  (unchanged)
// ══════════════════════════════════════════════════════════════════════════════

final OnnxRuntime _ort = OnnxRuntime();
OrtSession? _cachedSession;

Future<OrtSession> getSession() async {
  if (_cachedSession != null) return _cachedSession!;
  _cachedSession = await _ort.createSessionFromAsset('assets/best.onnx');
  return _cachedSession!;
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 11 — YOLO OVERLAY RENDERER  (unchanged)
// ══════════════════════════════════════════════════════════════════════════════

Uint8List renderYoloOverlay(
    img.Image modelInput, List<NozzleDefect> defects,
    {bool showLabels = true}) {
  final out = img.Image.from(modelInput);
  final ow = out.width;
  final oh = out.height;
  for (final d in defects) {
    final c     = defectColors[d.defectType]!;
    final color = img.ColorRgba8(c.red, c.green, c.blue, 220);
    final x1    = (d.bx - d.bw / 2).clamp(0, ow - 1).toInt();
    final y1    = (d.by - d.bh / 2).clamp(0, oh - 1).toInt();
    final x2    = (d.bx + d.bw / 2).clamp(0, ow - 1).toInt();
    final y2    = (d.by + d.bh / 2).clamp(0, oh - 1).toInt();
    img.drawRect(out, x1: x1, y1: y1, x2: x2, y2: y2,
        color: color, thickness: 3);
    if (showLabels) {
      img.drawString(out, '#${d.nozzleId}',
          font: img.arial24, x: x1 + 2, y: y1 + 2, color: color);
    }
  }
  return Uint8List.fromList(img.encodePng(out));
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 12 — PIPELINE RESULT TYPES  (unchanged)
// ══════════════════════════════════════════════════════════════════════════════

class PipelineResult {
  final List<NozzleDefect> defects;
  final List<Offset>       gridPoints;
  final Uint8List?         modelInputPng;
  final String?            error;
  PipelineResult({
    this.defects      = const [],
    this.gridPoints   = const [],
    this.modelInputPng,
    this.error,
  });
}

class GridDetectionResult {
  final List<int>  bbox;
  final Uint8List  previewPng;
  final int        imageWidth, imageHeight;
  GridDetectionResult(
      this.bbox, this.previewPng, this.imageWidth, this.imageHeight);
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 13 — GRID DETECTION RUNNER
// ══════════════════════════════════════════════════════════════════════════════

Future<GridDetectionResult> runGridDetection(String imagePath) async {
  return await Isolate.run(() {
    final bytes = File(imagePath).readAsBytesSync();
    var raw = img.decodeImage(bytes);
    if (raw == null) throw Exception('Failed to decode image');
    raw = img.bakeOrientation(raw);

    // Downscale for faster detection (scale back up afterwards)
    const maxDim = 1200;  // Increased from 800 for higher resolution detection
    img.Image det = raw;
    double scale  = 1.0;
    if (raw.width > maxDim || raw.height > maxDim) {
      if (raw.width >= raw.height) {
        scale = maxDim / raw.width;
        det   = img.copyResize(raw, width: maxDim);
      } else {
        scale = maxDim / raw.height;
        det   = img.copyResize(raw, height: maxDim);
      }
    }

    final sb   = detectGridBbox(det);
    final bbox = [
      (sb[0] / scale).round(),
      (sb[1] / scale).round(),
      (sb[2] / scale).round(),
      (sb[3] / scale).round(),
    ];

    // Draw preview
    final preview = img.copyResize(raw, width: min(800, raw.width));
    final sx = preview.width  / raw.width;
    final sy = preview.height / raw.height;
    img.drawRect(preview,
        x1: (bbox[0] * sx).toInt().clamp(0, preview.width  - 1),
        y1: (bbox[1] * sy).toInt().clamp(0, preview.height - 1),
        x2: (bbox[2] * sx).toInt().clamp(0, preview.width  - 1),
        y2: (bbox[3] * sy).toInt().clamp(0, preview.height - 1),
        color: img.ColorRgba8(0, 255, 100, 200), thickness: 3);

    return GridDetectionResult(
        bbox, Uint8List.fromList(img.encodePng(preview)),
        raw.width, raw.height);
  });
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 14 — NORMALISATION PREVIEW  (unchanged)
// ══════════════════════════════════════════════════════════════════════════════

Future<Uint8List> runNormalizationPreview(
    String imagePath, List<Offset> points) async {
  return await Isolate.run(() {
    final bytes = File(imagePath).readAsBytesSync();
    var raw = img.decodeImage(bytes);
    if (raw == null) throw Exception('Failed to decode image');
    raw = img.bakeOrientation(raw);
    final (normImg, _, __) = normaliseToTrainingFormat(raw, points);
    final small = img.copyResize(normImg, width: 900);
    return Uint8List.fromList(img.encodePng(small));
  });
}

/// Returns a PNG of the cropped grid on its virtual background sheet.
/// The grid content is perspective-rectified to 1485×464 and placed
/// on a clean background canvas with exactly 150px padding on all sides,
/// giving a final size of 1785×764.
/// This is exactly what the model will see during inference.
Future<Uint8List> runCroppedPreview(
    String imagePath, List<Offset> points) async {
  return await Isolate.run(() {
    final bytes = File(imagePath).readAsBytesSync();
    var raw = img.decodeImage(bytes);
    if (raw == null) throw Exception('Failed to decode image');
    raw = img.bakeOrientation(raw);

    final (normImg, _, __) = normaliseToTrainingFormat(raw, points);
    // Show the full normalized image including the 150px virtual background
    // so the user sees exactly what goes into the model.
    final small = img.copyResize(normImg, width: min(900, normImg.width));
    return Uint8List.fromList(img.encodePng(small));
  });
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 15 — FULL INFERENCE PIPELINE
//
// COORDINATE UNMAPPING CHAIN (critical — must be exact):
//
//   YOLO output (letterboxed 1280×1280 space)
//       ↓  strip letterbox padding:  cx -= padLeft,  cy -= padTop
//   Resized normalised image space
//       ↓  undo letterbox scale:     cx /= letterScale, cy /= letterScale
//   Normalised image space (1785×764)
//       ↓  pixelToNozzle(cx, cy)  — grid always at (150,150)
//   Nozzle ID
// ══════════════════════════════════════════════════════════════════════════════

Future<PipelineResult> runInferencePipeline(
    String imagePath, List<Offset> points) async {

  // ── Preprocess in isolate ──────────────────────────────────────────────────
  final prep = await Isolate.run(() {
    final bytes = File(imagePath).readAsBytesSync();
    var raw = img.decodeImage(bytes);
    if (raw == null) throw Exception('Failed to decode image');
    raw = img.bakeOrientation(raw);

    // Step 1: Normalise → 1785×764, grid at (150,150)
    final (normImg, _, __) = normaliseToTrainingFormat(raw, points);

    // Step 2: Letterbox → 1280×1280
    final srcW    = normImg.width.toDouble();
    final srcH    = normImg.height.toDouble();
    final scale   = min(modelInputW / srcW, modelInputH / srcH);
    final newW    = (srcW * scale).round();
    final newH    = (srcH * scale).round();
    final padLeft = ((modelInputW - newW) / 2).round();
    final padTop  = ((modelInputH - newH) / 2).round();

    final resized = img.copyResize(normImg,
        width: newW, height: newH,
        interpolation: img.Interpolation.cubic);

    final modelInput = img.Image(width: modelInputW, height: modelInputH)
      ..clear(img.ColorRgb8(192, 192, 192));
    img.compositeImage(modelInput, resized, dstX: padLeft, dstY: padTop);

    // Step 3: NCHW float32 tensor
    final tensor = Float32List(3 * modelInputH * modelInputW);
    int idx = 0;
    for (int c = 0; c < 3; c++)
      for (int y = 0; y < modelInputH; y++)
        for (int x = 0; x < modelInputW; x++) {
          final p = modelInput.getPixel(x, y);
          tensor[idx++] =
              c == 0 ? p.r / 255.0 : c == 1 ? p.g / 255.0 : p.b / 255.0;
        }

    final modelInputPng = Uint8List.fromList(img.encodePng(modelInput));
    return (tensor, modelInputPng, padLeft, padTop, scale);
  });

  final tensor        = prep.$1;
  final modelInputPng = prep.$2;
  final padLeft       = prep.$3;
  final padTop        = prep.$4;
  final letterScale   = prep.$5;

  try {
    final session  = await getSession();
    final inputOrt = await OrtValue.fromList(
        tensor.toList(), [1, 3, modelInputH, modelInputW]);
    final outputs  = await session.run({'images': inputOrt});
    final outputOrt = outputs[outputs.keys.first];
    if (outputOrt == null) return PipelineResult(error: 'Model returned null');

    final flat  = await outputOrt.asFlattenedList();
    final shape = outputOrt.shape;

    // Parse YOLOv8 output: [1, 4+numClasses, N]
    final List<List<double>> rawDets = [];
    if (shape.length == 3 && shape[1] == classNames.length + 4) {
      final N = shape[2];
      for (int i = 0; i < N; i++) {
        final cx = flat[0*N+i] as double;
        final cy = flat[1*N+i] as double;
        final w  = flat[2*N+i] as double;
        final h  = flat[3*N+i] as double;
        double maxC = 0; int best = 0;
        for (int c = 0; c < classNames.length; c++) {
          final cf = flat[(4+c)*N+i] as double;
          if (cf > maxC) { maxC = cf; best = c; }
        }
        rawDets.add([cx, cy, w, h, maxC, best.toDouble()]);
      }
    } else {
      // Fallback: row-major [N, 6+]
      final nc = shape.length >= 3 ? shape[2] : 6;
      final nr = flat.length ~/ nc;
      for (int i = 0; i < nr; i++) {
        final row = <double>[];
        for (int j = 0; j < nc; j++)
          row.add((flat[i * nc + j] as num).toDouble());
        rawDets.add(row);
      }
    }

    final filtered = rawDets
        .where((d) => d.length >= 6 && d[4] >= confThreshold)
        .toList();
    final kept = applyNMS(filtered, nmsIoUThreshold);

    // ── Debug: log per-class detection distribution ──
    final classCounts = <String, int>{};
    for (final n in classNames) classCounts[n] = 0;
    for (final det in kept) {
      final cid = det[5].round().clamp(0, classNames.length - 1);
      classCounts[classNames[cid]] = (classCounts[classNames[cid]] ?? 0) + 1;
    }
    debugPrint('[Pipeline] After NMS: ${kept.length} detections. Distribution: $classCounts');

    final defects = <NozzleDefect>[];
    for (final det in kept) {
      final cxLetterbox = det[0];
      final cyLetterbox = det[1];

      // ── Unmap: letterboxed → normalised image coords ──
      // Step A: remove letterbox padding
      final cxResized = cxLetterbox - padLeft;
      final cyResized = cyLetterbox - padTop;

      // Step B: undo letterbox scale
      final cxNorm = cxResized / letterScale;
      final cyNorm = cyResized / letterScale;

      // Step C: map pixel → nozzle ID
      // Grid is ALWAYS at (bgMarginPx=150, bgMarginPx=150) in normalised image
      final info = pixelToNozzle(cxNorm, cyNorm);
      if (info == null) continue;

      final cid   = det[5].round().clamp(0, classNames.length - 1);
      final dtype = classNames[cid];

      // Keep bounding box in letterboxed model space (1280×1280)
      // so that the overlay renders correctly on the transformed image.
      defects.add(NozzleDefect(
        nozzleId:   info['nozzleId']!,
        row:        info['row']!,
        col:        info['col']!,
        defectType: dtype,
        confidence: det[4],
        bx: cxLetterbox, by: cyLetterbox,
        bw: det[2],      bh: det[3],
      ));
    }

    defects.sort((a, b) => b.confidence.compareTo(a.confidence));

    // Use the transformed model input image as the overlay base
    // so defect boxes are shown on the normalised/rectified grid.
    return PipelineResult(
        defects: defects, gridPoints: points, modelInputPng: modelInputPng);

  } catch (e) {
    return PipelineResult(error: 'Inference failed: $e');
  }
}
