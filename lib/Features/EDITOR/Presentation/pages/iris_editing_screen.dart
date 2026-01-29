import 'dart:async';
import 'dart:io';
import 'package:dotted_border/dotted_border.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_gap/flutter_gap.dart';
import 'package:flutter_svg/svg.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:iris_designer/Core/Services/hive_service.dart';
import 'package:iris_designer/Core/Services/openai_image_service.dart';
import 'package:iris_designer/Core/Shared/Widgets/global_custom_navbar.dart';
import 'package:iris_designer/Core/Shared/Widgets/global_submit_button_widget.dart';
import 'package:iris_designer/Core/Utils/toast_service.dart';
import 'package:iris_designer/Features/EDITOR/Domain/entities/circling_edit.dart';
import 'package:iris_designer/Features/EDITOR/Domain/entities/iris_image.dart';
import 'package:iris_designer/Features/EDITOR/Presentation/views/circling_view.dart';
import 'package:iris_designer/Features/ONBOARDING/Domain/entities/client_session.dart';
import 'package:iris_designer/Features/PROJECT_HUB/Presentation/bloc/project_hub_bloc.dart';
import 'package:iris_designer/Features/PROJECT_HUB/Presentation/widgets/client_info_card.dart';
import 'package:iris_designer/Features/PROJECT_HUB/Presentation/widgets/status_chip_widget.dart';
import 'package:iris_designer/Features/ART_STUDIO/Presentation/pages/iris_studio_screen.dart'
    show StudioEditorTab, PhotopeaPreviewTab;
import 'package:iris_designer/Core/Config/Theme.dart';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

class IrisEditingScreen extends StatefulWidget {
  final ClientSession session;
  final List<String> imageUrls;

  const IrisEditingScreen({
    super.key,
    required this.imageUrls,
    required this.session,
  });

  @override
  State<IrisEditingScreen> createState() => _IrisEditingScreenState();
}

class _IrisEditingScreenState extends State<IrisEditingScreen> {
  late List<IrisImage> _projectImages;
  int _selectedImageIndex = 0;
  int _currentStep = 0;
  List<String> _droppedFinalImages = [];
  List<String> _generatedImagePaths = [];
  bool _isGenerating = false;
  final OpenAIImageService _openAiService = OpenAIImageService();

  Map<String, dynamic>? _studioGenerationConfig;
  int _studioTabIndex = 0;
  List<String> _nextTabImagePaths = [];

  double _outerRadiusVal = 0.5;
  double _ovalRatio = 1.0;
  Offset _circleOffset = Offset.zero;

  static const int _cropDebounceMs = 500;
  Timer? _cropDebounce;

  @override
  void initState() {
    super.initState();
    _projectImages = widget.imageUrls.map((path) {
      return IrisImage(
        id: UniqueKey().toString(),
        imagePath: path,
      );
    }).toList();
    _restoreCirclingEditFor(_projectImages.first.imagePath);
  }

  @override
  void dispose() {
    _cancelCropDebounce();
    super.dispose();
  }

  void _saveCurrentCirclingEdit(String imagePath) {
    final edit = CirclingEdit(
      outerRadius: _outerRadiusVal,
      ovalRatio: _ovalRatio,
      offsetDx: _circleOffset.dx,
      offsetDy: _circleOffset.dy,
    );
    HiveService.saveCirclingEdit(imagePath, edit);
  }

  void _restoreCirclingEditFor(String imagePath) {
    final edit = HiveService.getCirclingEdit(imagePath);
    if (edit != null) {
      _outerRadiusVal = edit.outerRadius;
      _ovalRatio = edit.ovalRatio;
      _circleOffset = edit.offset;
    }
  }

