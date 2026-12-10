import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme.dart';

/// The real Converse360 artwork, copied from apps/web/public/brand.
/// `converse360-c.svg` is the green "C" alone (the web's `-mark.svg` is a crop
/// of the wordmark that leaks a sliver of the next letter, so it is not used).
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 64});
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
        'assets/brand/converse360-c.svg',
        width: size,
        height: size,
        semanticsLabel: 'Converse360',
      );
}

class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key, this.width = 220, this.onLight = false});
  final double width;

  /// Drawn on a surface that is white whatever the theme (the splash, which
  /// matches the native launch screen): keep the dark lettering.
  final bool onLight;

  static const _asset = 'assets/brand/converse360-wordmark.svg';

  /// The lettering is near-black (#191919). QA-27: in Dark mode it sat in a
  /// hard white box so it could be read. Instead the lettering is redrawn in
  /// the theme's text colour; the green mark keeps its brand colour.
  static Future<String>? _darkSvg;

  @override
  Widget build(BuildContext context) {
    if (!C.dark || onLight) {
      return SvgPicture.asset(_asset, width: width, semanticsLabel: 'Converse360');
    }
    _darkSvg ??= DefaultAssetBundle.of(context)
        .loadString(_asset)
        .then((svg) => svg.replaceAll('#191919', '#E7EFEB'));
    return FutureBuilder<String>(
      future: _darkSvg,
      builder: (_, snap) => snap.hasData
          ? SvgPicture.string(snap.data!,
              width: width, semanticsLabel: 'Converse360')
          : SizedBox(width: width),
    );
  }
}
