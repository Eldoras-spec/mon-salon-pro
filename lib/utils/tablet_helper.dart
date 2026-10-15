import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

/// Large-screen layout (sidebar, dialogs instead of bottom sheets…).
/// Mobile: the device's shortest side (a phone in landscape stays a phone).
/// Web: the window WIDTH — a desktop browser window is often less than 600
/// px tall, which used to drop it to the phone layout.
bool isTablet(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return kIsWeb ? size.width >= 760 : size.shortestSide >= 600;
}

/// Wraps child with a centered max-width container on tablets.
/// On phones, returns the child as-is.
class AdaptiveBody extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry? padding;

  const AdaptiveBody({
    super.key,
    required this.child,
    this.maxWidth = 600,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    if (!isTablet(context)) return child;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: padding != null
            ? Padding(padding: padding!, child: child)
            : child,
      ),
    );
  }
}
