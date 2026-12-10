import 'package:flutter/foundation.dart';

/// Full-screen mode for a page: whether the host allows it, whether it is on, and switching it.
abstract class PageFullscreen implements Listenable {
  bool get supported;
  bool get active;
  Future<void> toggle();
  void dispose();
}
