import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'page_fullscreen.dart';

/// Browser full-screen mode (`document.fullscreenElement`) for the web player.
class HtmlFullscreen extends ChangeNotifier implements PageFullscreen {
  HtmlFullscreen() {
    web.document.addEventListener('fullscreenchange', _onChange);
  }

  late final JSFunction _onChange = ((web.Event _) => notifyListeners()).toJS;

  @override
  bool get supported {
    try {
      return web.document.fullscreenEnabled && web.document.documentElement != null;
    } catch (_) {
      return false;
    }
  }

  @override
  bool get active {
    try {
      return web.document.fullscreenElement != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> toggle() async {
    try {
      if (active) {
        await web.document.exitFullscreen().toDart;
      } else {
        await web.document.documentElement?.requestFullscreen().toDart;
      }
    } catch (_) {
      // The browser refused (an iframe without fullscreen, or no gesture): leave it as it is.
    }
  }

  @override
  void dispose() {
    web.document.removeEventListener('fullscreenchange', _onChange);
    super.dispose();
  }
}
