import 'dart:io';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/remote/widget_dsl.dart';
import 'installed_widgets_store.dart';
import 'widget_data_service.dart';
import 'widget_registry_service.dart';

/// Publishes one installed widget to the Android home screen.
///
/// The launcher draws home screen widgets itself, in its own process, from
/// RemoteViews. Flutter is not running there and cannot be, so nothing can
/// be mirrored out: a widget has to be reduced to a few plain strings that
/// RemoteViews can show, and the manifest's `home` block is where it says
/// how.
///
/// Those strings go into shared preferences, which on Android is an
/// ordinary SharedPreferences file the launcher can read directly. That is
/// the point of doing it this way rather than rendering a picture: the home
/// screen keeps working with the app asleep or killed, which is when a home
/// screen widget is actually being looked at.
class HomeScreenBridge {
  HomeScreenBridge._();

  static const MethodChannel _channel = MethodChannel(
    'exitzero/camera_capability',
  );

  // Written without the 'flutter.' prefix here; the plugin adds it, and the
  // native side reads the prefixed name.
  static const String _chosenKey = 'exitzero_home_widget_id';
  static const String _titleKey = 'exitzero_home_title';
  static const String _valueKey = 'exitzero_home_value';
  static const String _captionKey = 'exitzero_home_caption';
  static const String _progressKey = 'exitzero_home_progress';
  static const String _accentKey = 'exitzero_home_accent';
  static const String _stampKey = 'exitzero_home_stamp';

  /// Which widget the home screen is showing, if any.
  static Future<String?> chosen() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_chosenKey);
    return (id == null || id.isEmpty) ? null : id;
  }

  /// Every installed widget that can be reduced to a home screen face.
  ///
  /// A widget with no `home` block is not offered. A camera feed has no
  /// headline, and listing it only to draw an empty box would be worse
  /// than leaving it out.
  static Future<List<HomeCandidate>> candidates() async {
    final ids = await InstalledWidgetsStore.installedIds();
    final out = <HomeCandidate>[];
    for (final id in ids) {
      final manifest = await WidgetRegistryService.cachedManifest(id);
      if (manifest == null || manifest.home == null) continue;
      out.add(HomeCandidate(id: id, name: manifest.name));
    }
    return out;
  }

  /// Picks the widget the home screen shows, and pushes it straight away.
  static Future<void> choose(String? id) async {
    final prefs = await SharedPreferences.getInstance();
    if (id == null || id.isEmpty) {
      await prefs.remove(_chosenKey);
      await _clear(prefs);
    } else {
      await prefs.setString(_chosenKey, id);
    }
    await publish();
  }

  /// Recomputes the chosen widget's face and tells the launcher to redraw.
  ///
  /// Safe to call often: it is a few string writes and a broadcast.
  static Future<void> publish() async {
    if (!Platform.isAndroid) return;

    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_chosenKey);
    if (id == null || id.isEmpty) {
      await _clear(prefs);
      await _poke();
      return;
    }

    final manifest = await WidgetRegistryService.cachedManifest(id);
    final face = manifest?.home;
    if (manifest == null || face == null) {
      await _clear(prefs);
      await _poke();
      return;
    }

    try {
      final config = await InstalledWidgetsStore.config(id);
      // Whatever the widget's own TTL says: cached inside refreshSeconds,
      // a fetch past it. Never forced, because publishing runs whenever the
      // app happens to be awake and should not turn that into a request
      // storm. A fetch that fails leaves the previous numbers in place.
      final result = await WidgetDataService.load(manifest, config);
      final ctx = WidgetBindingContext(data: result.data, config: config);

      await prefs.setString(
        _titleKey,
        WidgetExpression.resolve(face.title, ctx),
      );
      await prefs.setString(
        _valueKey,
        WidgetFormat.apply(
          WidgetExpression.resolve(face.value, ctx),
          face.format.isEmpty ? null : face.format,
        ),
      );
      await prefs.setString(
        _captionKey,
        WidgetExpression.resolve(face.caption, ctx),
      );
      await prefs.setString(_progressKey, _progress(face.progress, ctx));
      await prefs.setString(_accentKey, manifest.accent ?? '#F77F00');
      await prefs.setString(
        _stampKey,
        DateTime.now().millisecondsSinceEpoch.toString(),
      );
    } catch (_) {
      // Leave whatever was there. A stale number beats a blank widget.
    }

    await _poke();
  }

  /// Progress as a plain 0..1 string, or empty to hide the bar.
  ///
  /// Everything crosses as a string on purpose: shared_preferences has
  /// encoded numbers differently across versions, and the native side
  /// reading the wrong type would throw inside the launcher.
  static String _progress(String expression, WidgetBindingContext ctx) {
    if (expression.isEmpty) return '';
    final raw = WidgetExpression.resolveValue(expression, ctx);
    double? value;
    if (raw is num) {
      value = raw.toDouble();
    } else if (raw is String) {
      value = double.tryParse(raw.trim());
    }
    if (value == null) return '';
    return value.clamp(0.0, 1.0).toStringAsFixed(3);
  }

  static Future<void> _clear(SharedPreferences prefs) async {
    for (final key in [
      _titleKey,
      _valueKey,
      _captionKey,
      _progressKey,
      _accentKey,
      _stampKey,
    ]) {
      await prefs.remove(key);
    }
  }

  static Future<void> _poke() async {
    try {
      await _channel.invokeMethod('homeWidgetRefresh');
    } catch (_) {
      // An older build, or no widget placed yet. Nothing to redraw.
    }
  }
}

/// An installed widget that could go on the home screen.
class HomeCandidate {
  final String id;
  final String name;
  const HomeCandidate({required this.id, required this.name});
}
