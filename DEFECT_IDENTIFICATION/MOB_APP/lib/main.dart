import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:gal/gal.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:image/image.dart' as img;

import 'pipeline.dart';
import 'screens.dart';

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 12 — APP ENTRY POINT & THEME
// ══════════════════════════════════════════════════════════════════════════════

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const NozzleInspectorApp());
}

class NozzleInspectorApp extends StatelessWidget {
  const NozzleInspectorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nozzle Inspector',
      debugShowCheckedModeBanner: false,
      // Custom logo as app icon in the window/task bar (Flutter uses pubspec assets
      // for launcher icons — this sets the in-app theme logo used in the UI)
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: kBgDark,
        colorScheme: const ColorScheme.dark(
          surface: kSurface,
          primary: Color(0xFF58A6FF),
          secondary: Color(0xFF3B82F6),
        ),
        fontFamily: 'Roboto',
        appBarTheme: const AppBarTheme(
          backgroundColor: kSurface,
          elevation: 0,
          centerTitle: true,
        ),
        cardTheme: CardThemeData(
          color: kSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: kBorder, width: 1),
          ),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// SECTION 13 — HOME SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ImagePicker _picker = ImagePicker();

  Future<void> _pickImage(ImageSource source) async {
    Navigator.pop(context);

    if (source == ImageSource.camera) {
      final bool? proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: kSurface,
          title: const Row(children: [
            Icon(Icons.screen_rotation_rounded, color: Color(0xFF3B82F6)),
            SizedBox(width: 12),
            Text('Landscape Mode', style: TextStyle(color: kTextPrimary)),
          ]),
          content: const Text(
            'For accurate defect detection, please turn your phone to LANDSCAPE mode when taking the picture of the grid.',
            style: TextStyle(color: kTextSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: kTextSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF3B82F6)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Got it!', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
      if (proceed != true) return;

      // Force landscape orientation before opening the camera
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }

    try {
      // imageQuality: 100 — no JPEG re-compression on pick
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 4096,
        maxHeight: 4096,
        imageQuality: 100,
      );

      // Restore portrait orientation after camera returns
      if (source == ImageSource.camera) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]);
      }

      if (file == null || !mounted) return;

      // Ensure landscape orientation for all captures
      final bytes = await File(file.path).readAsBytes();
      var raw = img.decodeImage(bytes);
      if (raw != null) {
        raw = img.bakeOrientation(raw);
        if (raw.height > raw.width) {
          raw = img.copyRotate(raw, angle: 90);
          await File(file.path).writeAsBytes(img.encodeJpg(raw, quality: 100));
        }
      }

      // Save camera captures to gallery so the user doesn't lose them
      if (source == ImageSource.camera) {
        try {
          await Gal.putImage(file.path);
        } catch (_) { /* best effort — don't block the flow */ }
      }
      Navigator.push(context, PageRouteBuilder(
        pageBuilder: (_, __, ___) =>
            CropPreviewScreen(imagePath: file.path),
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
        transitionDuration: 400.ms,
      ));
    } catch (e) {
      // Restore portrait on error too
      if (source == ImageSource.camera) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: kFail));
    }
  }

  void _showPickerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 40, height: 4,
            decoration: BoxDecoration(color: kBorder,
                borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 20),
          const Text('Select Image Source', style: TextStyle(
              fontSize: 18, fontWeight: FontWeight.w600, color: kTextPrimary)),
          const SizedBox(height: 24),
          Row(children: [
            Expanded(child: _SourceCard(
              icon: Icons.camera_alt_rounded, label: 'Camera',
              color: const Color(0xFF3B82F6),
              onTap: () => _pickImage(ImageSource.camera))),
            const SizedBox(width: 16),
            Expanded(child: _SourceCard(
              icon: Icons.photo_library_rounded, label: 'Gallery',
              color: const Color(0xFF8B5CF6),
              onTap: () => _pickImage(ImageSource.gallery))),
          ]),
          const SizedBox(height: 16),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 32),

            // ── Header with custom logo ──
            Row(children: [
              // Custom logo from assets — replace 'assets/logo.png' with your file
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/logo.png',
                  width: 48, height: 48,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Container(
                    width: 48, height: 48,
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B82F6).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12)),
                    child: const Icon(Icons.precision_manufacturing_rounded,
                        color: Color(0xFF3B82F6), size: 28)),
                ),
              ),
              const SizedBox(width: 16),
              const Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Nozzle Inspector', style: TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold,
                      color: kTextPrimary, letterSpacing: -0.5)),
                  Text('Printhead Defect Detection',
                      style: TextStyle(fontSize: 13, color: kTextSecondary)),
                ])),
            ]).animate().fadeIn(duration: 600.ms).slideX(begin: -0.1),

            const SizedBox(height: 40),

            // ── Stats ──
            Row(children: [
              _StatCard(label:'Nozzles', value:'1,584',
                  icon: Icons.grid_on_rounded),
              const SizedBox(width: 12),
              _StatCard(label:'Grid', value:'16×99',
                  icon: Icons.apps_rounded),
              const SizedBox(width: 12),
              _StatCard(label:'Classes', value:'4',
                  icon: Icons.category_rounded),
            ]).animate().fadeIn(delay: 200.ms, duration: 600.ms).slideY(begin: 0.1),

            const SizedBox(height: 32),

            // ── Model status ──
            FutureBuilder(
              future: getSession(),
              builder: (context, snapshot) {
                final ok  = snapshot.hasData;
                final err = snapshot.hasError;
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal:16, vertical:12),
                  decoration: BoxDecoration(
                    color: (ok?kPass:kFail).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: (ok?kPass:kFail).withValues(alpha: 0.5))),
                  child: Row(children: [
                    Icon(ok ? Icons.check_circle_rounded : Icons.error_rounded,
                        color: ok?kPass:kFail, size: 20),
                    const SizedBox(width: 12),
                    Text(
                      ok  ? 'Analysis Engine Ready'
                          : err ? 'Engine failed to load' : 'Loading engine...',
                      style: TextStyle(color: ok?kPass:kFail,
                          fontWeight: FontWeight.w600, fontSize: 14)),
                  ]),
                ).animate().fadeIn(delay: 400.ms, duration: 600.ms);
              },
            ),

            const SizedBox(height: 24),

            // ── Defect class legend ──
            Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Defect Classes', style: TextStyle(fontSize:14,
                    fontWeight: FontWeight.w600, color: kTextPrimary)),
                const SizedBox(height: 12),
                ...classNames.map((name) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Container(width:12, height:12,
                      decoration: BoxDecoration(color: defectColors[name],
                          borderRadius: BorderRadius.circular(3))),
                    const SizedBox(width: 10),
                    Text(name.replaceAll('_',' '), style: const TextStyle(
                        fontSize:13, fontFamily:'monospace', color: kTextPrimary)),
                  ]))),
              ]),
            )).animate().fadeIn(delay: 400.ms, duration: 600.ms).slideY(begin: 0.1),

            const Spacer(),

            // ── Scan button ──
            Container(
              width: double.infinity,
              height: 56,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: const LinearGradient(
                  colors: [Color(0xFF3B82F6), Color(0xFF6366F1)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF3B82F6).withValues(alpha: 0.35),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: ElevatedButton(
                onPressed: _showPickerSheet,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  padding: EdgeInsets.zero,
                ),
                child: const Row(mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.document_scanner_rounded, size: 22),
                    SizedBox(width: 10),
                    Text('Start Inspection',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                  ]),
              ),
            ).animate().fadeIn(delay: 600.ms, duration: 600.ms).slideY(begin: 0.2),

            const SizedBox(height: 16),
          ]),
        ),
      ),
    );
  }
}

