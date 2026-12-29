import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';

/// One Android window is shared by the video and live routes.
class AndroidPlayerBrightness {
  AndroidPlayerBrightness({required this.system})
    : _platform = ScreenBrightnessPlatform.instance {
    _changes = _platform.onSystemScreenBrightnessChanged.listen(
      _onSystemChanged,
      onError: _reportError,
    );
    unawaited(_readSystem());
  }

  final bool system;
  final ScreenBrightnessPlatform _platform;
  late final StreamSubscription<double> _changes;
  final value = 0.5.obs;
  double _systemValue = 0.5;
  int _systemRevision = 0;
  double? _override;
  bool _disposed = false;

  // A null pending value releases the window override. No FIFO of drag samples.
  double? _target;
  bool _pending = false;
  bool _writing = false;
  Timer? _cooldown;

  void _reportError(Object error) {
    if (kDebugMode) debugPrint('Android brightness: $error');
  }

  Future<void> _readSystem() async {
    final revision = _systemRevision;
    try {
      final current = await _platform.system;
      if (_disposed || revision != _systemRevision) return;
      _systemValue = current.clamp(0.0, 1.0);
      if (_override == null && !_writing && !_pending) {
        value.value = _systemValue;
      }
    } catch (error) {
      _reportError(error);
    }
  }

  void _onSystemChanged(double current) {
    if (_disposed || !current.isFinite) return;
    _systemRevision++;
    _systemValue = current.clamp(0.0, 1.0);
    if (system && (_writing || _pending || _cooldown != null)) return;
    // Android stops forwarding system slider changes to the application
    // brightness stream while a window override is set.
    release();
    value.value = _systemValue;
  }

  void set(double next) {
    if (_disposed || !next.isFinite) return;
    final target = next.clamp(0.01, 1.0);
    if (system) {
      _systemRevision++;
    } else {
      _override = target;
    }
    value.value = target;
    _schedule(target);
  }

  void _schedule(double? target) {
    _target = target;
    _pending = true;
    if (target == null) {
      _cooldown?.cancel();
      _cooldown = null;
    }
    if (!_writing && _cooldown == null) unawaited(_flush());
  }

  Future<void> _flush() async {
    final target = _target;
    _writing = true;
    _pending = false;
    if (target != null) {
      _cooldown = Timer(const Duration(milliseconds: 32), () {
        _cooldown = null;
        if (_pending && !_writing) unawaited(_flush());
      });
    }
    try {
      if (target == null) {
        await _platform.resetApplicationScreenBrightness();
      } else if (system) {
        await _platform.setSystemScreenBrightness(target);
      } else {
        await _platform.setApplicationScreenBrightness(target);
      }
    } catch (error) {
      _reportError(error);
      if (!_pending && !_disposed) {
        value.value = _systemValue;
        if (!system && target != null) release();
      }
    } finally {
      _writing = false;
      if (_pending && _cooldown == null) unawaited(_flush());
    }
  }

  /// A system adjustment while the route is covered supersedes its saved value.
  VoidCallback? suspend() {
    final saved = _override;
    final revision = _systemRevision;
    if (system || _disposed) return null;
    release();
    return () {
      if (saved != null && revision == _systemRevision) {
        set(saved);
      } else {
        release();
      }
    };
  }

  void release() {
    if (_override == null) return;
    _override = null;
    value.value = _systemValue;
    _schedule(null);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_changes.cancel());
    _cooldown?.cancel();
    _cooldown = null;
    if (system) {
      _pending = false;
    } else {
      release();
    }
  }
}
