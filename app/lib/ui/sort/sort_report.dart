import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../theme.dart';
import '../widgets/middle_ellipsis.dart';
import '../widgets/message_banner.dart';
import 'sort_words.dart';

/// Something the report has to say besides the drawing: a sentence, what can
/// be done about it, and the files it is about.
///
/// A sliver, because a disk that failed half way can leave thousands of files
/// to list.
class SliverNote extends StatefulWidget {
  const SliverNote({
    super.key,
    required this.message,
    this.tone = MessageTone.info,
    this.files = const [],
    this.action,
  });

  final String message;
  final MessageTone tone;

  /// The files, each with the reason why it is listed. An empty reason is left
  /// out.
  final List<FileFailure> files;

  /// Usually an [OutlinedButton].
  final Widget? action;

  @override
  State<SliverNote> createState() => _SliverNoteState();
}

class _SliverNoteState extends State<SliverNote> {
  static const _shownAtFirst = 4;

  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final files = widget.files;
    // One more line would take the place of the button that hides it.
    final isLong = files.length > _shownAtFirst + 1;
    final shown = isLong && !_showAll ? _shownAtFirst : files.length;
    final (icon, color) = switch (widget.tone) {
      MessageTone.info => (Icons.info_outline, AppColors.inkMuted),
      MessageTone.attention => (Icons.warning_amber_rounded, AppColors.sun),
      MessageTone.problem => (Icons.error, AppColors.sun),
    };

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Divider(),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(icon, size: 20, color: color),
                  ),
                  const SizedBox(width: _indent - 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.message,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (widget.action != null || isLong)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ?widget.action,
                                if (isLong)
                                  TextButton(
                                    onPressed: () =>
                                        setState(() => _showAll = !_showAll),
                                    child: Text(
                                      _showAll
                                          ? 'Show fewer'
                                          : 'Show all '
                                              '${formatCount(files.length)}',
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (files.isNotEmpty) const SizedBox(height: 8),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: shown,
          itemBuilder: (context, i) => Padding(
            padding: const EdgeInsets.only(left: _indent),
            child: _FileLine(files[i]),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 14)),
      ],
    );
  }

  static const _indent = 30.0;
}

class _FileLine extends StatelessWidget {
  const _FileLine(this.file);

  final FileFailure file;

  @override
  Widget build(BuildContext context) {
    final name = MiddleEllipsis(nameOf(file.path), style: DataText.medium);
    if (file.reason.isEmpty) return name;
    final reason = Text(
      file.reason,
      style: Theme.of(context)
          .textTheme
          .bodySmall
          ?.copyWith(color: AppColors.inkMuted),
    );
    // Beside each other, both need room for a few words.
    final besideFrom = MediaQuery.textScalerOf(context).scale(420);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < besideFrom
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [name, reason],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(flex: 2, child: name),
                  const SizedBox(width: 16),
                  Expanded(flex: 3, child: reason),
                ],
              ),
      ),
    );
  }
}