// ── Source card ────────────────────────────────────────────────────────────

class _SourceCard extends StatelessWidget {
  final IconData icon; final String label;
  final Color color; final VoidCallback onTap;
  const _SourceCard({required this.icon, required this.label,
      required this.color, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
    color: color.withValues(alpha: 0.1),
    borderRadius: BorderRadius.circular(16),
    child: InkWell(borderRadius: BorderRadius.circular(16), onTap: onTap,
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(children: [
          Icon(icon, color: color, size: 36),
          const SizedBox(height: 10),
          Text(label, style: TextStyle(color: color,
              fontWeight: FontWeight.w600, fontSize: 14)),
        ]))));
}

// ── Stat card ──────────────────────────────────────────────────────────────

class _StatCard extends StatelessWidget {
  final String label, value; final IconData icon;
  const _StatCard({required this.label, required this.value, required this.icon});
  @override
  Widget build(BuildContext context) => Expanded(child: Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: kBgDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kBorder.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ]),
    child: Column(children: [
      Icon(icon, color: const Color(0xFF3B82F6), size: 24),
      const SizedBox(height: 12),
      Text(value, style: const TextStyle(fontSize:18, fontWeight: FontWeight.w900,
          color: kTextPrimary, fontFamily:'monospace', letterSpacing: 0.5)),
      const SizedBox(height: 4),
      Text(label, style: const TextStyle(fontSize:11, color: kTextSecondary, fontWeight: FontWeight.w500)),
    ])));
}
