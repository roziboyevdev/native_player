// Flutter marks this library deprecated in favour of package:material_ui.
// It stays on purpose: almost every app still builds on it, and the widgets
// of material_ui are other classes (Theme, Material, MaterialLocalizations),
// so the controls would not find an app's theme or localizations. Moving
// over follows once apps have.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'native_player.dart';

/// Draws what the chosen subtitles say (`player.value.subtitleText`) over
/// the picture, the way your app wants them to look.
///
/// `NativePlayerControls` draws them by itself; this is for controls of
/// your own. Stack it over the view:
///
/// ```dart
/// Stack(
///   fit: StackFit.expand,
///   children: [
///     NativePlayerView(player: player),
///     NativePlayerSubtitles(
///       player: player,
///       style: const TextStyle(color: Colors.yellow, fontSize: 18),
///     ),
///   ],
/// );
/// ```
///
/// Touches go through it. Nothing is drawn in picture-in-picture, where
/// Flutter does not draw: there, iOS shows the subtitles of the stream
/// itself.
class NativePlayerSubtitles extends StatelessWidget {
  /// Creates subtitles for [player].
  const NativePlayerSubtitles({
    super.key,
    required this.player,
    this.style,
    this.backgroundColor = const Color(0xB3000000),
    this.alignment = Alignment.bottomCenter,
    this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 20),
    this.builder,
  });

  /// The player whose subtitles are drawn.
  final NativePlayer player;

  /// How the text looks. Without a size, it follows the height of the
  /// picture.
  final TextStyle? style;

  /// The plate behind the text.
  final Color backgroundColor;

  /// Where in its box the text sits.
  final AlignmentGeometry alignment;

  /// How far the text keeps from the edges of its box.
  final EdgeInsetsGeometry padding;

  /// Draws [text] your own way, instead of the plate with [style].
  final Widget Function(BuildContext context, String text)? builder;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ValueListenableBuilder(
      valueListenable: player,
      builder: (context, value, _) {
        final text = value.subtitleText;
        if (text == null || text.isEmpty || value.isInPictureInPicture) {
          return const SizedBox.shrink();
        }
        return AnimatedAlign(
          alignment: alignment,
          duration: const Duration(milliseconds: 150),
          child: AnimatedPadding(
            padding: padding,
            duration: const Duration(milliseconds: 150),
            child: builder?.call(context, text) ?? _plate(text),
          ),
        );
      },
    ),
  );

  Widget _plate(String text) => LayoutBuilder(
    builder: (context, constraints) {
      // As large as the picture is small or big.
      final side = constraints.biggest.shortestSide;
      final size = side.isFinite ? (side * 0.05).clamp(13.0, 26.0) : 15.0;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: const BorderRadius.all(Radius.circular(4)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: const Color(0xFFFFFFFF),
              fontSize: size,
              fontWeight: FontWeight.w500,
              height: 1.25,
              decoration: TextDecoration.none,
            ).merge(style),
          ),
        ),
      );
    },
  );
}
