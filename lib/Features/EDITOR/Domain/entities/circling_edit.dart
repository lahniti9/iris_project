import 'dart:ui';

/// Persisted circling selection for an image (outer radius, shape, center offset).
class CirclingEdit {
  final double outerRadius;
  final double ovalRatio;
  final double offsetDx;
  final double offsetDy;

  const CirclingEdit({
    required this.outerRadius,
    required this.ovalRatio,
    required this.offsetDx,
    required this.offsetDy,
  });

  Offset get offset => Offset(offsetDx, offsetDy);

  Map<String, dynamic> toJson() => {
        'outerRadius': outerRadius,
        'ovalRatio': ovalRatio,
        'offsetDx': offsetDx,
        'offsetDy': offsetDy,
      };

  static CirclingEdit? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final or = json['outerRadius'];
    final ov = json['ovalRatio'];
    final dx = json['offsetDx'];
    final dy = json['offsetDy'];
    if (or == null || ov == null || dx == null || dy == null) return null;
    return CirclingEdit(
      outerRadius: (or as num).toDouble(),
      ovalRatio: (ov as num).toDouble(),
      offsetDx: (dx as num).toDouble(),
      offsetDy: (dy as num).toDouble(),
    );
  }
}
