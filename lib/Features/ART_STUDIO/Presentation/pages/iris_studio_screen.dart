import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_gap/flutter_gap.dart';
import 'package:flutter_svg/svg.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:iris_designer/Core/Config/Theme.dart';
import 'package:iris_designer/Core/Services/hive_service.dart';
import 'package:iris_designer/Core/Shared/Widgets/global_custom_navbar.dart';
import 'package:iris_designer/Core/Utils/toast_service.dart';
import 'package:iris_designer/Features/ART_STUDIO/Presentation/views/case1_view.dart';
import 'package:iris_designer/Features/ART_STUDIO/Presentation/views/case2_view.dart';
import 'package:iris_designer/Features/ART_STUDIO/Presentation/views/case3_view.dart';
import 'package:iris_designer/Features/ART_STUDIO/Presentation/views/case4_view.dart';
import 'package:iris_designer/Features/ART_STUDIO/Presentation/views/case5_view.dart';
import 'package:iris_designer/Features/ART_STUDIO/Presentation/views/case6_view.dart';
import 'package:iris_designer/Features/ART_STUDIO/Presentation/widgets/iris_placeholder.dart';
import 'package:iris_designer/Features/ONBOARDING/Domain/entities/client_session.dart';

class ArtStudioScreen extends StatefulWidget {
  final ClientSession session;
  final List<String> irisImages;
  final List<String>? fullGalleryImages;

  const ArtStudioScreen({super.key, required this.irisImages, required this.session, this.fullGalleryImages});

  @override
  State<ArtStudioScreen> createState() => _ArtStudioScreenState();
}

class _ArtStudioScreenState extends State<ArtStudioScreen> {
  int _currentTabIndex = 0;
  Map<String, dynamic>? _generationConfig;

  void _switchToPhotopea(Map<String, dynamic> config) {
    setState(() {
      _generationConfig = config;
      _currentTabIndex = 1; // Switch to Preview Tab
    });
  }

