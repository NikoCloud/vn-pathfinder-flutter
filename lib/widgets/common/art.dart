import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/feed_images_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/shell_provider.dart';
import '../../theme.dart';

/// Every piece of game art in the app goes through this, so Discreet blurs all
/// of it and nothing decodes at more than the size it's shown at.
class GameArt extends ConsumerWidget {
  /// A file on disk, or a web address that the Feed image cache looks after.
  final String? source;
  final BoxFit fit;
  final Alignment alignment;

  /// Decode width in logical pixels. The screen's scale is applied here.
  final int decodeWidth;

  /// Changes when the file behind [source] changes. See imageEpochProvider.
  final int epoch;

  const GameArt({
    super.key,
    required this.source,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.decodeWidth = 480,
    this.epoch = 0,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final discreet = ref.watch(settingsProvider.select((s) => s.discreet));
    var path = source;
    if (path != null && path.startsWith('http')) {
      path = ref.watch<String?>(feedImageProvider(path));
    }
    if (path == null || path.isEmpty) return const ArtPlaceholder();
    // Discreet blurs by shrinking the picture to a few pixels and letting it
    // stretch smoothly, not with a live blur filter: a filter is recomputed
    // on every frame for every card, which froze the app on a maximized
    // window while anything animated (#60). Same soft blur, almost no cost.
    if (discreet) {
      return Image(
        image: TinyFileImage(path, width: TinyFileImage.discreetWidth, epoch: epoch),
        fit: fit,
        alignment: alignment,
        gaplessPlayback: true,
        filterQuality: FilterQuality.high,
        errorBuilder: (context, error, stack) => const ArtPlaceholder(),
      );
    }
    return Image.file(
      File(path),
      key: ValueKey('$path@$epoch'),
      fit: fit,
      alignment: alignment,
      cacheWidth: (decodeWidth * MediaQuery.devicePixelRatioOf(context)).round(),
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stack) => const ArtPlaceholder(),
    );
  }
}

/// A picture file shrunk to exactly [width] pixels across, whatever its
/// format. Asking the decoder for a small size isn't enough: some formats
/// (WebP among them) can ignore it and come back sharp, which for Discreet
/// would show what it's meant to hide. So the decoded picture is drawn into
/// a canvas [width] pixels wide, once, and that tiny copy is what's shown.
class TinyFileImage extends ImageProvider<TinyFileImage> {
  final String path;
  final int width;
  final int epoch;
  const TinyFileImage(this.path, {required this.width, this.epoch = 0});

  /// Small enough that nothing in a cover can be made out once stretched.
  static const discreetWidth = 12;

  @override
  Future<TinyFileImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(TinyFileImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load());

  Future<ImageInfo> _load() async {
    final bytes = await File(path).readAsBytes();
    // A hint for the decoder; the canvas below is what guarantees the size.
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: width * 4);
    final frame = await codec.getNextFrame();
    final src = frame.image;
    final h = (width * src.height / src.width).round().clamp(1, 4096);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
      src,
      Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      Rect.fromLTWH(0, 0, width.toDouble(), h.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final tiny = await recorder.endRecording().toImage(width, h);
    src.dispose();
    codec.dispose();
    return ImageInfo(image: tiny);
  }

  @override
  bool operator ==(Object other) =>
      other is TinyFileImage && other.path == path && other.width == width && other.epoch == epoch;

  @override
  int get hashCode => Object.hash(path, width, epoch);
}

class ArtPlaceholder extends StatelessWidget {
  const ArtPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.bgHover, AppColors.bgCard],
        ),
      ),
      child: Center(child: Icon(Icons.image_outlined, size: 26, color: AppColors.textMuted)),
    );
  }
}

/// The page taking on the colour of the art you're pointing at: the art,
/// heavily blurred, behind everything, fading into the background.
class AmbientLayer extends ConsumerWidget {
  const AmbientLayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(ambientArtProvider);
    final discreet = ref.watch(settingsProvider.select((s) => s.discreet));
    var path = source;
    if (path != null && path.startsWith('http')) path = ref.watch<String?>(feedImageProvider(path));
    final show = path != null && path.isNotEmpty && !discreet;
    final strength = AppColors.isDark ? 0.34 : 0.16;

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: AppMotion.of(context, const Duration(milliseconds: 800)),
            // A colour wash from the art, made by decoding it a dozen pixels
            // wide and stretching it smoothly, with its opacity set on the
            // picture itself. No live blur and no opacity layer: both are
            // redrawn across the whole window on every frame (#60).
            child: !show
                ? const SizedBox.expand(key: ValueKey('none'))
                : ColorFiltered(
                    key: ValueKey(path),
                    colorFilter: const ColorFilter.matrix(_saturate),
                    child: Image(
                      image: TinyFileImage(path, width: 12),
                      fit: BoxFit.cover,
                      width: double.infinity,
                      height: double.infinity,
                      filterQuality: FilterQuality.high,
                      opacity: AlwaysStoppedAnimation(strength),
                      errorBuilder: (context, error, stack) => const SizedBox.expand(),
                    ),
                  ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.92],
                colors: [AppColors.bgPrimary.withValues(alpha: 0), AppColors.bgPrimary],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Saturation 1.7 at 82% brightness.
  static const _saturate = <double>[
    1.15, -0.47, -0.05, 0, 0, //
    -0.14, 1.04, -0.05, 0, 0, //
    -0.14, -0.47, 1.43, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}