  Future<void> _navigateBack() async {
    final bool shouldLeave =
        await showDialog<bool>(
          context: context,
          builder: (BuildContext context) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F2937),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: const Text(
                "Leave session",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              content: const Text(
                "Your progress will be lost. Go to new client or session?",
                style: TextStyle(color: Colors.grey, height: 1.5),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text(
                    "Cancel",
                    style: TextStyle(color: Colors.grey),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text("Leave"),
                ),
              ],
            );
          },
        ) ??
        false;

    if (shouldLeave) {
      _cancelCropDebounce();
      if (!mounted) return;
      context.goNamed('client-intake');
    }
  }

  void _scheduleCrop() {
    _cropDebounce?.cancel();
    _cropDebounce = Timer(const Duration(milliseconds: _cropDebounceMs), () {
      _cropDebounce = null;
      if (mounted) _cropAndSaveIris(silent: true);
    });
  }

  void _cancelCropDebounce() {
    _cropDebounce?.cancel();
    _cropDebounce = null;
  }

  // ✅ UPDATED: High Quality Crop
  Future<void> _cropAndSaveIris({bool silent = false}) async {
    try {
      final Completer<ui.Image> completer = Completer();
      final ImageProvider provider = FileImage(File(_activeImage.imagePath));

      provider
          .resolve(const ImageConfiguration())
          .addListener(
            ImageStreamListener((ImageInfo info, bool _) {
              completer.complete(info.image);
            }),
          );

      final ui.Image image = await completer.future;

      // ✅ Use Actual Image Dimensions (e.g., 2000x2000)
      final double width = image.width.toDouble();
      final double height = image.height.toDouble();

      final Offset center = Offset(
        (width / 2) + ((width / 2) * _circleOffset.dx),
        (height / 2) + ((height / 2) * _circleOffset.dy),
      );

      final double shortestSide = width < height ? width : height;
      final double baseRadius = shortestSide / 2;

      final double outerWidth = baseRadius * _outerRadiusVal * 2;
      final double outerHeight = outerWidth * _ovalRatio;

      final Rect outerRect = Rect.fromCenter(
        center: center,
        width: outerWidth,
        height: outerHeight,
      );

      final double cropSize = outerWidth > outerHeight
          ? outerWidth
          : outerHeight;

      final ui.PictureRecorder recorder = ui.PictureRecorder();
      final Canvas canvas = Canvas(recorder);

      final double shiftX = (cropSize / 2) - center.dx;
      final double shiftY = (cropSize / 2) - center.dy;
      canvas.translate(shiftX, shiftY);

      final Path maskPath = Path()..addOval(outerRect);
      canvas.clipPath(maskPath);
      canvas.drawImage(image, Offset.zero, Paint());

      final ui.Picture picture = recorder.endRecording();

      // ✅ Save at Full Resolution
      final ui.Image processedImage = await picture.toImage(
        cropSize.toInt(),
        cropSize.toInt(),
      );
      final ByteData? pngBytes = await processedImage.toByteData(
        format: ui.ImageByteFormat.png,
      );

      if (pngBytes != null) {
        final directory = await getTemporaryDirectory();
        final String newPath =
            '${directory.path}/cropped_${DateTime.now().millisecondsSinceEpoch}.png';
        final File newFile = File(newPath);
        await newFile.writeAsBytes(pngBytes.buffer.asUint8List());

        setState(() {
          IrisImage updatedImg = _activeImage.copyWith(
            croppedPath: newPath,
            isCirclingDone: true,
          );
          _projectImages[_selectedImageIndex] = updatedImg;
          // Stay on Circling so user can crop remaining images; original imagePath is never changed
        });
        _persistFinalImages();

        if (!silent && mounted) {
          ToastService.showSuccess(
            context,
            title: "Success",
            message: "Iris extracted (Full Quality)",
          );
        }
      }
    } catch (e) {
      debugPrint("Error cropping: $e");
    }
  }

  void _resetSelection() {
    _cancelCropDebounce();
    HiveService.clearCirclingEdit(_activeImage.imagePath);
    setState(() {
      _projectImages[_selectedImageIndex] = _projectImages[_selectedImageIndex]
          .copyWith(clearCroppedPath: true, isCirclingDone: false);
      _outerRadiusVal = 0.5;
      _ovalRatio = 1.0;
      _circleOffset = Offset.zero;

      ToastService.showSuccess(
        context,
        title: "Reset",
        message: "Selection reverted. Original image kept.",
      );
    });
  }

  IrisImage get _activeImage => _projectImages[_selectedImageIndex];
  bool get _allImagesDone =>
      _projectImages.isNotEmpty &&
      _projectImages.every((img) => img.isCirclingDone);
  List<IrisImage> get _finalImages =>
      _projectImages.where((img) => img.isCirclingDone).toList();

  List<String> get _finalImagePaths {
    final fromFinals = _finalImages
        .where((e) => e.croppedPath != null)
        .map((e) => e.croppedPath!)
        .toList();
    final fromHive = HiveService.getFinalImages(widget.session.id);
    final combined = <String>[];
    for (final p in fromFinals) {
      if (!combined.contains(p)) combined.add(p);
    }
    for (final p in fromHive) {
      if (!combined.contains(p)) combined.add(p);
    }
    return combined;
  }

  Future<void> _switchImage(int index) async {
    final oldPath = _activeImage.imagePath;
    _saveCurrentCirclingEdit(oldPath);
    _cancelCropDebounce();
    await _cropAndSaveIris(silent: true);

    if (!mounted) return;
    setState(() {
      _selectedImageIndex = index;
      _currentStep = 0;
      _outerRadiusVal = 0.5;
      _ovalRatio = 1.0;
      _circleOffset = Offset.zero;
    });

    final newPath = _projectImages[index].imagePath;
    final saved = HiveService.getCirclingEdit(newPath);
    if (saved != null && mounted) {
      setState(() {
        _outerRadiusVal = saved.outerRadius;
        _ovalRatio = saved.ovalRatio;
        _circleOffset = saved.offset;
      });
    }
  }

  void _persistFinalImages() {
    final paths = _finalImages
        .where((e) => e.croppedPath != null)
        .map((e) => e.croppedPath!)
        .toList();
    if (paths.isNotEmpty) {
      HiveService.saveFinalImages(widget.session.id, paths);
    }
  }

  Future<void> _pickImage(BuildContext context) async {
    try {
      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png'],
        allowMultiple: false,
      );
      if (result != null && result.files.single.path != null) {
        final String filePath = result.files.single.path!;
        if (_projectImages.length >= 6) {
          if (mounted) {
            ToastService.showError(
              context,
              title: "Limit Reached",
              message: "Max 6 images.",
            );
          }
          return;
        }
        if (mounted) {
          setState(() {
            _projectImages.add(
              IrisImage(id: UniqueKey().toString(), imagePath: filePath),
            );
          });
          context.read<ProjectHubBloc>().add(
            UploadImageTriggered(
              projectId: widget.session.id,
              imagePath: filePath,
            ),
          );
          ToastService.showSuccess(
            context,
            title: "Image Added",
            message: "New iris added to queue.",
          );
        }
      }
    } on PlatformException catch (e) {
      if (context.mounted) {
        final isEntitlement = e.code.contains('ENTITLEMENT') ||
            (e.message?.toLowerCase().contains('entitlement') ?? false);
        ToastService.showError(
          context,
          title: "Could not open file picker",
          message: isEntitlement
              ? "File access permission is missing. Quit the app, run: flutter clean && flutter run -d macos, then try again."
              : (e.message ?? e.code),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF12151B),
      appBar: CustomNavBar(
        title: "Iris Editor ",
        subtitle: widget.session.clientName,
        onArrowPressed: _navigateBack,
        helpDialogNum: '3',
        leadingIcon: Icons.exit_to_app,
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: _currentStep == 0
          ? Opacity(
              opacity: _allImagesDone ? 1.0 : 0.5,
              child: SizedBox(
                width: 250,
                child: GlobalSubmitButtonWidget(
                  title: "Go create art",
                  icon: 'assets/Icons/brush.svg',
                  svgColor: Colors.white,
                  onPressed: () async {
                    _cancelCropDebounce();
                    await _cropAndSaveIris(silent: true);
                    if (!mounted) return;
                    if (!_allImagesDone) {
                      ToastService.showError(
                        context,
                        title: "Pending Images",
                        message:
                            "Please finish editing all images in the queue first.",
                      );
                      return;
                    }
                    _persistFinalImages();
                    HiveService.clearWorkspaceImages(widget.session.id);
                    setState(() {
                      _droppedFinalImages = [];
                      _currentStep = 1;
                    });
                  },
                ),
              ),
            )
          : null,
      body: Column(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: _currentStep >= 1 ? 1 : 3,
                  child: Column(
                    children: [
                      _buildStepHeader(),
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1A1F26),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white10),
                          ),
                          child: _buildEditorView(),
                        ),
                      ),
                      if (_currentStep == 0) _buildBottomControls(),
                    ],
                  ),
                ),
                if (_currentStep == 0) _buildqueue(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditorView() {
    switch (_currentStep) {
      case 0:
        return CirclingView(
          activeImage: _activeImage,
          outerRadius: _outerRadiusVal,
          ovalRatio: _ovalRatio,
          centerOffset: _circleOffset,
          onPanUpdate: (delta) {
            setState(() => _circleOffset += delta);
            _saveCurrentCirclingEdit(_activeImage.imagePath);
            _scheduleCrop();
          },
          onRadiusChange: (newRadius) {
            setState(() => _outerRadiusVal = newRadius);
            _saveCurrentCirclingEdit(_activeImage.imagePath);
            _scheduleCrop();
          },
        );
      case 1:
        return _buildFinalImagesView();
      case 2:
        return _buildGeneratedView();
      case 3:
        return _buildNextTabContent();
      default:
        return const SizedBox();
    }
  }

  Widget _buildNextTabContent() {
    final config = _studioGenerationConfig;
    List<String> studioImages = _nextTabImagePaths.isNotEmpty
        ? _nextTabImagePaths
        : HiveService.getNextTabImages(widget.session.id);
    if (studioImages.isEmpty && _generatedImagePaths.isNotEmpty) {
      studioImages = List<String>.from(_generatedImagePaths);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStudioTabHeader(),
        Expanded(
          child: IndexedStack(
            index: _studioTabIndex,
            children: [
              StudioEditorTab(
                session: widget.session,
                irisImages: studioImages,
                onGenerateRequest: (c) {
                  setState(() {
                    _studioGenerationConfig = c;
                    _studioTabIndex = 1;
                  });
                },
              ),
              config != null
                  ? PhotopeaPreviewTab(
                      config: config,
                      onReset: () => setState(() => _studioTabIndex = 0),
                    )
                  : const Center(child: CircularProgressIndicator(color: Colors.blueAccent)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStudioTabHeader() {
    final isPreviewLocked = _studioGenerationConfig == null;
    return Container(
      height: 50,
      width: double.infinity,
      color: const Color(0xFF0F1116),
      child: Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildStudioTabBtn('Studio', 0, false),
            const Gap(40),
            _buildStudioTabBtn('Preview & Print', 1, isPreviewLocked),
          ],
        ),
      ),
    );
  }

  Widget _buildStudioTabBtn(String label, int index, bool isLocked) {
    final isActive = _studioTabIndex == index;
    return GestureDetector(
      onTap: () {
        if (isLocked) {
          ToastService.showError(
            context,
            title: 'Locked',
            message: 'Configure and generate your art first (Layout & Size → Show).',
          );
          return;
        }
        setState(() => _studioTabIndex = index);
      },
      child: Container(
        padding: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isActive ? AppColors.primaryBlue : Colors.transparent,
              width: 2,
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

  Widget _buildGeneratedView() {
    if (_isGenerating) {
      return const _GeneratedLoadingView();
    }
    if (_generatedImagePaths.isEmpty) {
      return const Center(
        child: Text(
          'No generated image.',
          style: TextStyle(color: Colors.white70),
        ),
      );
    }
    return _GeneratedResultView(
      imagePaths: _generatedImagePaths,
      session: widget.session,
      onNext: _onGeneratedNextPressed,
      onRegenerateImage: _regenerateGeneratedImageAt,
    );
  }

  void _onGeneratedNextPressed(List<String> exportedPaths) {
    HiveService.saveNextTabImages(widget.session.id, exportedPaths);
    setState(() {
      _nextTabImagePaths = exportedPaths;
      _currentStep = 3;
    });
  }

  Future<void> _regenerateGeneratedImageAt(int index) async {
    if (index < 0 || index >= _generatedImagePaths.length) return;
    final selectedPath = _generatedImagePaths[index];
    try {
      final newPath = await _openAiService.editIrisImage(selectedPath);
      if (!mounted) return;
      setState(() {
        _generatedImagePaths = [
          ..._generatedImagePaths.sublist(0, index),
          newPath,
          ..._generatedImagePaths.sublist(index + 1),
        ];
      });
      if (!mounted) return;
      ToastService.showSuccess(
        context,
        title: 'Regenerated',
        message: 'Selected image updated. Other images unchanged.',
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.showError(
        context,
        title: 'Regenerate failed',
        message: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  Widget _buildFinalImagesView() {
    final paths = _finalImagePaths;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 1,
          child: _buildFinalImagesLeftPanel(paths),
        ),
        Container(width: 1, color: Colors.white.withOpacity(0.1)),
        Expanded(
          flex: 1,
          child: _buildFinalImagesRightPanel(),
        ),
      ],
    );
  }

  Widget _buildFinalImagesLeftPanel(List<String> paths) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Image Prep',
                    style: GoogleFonts.poppins(
                      fontSize: 25,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Select assets for workspace',
                    style: GoogleFonts.poppins(fontSize: 16, color: Colors.grey),
                  ),
                ],
              ),
              const StatusChip(label: 'ACTIVE SESSION'),
            ],
          ),
          const Gap(32),
          ClientInfoCard(
            name: widget.session.clientName,
            email: widget.session.email,
            location: widget.session.country,
          ),
          const SizedBox(height: 32),
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Edited Images',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'DRAG TO WORKSPACE',
                style: TextStyle(fontSize: 15, color: Colors.grey),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(child: _buildFinalImagesGrid(paths)),
        ],
      ),
    );
  }

  Widget _buildFinalImagesGrid(List<String> paths) {
    if (paths.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.image_not_supported_outlined,
                size: 48, color: Colors.white24),
            const Gap(12),
            Text(
              'No final images yet.',
              style: GoogleFonts.poppins(
                fontSize: 14,
                color: Colors.white70,
              ),
            ),
            const Gap(4),
            Text(
              'Drag to adjust. Changes are saved automatically.',
              style: GoogleFonts.poppins(
                fontSize: 12,
                color: Colors.white38,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    return GridView.builder(
      itemCount: paths.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
        childAspectRatio: 1.0,
      ),
      itemBuilder: (context, index) {
        final path = paths[index];
        return Draggable<String>(
          data: path,
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 100,
              height: 100,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(path),
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.3,
            child: _buildFinalImageTile(path),
          ),
          child: GestureDetector(
            onTap: () {
              setState(() {
                if (!_droppedFinalImages.contains(path)) {
                  _droppedFinalImages = [..._droppedFinalImages, path];
                }
              });
            },
            child: _buildFinalImageTile(path),
          ),
        );
      },
    );
  }

  Widget _buildFinalImageTile(String path) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF2A3441),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(path),
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const Center(
            child: Icon(Icons.broken_image, color: Colors.white24),
          ),
        ),
      ),
    );
  }

  Widget _buildFinalImagesRightPanel() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Image Editing Workspace',
            style: GoogleFonts.poppins(
              fontSize: 25,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const Gap(8),
          Text(
            'Configure your final artwork parameters.',
            style: GoogleFonts.poppins(fontSize: 16, color: Colors.grey),
          ),
          const Gap(32),
          Expanded(child: _buildFinalImagesDropZone()),
          const Gap(24),
          _buildGenerateButton(),
        ],
      ),
    );
  }

  Widget _buildGenerateButton() {
    final list = _droppedFinalImages;
    final canGenerate = list.isNotEmpty && !_isGenerating;
    return SizedBox(
      width: double.infinity,
      child: Opacity(
        opacity: canGenerate ? 1.0 : 0.5,
        child: GlobalSubmitButtonWidget(
          icon: 'assets/Icons/brush.svg',
          svgColor: Colors.white,
          title: 'Generate',
          onPressed: () async {
            if (!canGenerate) {
              if (list.isEmpty) {
                ToastService.showError(
                  context,
                  title: 'No Images',
                  message:
                      'Drag or tap images from the left panel to add them to the workspace.',
                );
              }
              return;
            }
            _persistFinalImages();
            HiveService.saveWorkspaceImages(widget.session.id, list);
            setState(() {
              _isGenerating = true;
              _currentStep = 2;
            });
            try {
              final results = await _openAiService.editIrisImages(list);
              if (!mounted) return;
              setState(() {
                _generatedImagePaths = results;
                _isGenerating = false;
              });
              ToastService.showSuccess(
                context,
                title: 'Done',
                message: '${results.length} iris image(s) processed.',
              );
            } catch (e) {
              if (!mounted) return;
              setState(() => _isGenerating = false);
              ToastService.showError(
                context,
                title: 'OpenAI Error',
                message: e.toString().replaceFirst('Exception: ', ''),
              );
            }
          },
        ),
      ),
    );
  }

  Widget _buildFinalImagesDropZone() {
    return DragTarget<String>(
      onAcceptWithDetails: (details) {
        setState(() {
          final path = details.data;
          if (!_droppedFinalImages.contains(path)) {
            _droppedFinalImages = [..._droppedFinalImages, path];
          }
        });
      },
      onWillAcceptWithDetails: (_) => true,
      builder: (context, candidateData, rejectedData) {
        final isHovering = candidateData.isNotEmpty;
        return DottedBorder(
          color: isHovering ? Colors.blueAccent : Colors.white12,
          strokeWidth: 1.5,
          dashPattern: const [6, 6],
          borderType: BorderType.RRect,
          radius: const Radius.circular(16),
          child: Container(
            width: double.infinity,
            height: double.infinity,
            decoration: BoxDecoration(
              color: isHovering
                  ? Colors.blue.withOpacity(0.05)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: _droppedFinalImages.isEmpty
                ? _buildDropZoneEmptyState()
                : _buildDroppedImagesGrid(),
          ),
        );
      },
    );
  }

  Widget _buildDropZoneEmptyState() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: const BoxDecoration(
            color: Color(0xFF252A33),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.add_photo_alternate_outlined,
            size: 28,
            color: Color(0xFF9CA3AF),
          ),
        ),
        const Gap(16),
        Text(
          'Drag or tap images',
          style: GoogleFonts.poppins(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
        const Gap(8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            'Select multiple images from the left. Drag or tap to add to workspace. Generate sends all.',
            textAlign: TextAlign.center,
            style: GoogleFonts.poppins(
              fontSize: 12,
              color: Colors.grey,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDroppedImagesGrid() {
    final list = _droppedFinalImages;
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1,
      ),
      itemCount: list.length,
      itemBuilder: (context, index) {
        final path = list[index];
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.file(
                File(path),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Center(
                  child: Icon(Icons.broken_image, color: Colors.white24, size: 32),
                ),
              ),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: GestureDetector(
                onTap: () {
                  setState(() {
                    _droppedFinalImages = list.where((p) => p != path).toList();
                  });
                },
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close, size: 14, color: Colors.white),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBottomControls() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: Color(0xFF15191F),
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(16),
          bottomRight: Radius.circular(16),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSimpleSlider(
              label: "Outer",
              value: _outerRadiusVal,
              onChanged: (val) {
                setState(() => _outerRadiusVal = val);
                _saveCurrentCirclingEdit(_activeImage.imagePath);
                _scheduleCrop();
              },
            ),
          ),
          const Gap(16),
          Expanded(
            child: _buildSimpleSlider(
              label: "Shape",
              value: (_ovalRatio - 0.5),
              overrideDisplay: _ovalRatio == 1.0 ? "Circle" : "Oval",
              onChanged: (val) {
                setState(() => _ovalRatio = 0.5 + val);
                _saveCurrentCirclingEdit(_activeImage.imagePath);
                _scheduleCrop();
              },
            ),
          ),
          const Gap(16),
          TextButton.icon(
            onPressed: _resetSelection,
            icon: const Icon(Icons.refresh, color: Colors.grey, size: 20),
            label: const Text("Reset", style: TextStyle(color: Colors.grey)),
          ),
        ],
      ),
    );
  }

  Widget _buildSimpleSlider({
    required String label,
    required double value,
    required Function(double) onChanged,
    String? overrideDisplay,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF2A3441),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
              Text(
                overrideDisplay ?? "${(value * 100).toInt()}%",
                style: const TextStyle(color: Colors.blueAccent, fontSize: 12),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            ),
            child: Slider(
              value: value.clamp(0.0, 1.0),
              onChanged: onChanged,
              activeColor: Colors.blueAccent,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: Row(
        children: [
          _buildStepItem(0, 'Select Iris & Circuling', 'assets/Icons/view_finder_solid.svg'),
          const Gap(32),
          _buildStepItem(1, 'Images Workspace', 'assets/Icons/photo.svg'),
          const Gap(32),
          _buildStepItem(2, 'Refine Images & Generate', 'assets/Icons/sparkles_solid.svg'),
          const Gap(32),
          _buildStepItem(3, 'Art Effects & Finalize', 'assets/Icons/color_swatch_solid.svg'),
        ],
      ),
    );
  }

  Widget _buildStepItem(int index, String title, String iconpath) {
    final isActive = _currentStep == index;
    final hasAnyFinal = _projectImages.any((img) => img.isCirclingDone);
    final hasGenerated = _generatedImagePaths.isNotEmpty || _isGenerating;
    final isAccessible = index == 0 ||
        (index == 1 && hasAnyFinal) ||
        (index == 2 && hasGenerated) ||
        (index == 3 && hasGenerated);
    final color = isActive
        ? Colors.blueAccent
        : (isAccessible ? Colors.grey : Colors.white12);
    return InkWell(
      onTap: isAccessible
          ? () {
              if (index == 1) {
                _persistFinalImages();
                final restored = HiveService.getWorkspaceImages(widget.session.id);
                if (_droppedFinalImages.isEmpty && restored.isNotEmpty) {
                  _droppedFinalImages = restored;
                }
              }
              setState(() => _currentStep = index);
            }
          : null,
      child: Column(
        children: [
          Row(
            children: [
              SvgPicture.asset(
                iconpath,
                colorFilter: ColorFilter.mode(
                  isActive ? Colors.blueAccent : color,
                  BlendMode.srcIn,
                ),
                width: isActive ? 20 : 15,
                height: isActive ? 20 : 15,
              ),
              const Gap(8),
              Text(
                title,
                style: TextStyle(
                  color: isActive ? Colors.white : color,
                  fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
          const Gap(8),
          Container(
            height: 2,
            width: 200,
            color: isActive ? Colors.blueAccent : Colors.transparent,
          ),
        ],
      ),
    );
  }

  Container _buildqueue() {
    return Container(
      width: 280,
      color: const Color(0xFF181E28),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                "QUEUE",
                style: TextStyle(
                  color: Colors.grey,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.2,
                ),
              ),
              Text(
                "${_projectImages.where((i) => i.isCirclingDone).length}/${_projectImages.length} done",
                style: const TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
          ),
          const Gap(16),
          Expanded(
            child: ListView.separated(
              itemCount: _projectImages.length + 1,
              separatorBuilder: (_, __) => const Gap(12),
              itemBuilder: (context, index) {
                if (index == _projectImages.length) {
                  return InkWell(
                    onTap: () => _pickImage(context),
                    borderRadius: BorderRadius.circular(12),
                    child: DottedBorder(
                      color: const Color(0xFF687890),
                      strokeWidth: 2,
                      dashPattern: const [8, 4],
                      borderType: BorderType.RRect,
                      radius: const Radius.circular(12),
                      child: Container(
                        height: 100,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.02),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: const BoxDecoration(
                                color: Color(0xFF2A3441),
                                shape: BoxShape.circle,
                              ),
                              padding: const EdgeInsets.all(12),
                              child: const Icon(
                                Icons.cloud_upload_outlined,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                final img = _projectImages[index];
                final isSelected = index == _selectedImageIndex;
                final isDone = img.isCirclingDone;
                Color borderColor = isSelected
                    ? Colors.blueAccent
                    : (isDone ? Colors.green : Colors.transparent);
                Color badgeColor = isSelected
                    ? Colors.blueAccent
                    : (isDone ? Colors.green : Colors.grey.withOpacity(0.8));
                String badgeText = isSelected
                    ? "EDITING"
                    : (isDone ? "DONE" : "PENDING");
                return GestureDetector(
                  onTap: () => _switchImage(index),
                  child: Container(
                    height: 200,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: borderColor,
                        width: (isSelected || isDone) ? 2 : 0,
                      ),
                      borderRadius: BorderRadius.circular(8),
                      color: const Color(0xFF2A3441),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: ColorFiltered(
                            colorFilter: (!isSelected && !isDone)
                                ? const ColorFilter.mode(
                                    Colors.black54,
                                    BlendMode.darken,
                                  )
                                : const ColorFilter.mode(
                                    Colors.transparent,
                                    BlendMode.dst,
                                  ),
                            child: Image.file(
                              File(img.imagePath),
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                        Positioned(
                          top: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: badgeColor,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              badgeText,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 8,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _GeneratedLoadingView extends StatefulWidget {
  const _GeneratedLoadingView();

  @override
  State<_GeneratedLoadingView> createState() => _GeneratedLoadingViewState();
}

class _GeneratedLoadingViewState extends State<_GeneratedLoadingView>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _shimmer;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);

    _shimmer = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
    _pulse = Tween<double>(begin: 0.97, end: 1.03).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return Transform.scale(
            scale: _pulse.value,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 340),
              padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 56),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1F26),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white12, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.blueAccent.withOpacity(0.08),
                    blurRadius: 32,
                    spreadRadius: 0,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildShimmerCircle(),
                  const Gap(32),
                  Text(
                    'Processing your iris',
                    style: GoogleFonts.poppins(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  const Gap(8),
                  Text(
                    'Enhancing & isolating with AI…',
                    style: GoogleFonts.poppins(
                      fontSize: 14,
                      color: Colors.white54,
                    ),
                  ),
                  const Gap(24),
                  _buildShimmerBar(),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildShimmerCircle() {
    return SizedBox(
      width: 140,
      height: 140,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 140,
            height: 140,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF252A33),
            ),
          ),
          ClipOval(
            child: ShaderMask(
              blendMode: BlendMode.srcATop,
              shaderCallback: (bounds) {
                final t = _shimmer.value * 2 - 1;
                return LinearGradient(
                  begin: Alignment(t - 0.5, 0),
                  end: Alignment(t + 0.5, 0),
                  colors: const [
                    Color(0x001A1F26),
                    Color(0x5594A3B8),
                    Color(0x001A1F26),
                  ],
                ).createShader(bounds);
              },
              child: Container(
                width: 140,
                height: 140,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF2A3441),
                ),
              ),
            ),
          ),
          Container(
            width: 140,
            height: 140,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white12, width: 2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShimmerBar() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 6,
        width: 180,
        child: ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            final t = _shimmer.value * 2 - 1;
            return LinearGradient(
              begin: Alignment(t - 0.4, 0),
              end: Alignment(t + 0.4, 0),
              colors: const [
                Color(0x00252A33),
                Color(0x5594A3B8),
                Color(0x00252A33),
              ],
            ).createShader(bounds);
          },
          child: Container(
            height: 6,
            width: 180,
            decoration: BoxDecoration(
              color: const Color(0xFF252A33),
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ),
      ),
    );
  }
}

// Per-image edit state for Generated tab. Persisted to Hive per session.
class _GeneratedEditState {
  double brightness = 0;
  double exposure = 0;
  double contrast = 0;
  double saturation = 0;
  double vibrance = 0;
  double temperature = 0;
  double tint = 0;
  double clarity = 0;
  double tintStrength = 0.35;
  Color? tintColor;

  _GeneratedEditState copy() {
    final c = _GeneratedEditState();
    c.brightness = brightness;
    c.exposure = exposure;
    c.contrast = contrast;
    c.saturation = saturation;
    c.vibrance = vibrance;
    c.temperature = temperature;
    c.tint = tint;
    c.clarity = clarity;
    c.tintStrength = tintStrength;
    c.tintColor = tintColor;
    return c;
  }

  Map<String, dynamic> toJson() {
    return {
      'brightness': brightness,
      'exposure': exposure,
      'contrast': contrast,
      'saturation': saturation,
      'vibrance': vibrance,
      'temperature': temperature,
      'tint': tint,
      'clarity': clarity,
      'tintStrength': tintStrength,
      'preset': _presetToString(tintColor),
    };
  }

  static _GeneratedEditState fromJson(Map<String, dynamic>? m) {
    final e = _GeneratedEditState();
    if (m == null) return e;
    e.brightness = (m['brightness'] as num?)?.toDouble() ?? 0;
    e.exposure = (m['exposure'] as num?)?.toDouble() ?? 0;
    e.contrast = (m['contrast'] as num?)?.toDouble() ?? 0;
    e.saturation = (m['saturation'] as num?)?.toDouble() ?? 0;
    e.vibrance = (m['vibrance'] as num?)?.toDouble() ?? 0;
    e.temperature = (m['temperature'] as num?)?.toDouble() ?? 0;
    e.tint = (m['tint'] as num?)?.toDouble() ?? 0;
    e.clarity = (m['clarity'] as num?)?.toDouble() ?? 0;
    e.tintStrength = (m['tintStrength'] as num?)?.toDouble() ?? 0.35;
    e.tintColor = _presetFromString(m['preset'] as String?);
    return e;
  }

  static String _presetToString(Color? c) {
    if (c == null) return 'none';
    if (c == Colors.blue) return 'blue';
    if (c == Colors.brown) return 'brown';
    if (c == Colors.amber) return 'amber';
    if (c == Colors.green) return 'green';
    if (c == Colors.grey) return 'gray';
    if (c == Colors.purple) return 'violet';
    return 'none';
  }

  static Color? _presetFromString(String? s) {
    if (s == null || s == 'none') return null;
    switch (s) {
      case 'blue': return Colors.blue;
      case 'brown': return Colors.brown;
      case 'amber': return Colors.amber;
      case 'hazel': return Colors.amber;
      case 'green': return Colors.green;
      case 'gray': return Colors.grey;
      case 'violet': return Colors.purple;
      default: return null;
    }
  }
}

class _GeneratedResultView extends StatefulWidget {
  final List<String> imagePaths;
  final ClientSession session;
  final void Function(List<String> exportedPaths) onNext;
  final Future<void> Function(int index) onRegenerateImage;

  const _GeneratedResultView({
    required this.imagePaths,
    required this.session,
    required this.onNext,
    required this.onRegenerateImage,
  });

  @override
  State<_GeneratedResultView> createState() => _GeneratedResultViewState();
}

class _GeneratedResultViewState extends State<_GeneratedResultView> {
  int _selectedIndex = 0;
  /// Index of the image currently being regenerated, or null if none.
  int? _regeneratingIndex;
  Map<String, _GeneratedEditState> _perImageEdits = {};
  _GeneratedEditState? _lastEdits;
  static const int _persistDebounceMs = 400;
  Timer? _persistDebounce;

  _GeneratedEditState _getEditsFor(String path) {
    return _perImageEdits[path] ?? _GeneratedEditState();
  }

  String get _selectedPath =>
      widget.imagePaths[_selectedIndex.clamp(0, widget.imagePaths.length - 1)];

  @override
  void initState() {
    super.initState();
    _restoreEdits();
    _lastEdits = _getEditsFor(_selectedPath).copy();
  }

  @override
  void dispose() {
    _cancelPersistDebounce();
    _flushPersistEdits();
    super.dispose();
  }

  void _restoreEdits() {
    final raw = HiveService.getGeneratedEdits(widget.session.id);
    final paths = widget.imagePaths;
    for (final p in paths) {
      final m = raw[p];
      if (m != null) _perImageEdits[p] = _GeneratedEditState.fromJson(m);
    }
  }

  void _schedulePersistEdits() {
    _cancelPersistDebounce();
    _persistDebounce = Timer(const Duration(milliseconds: _persistDebounceMs), () {
      _persistDebounce = null;
      _flushPersistEdits();
    });
  }

  void _cancelPersistDebounce() {
    _persistDebounce?.cancel();
    _persistDebounce = null;
  }

  void _flushPersistEdits() {
    final paths = widget.imagePaths;
    final map = <String, Map<String, dynamic>>{};
    for (final p in paths) {
      map[p] = _getEditsFor(p).toJson();
    }
    HiveService.saveGeneratedEdits(widget.session.id, map);
  }

  bool _isExporting = false;

  Future<List<String>> _exportEditedImages() async {
    final paths = widget.imagePaths;
    final out = <String>[];
    final dir = await getTemporaryDirectory();
    for (int i = 0; i < paths.length; i++) {
      final path = paths[i];
      final e = _getEditsFor(path);
      try {
        final bytes = await File(path).readAsBytes();
        img.Image? im = img.decodeImage(bytes);
        if (im == null) {
          out.add(path);
          continue;
        }
        final brightness = (1.0 + e.brightness).clamp(0.2, 2.0);
        final contrast = (1.0 + e.contrast).clamp(0.2, 2.0);
        final saturation = (1.0 + e.saturation + e.vibrance * 0.5).clamp(0.0, 2.0);
        final exposure = e.exposure.clamp(-1.0, 1.0);
        im = img.adjustColor(
          im,
          brightness: brightness,
          contrast: contrast,
          saturation: saturation,
          exposure: exposure,
        );
        final png = img.encodePng(im);
        final outPath = '${dir.path}/iris_edited_${DateTime.now().millisecondsSinceEpoch}_$i.png';
        await File(outPath).writeAsBytes(png);
        out.add(outPath);
      } catch (_) {
        out.add(path);
      }
    }
    return out;
  }

  void _saveStateBeforeChange() {
    _lastEdits = _getEditsFor(_selectedPath).copy();
  }

  void _undo() {
    final last = _lastEdits;
    if (last == null) return;
    setState(() {
      _perImageEdits[_selectedPath] = last.copy();
      _schedulePersistEdits();
    });
  }

  void _reset() {
    _saveStateBeforeChange();
    setState(() {
      _perImageEdits[_selectedPath] = _GeneratedEditState();
      _schedulePersistEdits();
    });
  }

  void _updateSelectedEdits(void Function(_GeneratedEditState e) update) {
    _saveStateBeforeChange();
    setState(() {
      final path = _selectedPath;
      _perImageEdits[path] = _getEditsFor(path).copy();
      update(_perImageEdits[path]!);
      _schedulePersistEdits();
    });
  }

  ColorFilter _matrixFilter(_GeneratedEditState e) {
    double c = (1.0 + e.contrast) * (1.0 + e.clarity * 0.35);
    double o = 128 * (1 - c);
    double b = (e.brightness + e.exposure) * 255;
    double s = 1.0 + e.saturation + e.vibrance * 0.5;
    const double lumR = 0.2126, lumG = 0.7152, lumB = 0.0722;
    double sr = (1 - s) * lumR, sg = (1 - s) * lumG, sb = (1 - s) * lumB;
    double tr = e.temperature * 90;
    double tb = -e.temperature * 90;
    double tgr = e.tint * 50;
    double tgg = -e.tint * 50;
    double tgb = e.tint * 50;
    return ColorFilter.matrix([
      c * (sr + s), c * sg, c * sb, 0, o + b + tr + tgr,
      c * sr, c * (sg + s), c * sb, 0, o + b + tgg,
      c * sr, c * sg, c * (sb + s), 0, o + b + tb + tgb,
      0, 0, 0, 1, 0,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return _buildUnifiedLayout(context);
  }

  Widget _buildUnifiedLayout(BuildContext context) {
    final paths = widget.imagePaths;
    final selectedPath = _selectedPath;
    final edits = _getEditsFor(selectedPath);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 2,
          child: Container(
            color: const Color(0xFF15191F),
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${paths.length} image${paths.length == 1 ? '' : 's'} generated',
                  style: GoogleFonts.poppins(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const Gap(12),
                SizedBox(
                  height: 72,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: paths.length,
                    separatorBuilder: (_, __) => const Gap(10),
                    itemBuilder: (context, index) {
                      final path = paths[index];
                      final isSelected = index == _selectedIndex;
                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            _selectedIndex = index;
                            _lastEdits = _getEditsFor(paths[index]).copy();
                          });
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isSelected ? Colors.blueAccent : Colors.white24,
                              width: isSelected ? 2.5 : 1,
                            ),
                            boxShadow: isSelected
                                ? [BoxShadow(color: Colors.blueAccent.withValues(alpha: 0.25), blurRadius: 8, spreadRadius: 0)]
                                : null,
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(
                                  File(path),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const Center(
                                    child: Icon(Icons.broken_image, color: Colors.white24, size: 24),
                                  ),
                                ),
                              ),
                              if (index == _regeneratingIndex)
                                Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.blueAccent,
                                        ),
                                      ),
                                      Gap(4),
                                      Text(
                                        'Regenerating…',
                                        style: TextStyle(color: Colors.white70, fontSize: 9),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const Gap(16),
                Expanded(
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: ColorFiltered(
                        colorFilter: _matrixFilter(edits),
                        child: ColorFiltered(
                          colorFilter: ColorFilter.mode(
                            edits.tintColor?.withValues(alpha: edits.tintStrength) ?? Colors.transparent,
                            BlendMode.srcATop,
                          ),
                          child: Image.file(
                            File(selectedPath),
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Center(
                              child: Icon(Icons.broken_image, color: Colors.white24, size: 64),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const Gap(16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Opacity(
                      opacity: _regeneratingIndex != null ? 0.5 : 1,
                      child: Tooltip(
                        message: 'Regenerate only the selected image',
                        child: OutlinedButton.icon(
                          onPressed: _regeneratingIndex != null
                              ? null
                              : () async {
                                  final idx = _selectedIndex;
                                  setState(() => _regeneratingIndex = idx);
                                  try {
                                    await widget.onRegenerateImage(idx);
                                  } finally {
                                    if (mounted) setState(() => _regeneratingIndex = null);
                                  }
                                },
                          icon: const Icon(Icons.auto_fix_high, size: 20, color: Colors.blueAccent),
                          label: Text(
                            'Regenerate selected',
                            style: GoogleFonts.poppins(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: Colors.blueAccent,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Colors.blueAccent),
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ),
                    const Gap(12),
                    Opacity(
                      opacity: _isExporting ? 0.5 : 1,
                      child: GlobalSubmitButtonWidget(
                        icon: 'assets/Icons/brush.svg',
                        svgColor: Colors.white,
                        title: _isExporting ? 'Exporting…' : 'Next',
                        onPressed: _isExporting
                            ? () {}
                            : () async {
                                _flushPersistEdits();
                                setState(() => _isExporting = true);
                                try {
                                  final paths = await _exportEditedImages();
                                  if (!mounted) return;
                                  widget.onNext(paths);
                                } catch (e) {
                                  if (!mounted) return;
                                  ToastService.showError(
                                    context,
                                    title: 'Export failed',
                                    message: e.toString().replaceFirst('Exception: ', ''),
                                  );
                                } finally {
                                  if (mounted) setState(() => _isExporting = false);
                                }
                              },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Container(width: 1, color: Colors.white.withValues(alpha: 0.1)),
        Expanded(
          flex: 1,
          child: _buildAdjustmentsPanel(edits),
        ),
      ],
    );
  }

  Widget _buildAdjustmentsPanel(_GeneratedEditState edits) {
    return Container(
      color: const Color(0xFF0F1318),
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Edit tools',
                  style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Tooltip(
                      message: 'Undo last modification',
                      child: IconButton(
                        icon: const Icon(Icons.undo_rounded, color: Colors.grey, size: 22),
                        onPressed: _undo,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _reset,
                      icon: const Icon(Icons.refresh_rounded, size: 16, color: Colors.blueAccent),
                      label: const Text('Reset', style: TextStyle(color: Colors.blueAccent, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ],
            ),
            const Gap(8),
            Text(
              'Applied to selected image only.',
              style: GoogleFonts.poppins(color: Colors.white54, fontSize: 12),
            ),
            const Gap(16),
            _buildSection('Light', [
              _buildSlider('Brightness', edits.brightness, -0.5, 0.5, (v) => _updateSelectedEdits((e) => e.brightness = v)),
              _buildSlider('Exposure', edits.exposure, -0.35, 0.35, (v) => _updateSelectedEdits((e) => e.exposure = v)),
              _buildSlider('Contrast', edits.contrast, -0.8, 0.8, (v) => _updateSelectedEdits((e) => e.contrast = v)),
            ]),
            const Gap(16),
            _buildSection('Color', [
              _buildSlider('Temperature', edits.temperature, -0.5, 0.5, (v) => _updateSelectedEdits((e) => e.temperature = v), hint: 'Warm ← → Cool'),
              _buildSlider('Tint', edits.tint, -0.5, 0.5, (v) => _updateSelectedEdits((e) => e.tint = v), hint: 'Green ← → Magenta'),
              _buildSlider('Saturation', edits.saturation, -0.8, 0.8, (v) => _updateSelectedEdits((e) => e.saturation = v)),
              _buildSlider('Vibrance', edits.vibrance, -0.5, 0.5, (v) => _updateSelectedEdits((e) => e.vibrance = v)),
            ]),
            const Gap(16),
            _buildSection('Effects', [
              _buildSlider('Clarity', edits.clarity, -0.4, 0.4, (v) => _updateSelectedEdits((e) => e.clarity = v), hint: 'Soften ← → Punch'),
            ]),
            const Gap(16),
            _buildSection('Color presets', [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _buildPreset(edits, null, 'None'),
                  _buildPreset(edits, Colors.blue, 'Blue'),
                  _buildPreset(edits, Colors.brown, 'Brown'),
                  _buildPreset(edits, Colors.amber, 'Hazel'),
                  _buildPreset(edits, Colors.green, 'Green'),
                  _buildPreset(edits, Colors.grey, 'Gray'),
                  _buildPreset(edits, Colors.purple, 'Violet'),
                ],
              ),
              if (edits.tintColor != null) ...[
                const Gap(16),
                _buildSlider('Preset strength', edits.tintStrength, 0.05, 0.85, (v) => _updateSelectedEdits((e) => e.tintStrength = v)),
              ],
            ]),
          ],
        ),
      ),
    );
  }

  Widget _buildSection(String title, List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1F26),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.06), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.poppins(
              color: Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),
          const Gap(14),
          ...children.map((c) => Padding(padding: const EdgeInsets.only(bottom: 10), child: c)),
        ],
      ),
    );
  }

  Widget _buildSlider(String label, double val, double min, double max, ValueChanged<double> onChanged, {String? hint}) {
    final display = (val.clamp(min, max) * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: GoogleFonts.poppins(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w500),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.08),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '$display',
                style: GoogleFonts.poppins(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(hint, style: GoogleFonts.poppins(color: Colors.white38, fontSize: 10)),
          ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 5,
            overlayColor: Colors.blueAccent.withOpacity(0.2),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            activeTrackColor: Colors.blueAccent,
            inactiveTrackColor: Colors.white12,
            thumbColor: Colors.blueAccent,
          ),
          child: Slider(
            value: val.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }

  Widget _buildPreset(_GeneratedEditState edits, Color? color, String label) {
    final isActive = edits.tintColor == color;
    return Tooltip(
      message: label,
      child: GestureDetector(
        onTap: () => _updateSelectedEdits((e) => e.tintColor = isActive ? null : color),
        child: Column(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color != null ? color.withValues(alpha: 0.85) : Colors.white12,
                shape: BoxShape.circle,
                border: isActive ? Border.all(color: Colors.blueAccent, width: 2.5) : Border.all(color: Colors.white24, width: 1),
                boxShadow: isActive ? [BoxShadow(color: Colors.blueAccent.withOpacity(0.3), blurRadius: 8, spreadRadius: 0)] : null,
              ),
              child: color == null
                  ? Icon(isActive ? Icons.check : Icons.block, size: 18, color: isActive ? Colors.blueAccent : Colors.white38)
                  : (isActive ? const Icon(Icons.check, size: 22, color: Colors.white) : null),
            ),
            const Gap(6),
            Text(
              label,
              style: GoogleFonts.poppins(
                color: isActive ? Colors.white : Colors.white54,
                fontSize: 11,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
