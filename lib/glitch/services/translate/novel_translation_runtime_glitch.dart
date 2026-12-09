import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:mangayomi/glitch/services/download_engine/android_service_glitch.dart';
import 'package:mangayomi/glitch/services/download_engine/ios_channel_glitch.dart';
import 'package:mangayomi/glitch/services/download_manager/download_dispatcher_glitch.dart';

class NovelTranslationRuntimeGlitch {
  NovelTranslationRuntimeGlitch({
    bool? ios,
    bool? android,
    DownloadServiceGlitch? downloads,
    this.channel = iosDownloadChannelGlitch,
    this.enabled = _enabled,
    Future<List<ConnectivityResult>> Function()? network,
  }) : ios = ios ?? Platform.isIOS,
       android = android ?? Platform.isAndroid,
       downloads = downloads ?? DownloadServiceGlitch.instance,
       network = network ?? Connectivity().checkConnectivity;

  static Future<bool> _enabled() async => true;

  final bool ios, android;
  final DownloadServiceGlitch downloads;
  final MethodChannel channel;
  final Future<bool> Function() enabled;
  final Future<List<ConnectivityResult>> Function() network;
  static final _owners = <NovelTranslationRuntimeGlitch, int>{};
  int get _remaining => _owners.entries
      .where(
        (entry) => ios
            ? entry.key.ios && entry.key.channel.name == channel.name
            : entry.key.android && identical(entry.key.downloads, downloads),
      )
      .fold(0, (sum, entry) => sum + entry.value);

  int? _reported;
  bool _held = false, _interrupted = false, _closed = false;

  void resume() {
    _reported = null;
    _interrupted = false;
    _held = false;
  }

  Future<bool> check({
    required int remaining,
    required bool foreground,
    required bool wifiOnly,
  }) async {
    if (_closed) return false;
    if (!ios && !android) return foreground;
    var online = false;
    try {
      final background = await enabled();
      online = downloadNetworkReady(await network(), wifiOnly);
      if (_closed) return false;
      final ownRemaining = background && !_interrupted ? remaining : 0;
      if (ownRemaining > 0) {
        _owners[this] = ownRemaining;
      } else {
        _owners.remove(this);
      }
      final wanted = _remaining;
      if (ios) {
        final canHold =
            foreground ||
            wanted == 0 ||
            await channel.invokeMethod<bool>('runtime') == true;
        if (_closed) return false;
        if (_reported != wanted && canHold) {
          await channel.invokeMethod<bool>('preparation', {
            'remaining': wanted,
            'total': wanted,
            'translation': true,
          });
          _reported = wanted;
        }
      } else if (foreground || wanted == 0 || downloads.running.value) {
        await downloads.translations(wanted);
      }
      final active =
          background &&
          (ios
              ? await channel.invokeMethod<bool>('runtime') == true
              : downloads.running.value);
      if (_held && !active && background && remaining > 0) {
        _interrupted = true;
      }
      _held = active;
      return online && !_interrupted && (foreground || active);
    } on PlatformException {
      return foreground && online;
    } on MissingPluginException {
      return foreground && online;
    } on FileSystemException {
      return foreground && online;
    }
  }

  Future<void> close() async {
    _closed = true;
    _owners.remove(this);
    final remaining = _remaining;
    try {
      if (ios) {
        await channel.invokeMethod<bool>('preparation', {
          'remaining': remaining,
          'total': remaining,
          'translation': true,
        });
      } else if (android) {
        await downloads.translations(remaining);
      }
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}
