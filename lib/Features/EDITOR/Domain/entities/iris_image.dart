import 'package:equatable/equatable.dart';

class IrisImage extends Equatable {
  final String id;
  /// Original source image path. Never altered; always kept.
  final String imagePath;
  /// Path to the saved crop (circling) output. Set on Cut & Apply; cleared on Reset.
  final String? croppedPath;
  final bool isCirclingDone;
  final bool isFlashDone;
  final bool isColorDone;

  const IrisImage({
    required this.id,
    required this.imagePath,
    this.croppedPath,
    this.isCirclingDone = false,
    this.isFlashDone = false,
    this.isColorDone = false,
  });

  bool get isFullyEdited => isCirclingDone && isFlashDone && isColorDone;

  IrisImage copyWith({
    String? id,
    String? imagePath,
    String? croppedPath,
    bool clearCroppedPath = false,
    bool? isCirclingDone,
    bool? isFlashDone,
    bool? isColorDone,
  }) {
    return IrisImage(
      id: id ?? this.id,
      imagePath: imagePath ?? this.imagePath,
      croppedPath: clearCroppedPath ? null : (croppedPath ?? this.croppedPath),
      isCirclingDone: isCirclingDone ?? this.isCirclingDone,
      isFlashDone: isFlashDone ?? this.isFlashDone,
      isColorDone: isColorDone ?? this.isColorDone,
    );
  }

  @override
  List<Object?> get props => [id, imagePath, croppedPath, isCirclingDone, isFlashDone, isColorDone];
}