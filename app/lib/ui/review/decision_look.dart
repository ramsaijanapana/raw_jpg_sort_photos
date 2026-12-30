import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../theme.dart';

/// What a decision looks like. The shape and the word carry the meaning; the
/// color only makes them quicker to see.
extension DecisionLook on CullFlag {
  Color get color => switch (this) {
        CullFlag.undecided => AppColors.inkFaint,
        CullFlag.keep => AppColors.keep,
        CullFlag.skip => AppColors.skip,
      };

  /// Null for an undecided photo, which carries no mark.
  IconData? get icon => switch (this) {
        CullFlag.undecided => null,
        CullFlag.keep => Icons.check_rounded,
        CullFlag.skip => Icons.close_rounded,
      };

  String get word => switch (this) {
        CullFlag.undecided => 'To decide',
        CullFlag.keep => 'Kept',
        CullFlag.skip => 'Skipped',
      };
}

/// The mark a decision leaves on a photo.
class DecisionMark extends StatelessWidget {
  const DecisionMark(this.flag, {super.key, this.size = 18});

  final CullFlag flag;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (flag == CullFlag.undecided) return const SizedBox.shrink();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: flag.color,
        borderRadius: BorderRadius.circular(size / 6),
      ),
      child: Icon(flag.icon, size: size * 0.8, color: AppColors.onBright),
    );
  }
}
