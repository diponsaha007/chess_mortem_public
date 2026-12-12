import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The app's logo, as tall as a title (the licences page shows it).
class AppLogo extends StatelessWidget {
  const AppLogo({super.key});

  @override
  Widget build(BuildContext context) {
    // Sized on both axes: an SVG has no intrinsic size while it loads.
    return ClipRRect(
      borderRadius: BorderRadius.circular(7),
      child: SizedBox(
        width: 32,
        height: 32,
        child: SvgPicture.asset('assets/logo.svg'),
      ),
    );
  }
}
