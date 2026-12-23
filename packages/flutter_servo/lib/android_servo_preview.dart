import 'package:flutter/widgets.dart';

import 'src/android_servo_surface.dart';
import 'src/flutter_servo_surface.dart';

/// Standalone local HTML demo. For browser controls use FlutterServoSurface.
class AndroidServoPreview extends StatelessWidget {
  const AndroidServoPreview({super.key, required this.html});
  final String html;

  @override
  Widget build(BuildContext context) => AndroidServoSurface(
    config: FlutterServoSurface.html(
      content: html,
      fallback: const SizedBox.expand(),
    ),
  );
}
