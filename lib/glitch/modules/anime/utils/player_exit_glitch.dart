import 'package:mangayomi/glitch/services/wireguard/exit_route_glitch.dart';
import 'package:media_kit/media_kit.dart';

String mpvExitProxyGlitch(int? port) =>
    port == null ? '' : 'http://127.0.0.1:$port';

Future<Map<String, String>?> applyPlayerExitGlitch(
  Player player,
  Map<String, String>? headers,
) async {
  final exit = ExitRouteGlitch.of(headers);
  final port = exit == null ? null : await ExitRouteGlitch.port(exit);
  final native = player.platform;
  if (native is NativePlayer) {
    await native.setProperty('http-proxy', mpvExitProxyGlitch(port));
  } else if (exit != null) {
    throw ExitUnavailableGlitch(exit, 'this player cannot use an exit');
  }
  return ExitRouteGlitch.strip(headers);
}
