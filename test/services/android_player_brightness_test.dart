import 'dart:async';

import 'package:Pilipili/services/android_player_brightness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';

class _Brightness extends ScreenBrightnessPlatform {
  final changes = StreamController<double>.broadcast(sync: true);
  final windowWrites = <double?>[];
  final systemWrites = <double>[];
  Completer<void>? blocked;
  Completer<double>? initial;
  bool fail = false;

  @override
  Future<double> get system => initial?.future ?? Future.value(0.6);

  @override
  Stream<double> get onSystemScreenBrightnessChanged => changes.stream;

  @override
  Future<void> setApplicationScreenBrightness(double brightness) async {
    windowWrites.add(brightness);
    if (fail) throw StateError('window gone');
    await blocked?.future;
  }

  @override
  Future<void> resetApplicationScreenBrightness() async {
    windowWrites.add(null);
  }

  @override
  Future<void> setSystemScreenBrightness(double brightness) async {
    systemWrites.add(brightness);
    changes.add(brightness);
    await blocked?.future;
  }
}

void main() {
  late ScreenBrightnessPlatform original;
  late _Brightness platform;

  setUp(() {
    original = ScreenBrightnessPlatform.instance;
    ScreenBrightnessPlatform.instance = platform = _Brightness();
  });
  tearDown(() async {
    ScreenBrightnessPlatform.instance = original;
    await platform.changes.close();
  });

  testWidgets(
    'a slow write cannot queue a trail of dim values after reversal',
    (tester) async {
      platform.blocked = Completer();
      final brightness = AndroidPlayerBrightness(system: false);
      await tester.pump();
      expect(brightness.value.value, 0.6);
      brightness.set(0.55);
      for (var i = 54; i >= 0; i--) {
        brightness.set(i / 100);
      }
      expect(brightness.value.value, 0.01);
      brightness.set(0.85);
      await tester.pump(const Duration(seconds: 1));
      expect(platform.windowWrites, [0.55]);
      expect(brightness.value.value, 0.85);
      platform.blocked!.complete();
      await tester.pump();
      expect(platform.windowWrites, [0.55, 0.85]);
      await tester.pump(const Duration(seconds: 5));
      expect(brightness.value.value, 0.85);
      expect(platform.systemWrites, isEmpty);
      brightness.dispose();
      await tester.pump();
      expect(platform.windowWrites.last, isNull);
    },
  );

  testWidgets('a short drag applies immediately and flushes its final sample', (
    tester,
  ) async {
    final brightness = AndroidPlayerBrightness(system: false);
    await tester.pump();
    brightness.set(0.45);
    expect(platform.windowWrites, [0.45]);
    await tester.pump(const Duration(milliseconds: 10));
    brightness
      ..set(0.4)
      ..set(0.35)
      ..set(0.3);
    expect(platform.windowWrites, [0.45]);
    await tester.pump(const Duration(milliseconds: 22));
    expect(platform.windowWrites, [0.45, 0.3]);
    brightness.dispose();
    await tester.pump();
  });

  testWidgets(
    'system slider cancels pending window changes and a saved override',
    (tester) async {
      final brightness = AndroidPlayerBrightness(system: false);
      await tester.pump();
      brightness.set(0.3);
      await tester.pump();
      brightness.set(0.2);
      platform.changes.add(0.7);
      await tester.pump(const Duration(milliseconds: 100));
      expect(platform.windowWrites, [0.3, null]);
      expect(brightness.value.value, 0.7);
      brightness.set(0.5);
      final restore = brightness.suspend()!;
      platform.changes.add(0.9);
      restore();
      await tester.pump(const Duration(milliseconds: 100));
      expect(platform.windowWrites, [0.3, null, 0.5, null]);
      expect(brightness.value.value, 0.9);
      brightness.dispose();
    },
  );

  testWidgets('nested live and video routes restore only the visible page', (
    tester,
  ) async {
    final brightness = AndroidPlayerBrightness(system: false);
    await tester.pump();
    brightness.set(0.8);
    await tester.pump();
    final restore = brightness.suspend()!;
    await tester.pump();
    brightness.set(0.2);
    await tester.pump();
    brightness.release();
    restore();
    await tester.pump(const Duration(milliseconds: 100));
    expect(platform.windowWrites, [0.8, null, 0.2, null, 0.8]);
    expect(brightness.value.value, 0.8);
    brightness.dispose();
    await tester.pump();
    expect(platform.windowWrites.last, isNull);
  });

  testWidgets(
    'dispose replaces pending dimming with a reset after the active write',
    (tester) async {
      platform.blocked = Completer();
      AndroidPlayerBrightness(system: false)
        ..set(0.4)
        ..set(0.1)
        ..dispose();
      expect(platform.changes.hasListener, isFalse);
      platform.blocked!.complete();
      await tester.pump(const Duration(seconds: 1));
      expect(platform.windowWrites, [0.4, null]);
    },
  );

  testWidgets('native failures allow another drag without stale UI', (
    tester,
  ) async {
    final brightness = AndroidPlayerBrightness(system: false);
    await tester.pump();
    platform.fail = true;
    brightness.set(0.25);
    await tester.pump();
    expect(brightness.value.value, 0.6);
    platform.fail = false;
    brightness.set(0.9);
    await tester.pump(const Duration(milliseconds: 100));
    expect(platform.windowWrites, [0.25, null, 0.9]);
    brightness.dispose();
    await tester.pump();
  });

  testWidgets(
    'system mode ignores a late startup read and commits the latest level',
    (tester) async {
      platform.initial = Completer();
      final brightness = AndroidPlayerBrightness(system: true)..set(0.2);
      await tester.pump();
      brightness
        ..set(0.1)
        ..set(0.75);
      platform.initial!.complete(0.45);
      await tester.pump(const Duration(milliseconds: 40));
      expect(platform.systemWrites, [0.2, 0.75]);
      expect(brightness.value.value, 0.75);
      expect(brightness.suspend(), isNull);
      brightness.dispose();
      expect(platform.windowWrites, isEmpty);
    },
  );
}