  void _backToEditor() {
    setState(() => _currentTabIndex = 0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F1116),
      appBar: CustomNavBar(
        title: 'Iris Designer',
        onArrowPressed: () {
          if (_currentTabIndex == 1) {
            _backToEditor();
          } else {
            final List<String> imagesToReturn = widget.fullGalleryImages ?? widget.irisImages;
            context.goNamed('image-prep-2', extra: {'session': widget.session, 'imageUrls': imagesToReturn});
          }
        },
        subtitle: widget.session.clientName,
        helpDialogNum: '5',
      ),
      body: Column(
        children: [
          _buildTabHeader(),
          Expanded(
            child: IndexedStack(
              index: _currentTabIndex,
              children: [
                // TAB 1: STUDIO EDITOR
                StudioEditorTab(
                  session: widget.session,
                  irisImages: widget.irisImages,
                  onGenerateRequest: _switchToPhotopea,
                ),
                // TAB 2: UNIFIED PREVIEW (Windows/Mac/Linux)
                _generationConfig != null
                    ? PhotopeaPreviewTab(config: _generationConfig!, onReset: _backToEditor)
                    : const Center(child: CircularProgressIndicator()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ✅ UPDATED: Tab Header with Underlines and Transparent Background
  Widget _buildTabHeader() {
    return Container(
      height: 50,
      width: double.infinity,
      color: const Color(0xFF0F1116), // Match Screen Background
      child: Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildTabBtn("Studio", 0),
            const Gap(40), // Spacing between tabs
            _buildTabBtn("Preview & Print", 1),
          ],
        ),
      ),
    );
  }

  // ✅ UPDATED: Tab Button with Blue Text, Underline, and Lock Icon
  Widget _buildTabBtn(String label, int index) {
    final bool isActive = _currentTabIndex == index;
    // Lock the second tab (index 1) if config is null
    final bool isLocked = index == 1 && _generationConfig == null;

    return GestureDetector(
      onTap: () {
        if (isLocked) {
          ToastService.showError(context, title: "Locked", message: "Please configure and generate your art first.");
          return;
        }
        setState(() => _currentTabIndex = index);
      },
      child: Container(
        padding: const EdgeInsets.only(bottom: 8), // Space for the underline
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isActive ? AppColors.primaryBlue : Colors.transparent,
              width: 2, // Line thickness
            ),
          ),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: GoogleFonts.poppins(
                color: isActive ? AppColors.primaryBlue : Colors.grey,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                fontSize: 16,
              ),
            ),
            if (isLocked) ...[
              const Gap(8),
              const Icon(Icons.lock_outline, size: 14, color: Colors.grey),
            ],
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// TAB 1: STUDIO EDITOR
// ============================================================================
class StudioEditorTab extends StatefulWidget {
  final ClientSession session;
  final List<String> irisImages;
  final Function(Map<String, dynamic>) onGenerateRequest;

  const StudioEditorTab({super.key, required this.session, required this.irisImages, required this.onGenerateRequest});

  @override
  State<StudioEditorTab> createState() => _StudioEditorTabState();
}

class _StudioEditorTabState extends State<StudioEditorTab> {
  String selectedEffect = 'Pure';
  String? selectedSize;
  /// Images currently on the canvas. Empty by default; user adds via drag-and-drop.
  List<String> _canvasImagePaths = [];

  @override
  void initState() {
    super.initState();
    _restoreStudioState();
  }

  @override
  void didUpdateWidget(covariant StudioEditorTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.irisImages != widget.irisImages) {
      final available = widget.irisImages.toSet();
      final kept = _canvasImagePaths.where((p) => available.contains(p)).toList();
      if (kept.length != _canvasImagePaths.length) {
        setState(() => _canvasImagePaths = kept);
        _persistStudioState();
      }
    }
  }

  void _restoreStudioState() {
    final stored = HiveService.getStudioState(widget.session.id);
    if (stored.isEmpty) return;
    final available = widget.irisImages.toSet();
    setState(() {
      final e = stored['effect']?.toString();
      if (e != null && e.isNotEmpty) selectedEffect = e;
      final s = stored['size']?.toString();
      if (s != null && s.isNotEmpty) selectedSize = s;
      final paths = stored['canvasImagePaths'];
      if (paths is List) {
        _canvasImagePaths = paths
            .map((e) => e?.toString() ?? '')
            .where((p) => p.isNotEmpty && available.contains(p))
            .toList();
      }
    });
  }

  void _persistStudioState() {
    HiveService.saveStudioState(
      widget.session.id,
      effect: selectedEffect,
      size: selectedSize,
      canvasImagePaths: _canvasImagePaths,
    );
  }

  /// Parse "60x60" -> (60,60), "20x40" -> (20,40), "40" (round) -> (40,40). Used for canvas aspect ratio.
  (double, double)? _parseLayoutSize(String? s) {
    if (s == null || s.isEmpty) return null;
    final parts = s.split('x');
    if (parts.length == 2) {
      final w = double.tryParse(parts[0].trim());
      final h = double.tryParse(parts[1].trim());
      if (w != null && h != null && w > 0 && h > 0) return (w, h);
    }
    final single = double.tryParse(s.trim());
    if (single != null && single > 0) return (single, single);
    return null;
  }

  final List<Map<String, dynamic>> soloEffects = [
    {'name': 'Pure', 'color': Colors.blue}, {'name': 'Halo', 'color': Colors.amber},
    {'name': 'Dust', 'color': Colors.grey}, {'name': 'Sun', 'color': Colors.orange},
    {'name': 'Explosion', 'color': Colors.red},
  ];

  final List<Map<String, dynamic>> duoEffects = [
    {'name': 'Fusion', 'color': Colors.purpleAccent}, 
    {'name': 'Collision', 'color': Colors.redAccent},
    {'name': 'Balance', 'color': Colors.tealAccent},
    {'name': 'Binary', 'color': Colors.cyanAccent},
    {'name': 'Eclipse', 'color': Colors.indigoAccent},
  ];

  // ✅ SIZES DATA (Kept exactly as requested)
  final List<String> sizesCol = ['20x40', '20x60', '20x80', '20x100', '30x90', '30x120', '40x80', '40x120'];
  final List<String> sizesRow = ['40x20', '60x20', '80x20', '100x20', '90x30', '120x30', '80x40', '120x40'];
  final List<String> sizesSquare = ['20x20', '30x30', '40x40', '50x50', '60x60', '70x70', '80x80', '90x90', '100x100'];
  final List<String> sizesRound = ['40', '50', '60', '80', '100'];
  final List<String> sizesRect = ['40x60', '50x80', '60x90', '80x120', '100x150'];

  List<DropdownMenuItem<String>> _buildGroupedItems() {
    List<DropdownMenuItem<String>> items = [];
    
    void addSection(String title, List<String> data) {
      items.add(
        DropdownMenuItem<String>(
          value: "HEADER_$title", 
          enabled: false, 
          child: Text(
            title, 
            style: GoogleFonts.poppins(
              color: Colors.blueAccent, 
              fontWeight: FontWeight.w700, 
              fontSize: 12,
              letterSpacing: 1.2
            )
          ),
        )
      );
      for (var size in data) {
        items.add(
          DropdownMenuItem<String>(
            value: size,
            child: Padding(
              padding: const EdgeInsets.only(left: 12.0),
              child: Text(size, style: GoogleFonts.poppins(color: Colors.white, fontSize: 13)),
            ),
          )
        );
      }
    }

    if (widget.irisImages.length == 1) {
      addSection("SQUARE", sizesSquare);
    } else {
      addSection("SQUARE", sizesSquare);
      addSection("COLUMN", sizesCol);
      addSection("ROW", sizesRow);
      addSection("RECTANGLE", sizesRect);
      addSection("ROUND", sizesRound);
    }
    return items;
  }

  static const double _thumbSize = 100;
  static const double _maxCanvas = 480;

  @override
  Widget build(BuildContext context) {
    final bool isTwoIrises = _canvasImagePaths.length >= 2;

    return Row(
      children: [
        // Column 1: SOLO EFFECTS only
        Container(
          width: 200,
          decoration: const BoxDecoration(border: Border(right: BorderSide(color: Colors.white10))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                "SOLO EFFECTS",
                style: GoogleFonts.poppins(
                  color: Colors.white54,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
              const Gap(8),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: soloEffects.length,
                  separatorBuilder: (_, __) => const Gap(12),
                  itemBuilder: (context, index) {
                    final effect = soloEffects[index];
                    final bool isSelected = selectedEffect == effect['name'];
                    return GestureDetector(
                      onTap: () {
                        setState(() => selectedEffect = effect['name']);
                        _persistStudioState();
                      },
                      child: Column(
                        children: [
                          Container(
                            width: 168,
                            height: 168,
                            decoration: BoxDecoration(
                              color: (effect['color'] as Color).withOpacity(0.2),
                              borderRadius: BorderRadius.circular(8),
                              border: isSelected ? Border.all(color: Colors.blueAccent, width: 2) : null,
                            ),
                            child: Icon(Icons.blur_on, color: effect['color'], size: 36),
                          ),
                          const Gap(6),
                          Text(
                            effect['name'].toUpperCase(),
                            style: GoogleFonts.poppins(color: isSelected ? Colors.blueAccent : Colors.grey, fontSize: 12),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        // Column 2: IMAGES (right of SOLO EFFECTS), fully visible
        Container(
          width: 200,
          decoration: const BoxDecoration(border: Border(right: BorderSide(color: Colors.white10))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                "IMAGES",
                style: GoogleFonts.poppins(
                  color: Colors.white54,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
              const Gap(8),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  itemCount: widget.irisImages.length,
                  separatorBuilder: (_, __) => const Gap(12),
                  itemBuilder: (context, index) {
                    final path = widget.irisImages[index];
                    return _buildDraggableThumb(path);
                  },
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(32),
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildCanvas(),
                        const Gap(16),
                        Text(
                          "SELECTED EFFECT: ${selectedEffect.toUpperCase()}",
                          style: GoogleFonts.poppins(
                            color: Colors.white70,
                            fontSize: 14,
                            letterSpacing: 2.0,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (isTwoIrises) ...[
                          const Gap(16),
                          Text(
                            "DUO EFFECTS",
                            style: GoogleFonts.poppins(
                              color: Colors.white54,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const Gap(12),
                          SizedBox(
                            height: 200,
                            child: Center(
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                shrinkWrap: true,
                                itemCount: duoEffects.length,
                                separatorBuilder: (_, __) => const Gap(16),
                                itemBuilder: (context, index) {
                                  final item = duoEffects[index];
                                  final bool isSelected = item['name'] == selectedEffect;
                                  return GestureDetector(
                                    onTap: () {
                                      setState(() => selectedEffect = item['name']);
                                      _persistStudioState();
                                    },
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 160,
                                          height: 160,
                                          decoration: BoxDecoration(
                                            color: (item['color'] as Color).withOpacity(0.2),
                                            borderRadius: BorderRadius.circular(12),
                                            border: isSelected
                                                ? Border.all(color: Colors.blueAccent, width: 2)
                                                : Border.all(color: Colors.transparent),
                                          ),
                                          child: Center(
                                            child: Icon(Icons.blur_on, color: item['color'], size: 36),
                                          ),
                                        ),
                                        const Gap(8),
                                        Text(
                                          item['name'].toUpperCase(),
                                          style: GoogleFonts.poppins(
                                            fontSize: 11,
                                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w400,
                                            color: isSelected ? Colors.blueAccent : Colors.grey,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 16,
                right: 24,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      height: 56,
                      width: 220,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedSize,
                          hint: Text("Layout & Size", style: GoogleFonts.poppins(color: Colors.grey, fontSize: 14)),
                          dropdownColor: const Color(0xFF1E293B),
                          icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white70),
                          isExpanded: true,
                          items: _buildGroupedItems(),
                          onChanged: (val) {
                            if (val != null && !val.startsWith('HEADER_')) {
                              setState(() => selectedSize = val);
                              _persistStudioState();
                            }
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDraggableThumb(String path) {
    return Draggable<String>(
      data: path,
      feedback: Material(
        elevation: 8,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: _thumbSize,
          height: _thumbSize,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(File(path), fit: BoxFit.contain),
          ),
        ),
      ),
      childWhenDragging: Opacity(
        opacity: 0.4,
        child: _thumbBox(path),
      ),
      child: _thumbBox(path),
    );
  }

  Widget _thumbBox(String path) {
    return Container(
      width: double.infinity,
      height: _thumbSize,
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(path),
          fit: BoxFit.contain,
          width: _thumbSize,
          height: _thumbSize,
        ),
      ),
    );
  }

  Widget _buildCanvas() {
    final parsed = _parseLayoutSize(selectedSize);
    final aspect = parsed != null ? parsed.$1 / parsed.$2 : 1.0;
    double w = _maxCanvas;
    double h = w / aspect;
    if (h > _maxCanvas) {
      h = _maxCanvas;
      w = h * aspect;
    }

    return DragTarget<String>(
      onAcceptWithDetails: (d) {
        setState(() {
          if (_canvasImagePaths.length < 2) {
            _canvasImagePaths = List<String>.from(_canvasImagePaths)..add(d.data);
          } else {
            _canvasImagePaths = [_canvasImagePaths[0], d.data];
          }
        });
        _persistStudioState();
      },
      builder: (context, candidateData, rejectedData) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: candidateData.isNotEmpty ? Colors.blueAccent : Colors.white12,
              width: candidateData.isNotEmpty ? 2 : 1,
            ),
          ),
          child: _buildCanvasContent(w, h),
        );
      },
    );
  }

  Widget _buildCanvasContent(double w, double h) {
    if (_canvasImagePaths.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_photo_alternate, color: Colors.white24, size: 48),
            const Gap(8),
            Text(
              "Drag images here",
              style: GoogleFonts.poppins(color: Colors.white38, fontSize: 14),
            ),
          ],
        ),
      );
    }
    final isDuo = _canvasImagePaths.length >= 2;
    if (!isDuo) {
      return Center(
        child: IrisPlaceholder(
          size: (w * 0.45).clamp(80.0, 220.0),
          imagePath: _canvasImagePaths.first,
        ),
      );
    }
    final slotSize = (w * 0.42).clamp(60.0, 180.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 12,
          right: 12,
          width: slotSize,
          height: slotSize,
          child: IrisPlaceholder(size: slotSize, imagePath: _canvasImagePaths[0]),
        ),
        Positioned(
          bottom: 12,
          left: 12,
          width: slotSize,
          height: slotSize,
          child: IrisPlaceholder(size: slotSize, imagePath: _canvasImagePaths[1]),
        ),
      ],
    );
  }
}


// ============================================================================
// TAB 2: PREVIEW & PRINT — Final images only, Save / Print
// ============================================================================

class PhotopeaPreviewTab extends StatelessWidget {
  final Map<String, dynamic> config;
  final VoidCallback onReset;

  const PhotopeaPreviewTab({
    super.key,
    required this.config,
    required this.onReset,
  });

  List<Uint8List> _decodeImages() {
    final raw = config['images'];
    if (raw == null || raw is! List) return [];
    final out = <Uint8List>[];
    for (final e in raw) {
      final b64 = e?.toString();
      if (b64 == null || b64.isEmpty) continue;
      try {
        out.add(base64Decode(b64));
      } catch (_) {}
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final images = _decodeImages();
    return Container(
      color: const Color(0xFF0F1116),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Center(
              child: images.isEmpty
                  ? Text(
                      'No images to display.',
                      style: GoogleFonts.poppins(color: Colors.white54, fontSize: 16),
                    )
                  : images.length == 1
                      ? _buildSingleImage(images.single)
                      : _buildImageGrid(images),
            ),
          ),
          const Gap(24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _SavePrintButton(
                icon: Icons.save_alt,
                label: 'Save',
                onPressed: () => _handleSave(context, images),
              ),
              const Gap(16),
              _SavePrintButton(
                icon: Icons.print,
                label: 'Print',
                onPressed: () => _handlePrint(context, images),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSingleImage(Uint8List bytes) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 560),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, color: Colors.white24, size: 64),
        ),
      ),
    );
  }

  Widget _buildImageGrid(List<Uint8List> images) {
    return GridView.builder(
      shrinkWrap: true,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
        childAspectRatio: 1,
      ),
      itemCount: images.length,
      itemBuilder: (context, i) {
        return Container(
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              images[i],
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, color: Colors.white24, size: 48),
            ),
          ),
        );
      },
    );
  }

  Future<void> _handleSave(BuildContext context, List<Uint8List> images) async {
    if (images.isEmpty) {
      ToastService.showError(context, title: 'No images', message: 'Nothing to save.');
      return;
    }
    try {
      final dir = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose folder to save images');
      if (dir == null || !context.mounted) return;
      for (int i = 0; i < images.length; i++) {
        final name = images.length == 1 ? 'iris_export.png' : 'iris_export_${i + 1}.png';
        final file = File('$dir/$name');
        await file.writeAsBytes(images[i]);
      }
      if (!context.mounted) return;
      ToastService.showSuccess(
        context,
        title: 'Saved',
        message: images.length == 1 ? 'Image saved.' : '${images.length} images saved.',
      );
    } catch (e) {
      if (!context.mounted) return;
      ToastService.showError(context, title: 'Save failed', message: e.toString());
    }
  }

  Future<void> _handlePrint(BuildContext context, List<Uint8List> images) async {
    if (images.isEmpty) {
      ToastService.showError(context, title: 'No images', message: 'Nothing to print.');
      return;
    }
    try {
      final pdf = pw.Document();
      for (final bytes in images) {
        final img = pw.MemoryImage(bytes);
        pdf.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            build: (pw.Context ctx) => pw.Center(child: pw.Image(img, fit: pw.BoxFit.contain)),
          ),
        );
      }
      await Printing.layoutPdf(onLayout: (_) => pdf.save());
    } catch (e) {
      if (!context.mounted) return;
      ToastService.showError(context, title: 'Print failed', message: e.toString());
    }
  }
}

class _SavePrintButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const _SavePrintButton({required this.icon, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 20, color: AppColors.primaryBlue),
      label: Text(
        label,
        style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.primaryBlue),
      ),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
        side: const BorderSide(color: AppColors.primaryBlue),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}