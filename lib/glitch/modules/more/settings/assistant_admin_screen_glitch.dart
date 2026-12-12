import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

import 'assistant_settings_controller_glitch.dart';

/// Server management: the Glitch Assistant's server operations. Feature
/// settings live on the feature pages (`AssistantServerSettingsGlitch`).
class AssistantAdminScreenGlitch extends ConsumerStatefulWidget {
  const AssistantAdminScreenGlitch({super.key});

  @override
  ConsumerState<AssistantAdminScreenGlitch> createState() => _State();
}

class _State extends ConsumerState<AssistantAdminScreenGlitch>
    with AssistantSettingsControllerGlitch {
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  String? _dnsCheck(String value) {
    if (value.isEmpty || InternetAddress.tryParse(value) != null) return null;
    final match = RegExp(r'^(?:\[(.+)\]|([\d.]+)):(\d{1,5})$')
        .firstMatch(value);
    if (match != null &&
        InternetAddress.tryParse(match[1] ?? match[2]!) != null &&
        int.parse(match[3]!) <= 65535) {
      return null;
    }
    return label('IP 주소 또는 IP:포트를 입력하세요.', 'Enter an IP address or IP:port.');
  }

  String? _urlCheck(String value) {
    final url = Uri.tryParse(value);
    if (url != null &&
        url.hasAuthority &&
        (url.isScheme('https') || url.isScheme('http'))) {
      return null;
    }
    return label('https:// 주소를 입력하세요.', 'Enter an https:// address.');
  }

  String? _subnetCheck(String value) {
    final parts = value.split('/');
    final prefix = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (prefix != null &&
        prefix >= 16 &&
        prefix <= 29 &&
        InternetAddress.tryParse(parts[0])?.type == InternetAddressType.IPv4) {
      return null;
    }
    return label('a.b.c.d/16~29 형식으로 입력하세요.', 'Enter a.b.c.d/16 to /29.');
  }

  String _seen(Object? seconds) {
    if (seconds is! int) return '';
    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
    );
    if (age.inHours < 1) return label('1시간 이내 접속', 'Seen within 1 hour');
    if (age.inHours < 48) {
      return label('${age.inHours}시간 전 접속', 'Seen ${age.inHours} h ago');
    }
    return label('${age.inDays}일 전 접속', 'Seen ${age.inDays} d ago');
  }

  Future<void> _removePeer(Map peer) async {
    final name = '${peer['label'] ?? ''}'.isEmpty
        ? '${peer['address']}'
        : '${peer['label']}';
    final yes = await showShioriConfirm(
      context,
      title: label('기기 삭제', 'Remove peer'),
      message: label(
        '$name 기기가 출구 노드에서 삭제됩니다.',
        '$name is removed from the exit node.',
      ),
      confirmLabel: label('삭제', 'Remove'),
      cancelLabel: label('취소', 'Cancel'),
      destructive: true,
    );
    if (yes == true && mounted) {
      await run('/api/wireguard/peer/delete', {'address': peer['address']});
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = assistantSettings;
    final update = assistant?['update'] as Map?;
    final install = assistant?['install'] as Map?;
    final wireguard = assistant?['wireguard'] as Map?;
    final cast = assistant?['cast'] as Map?;
    final peers = wireguard?['peer_list'] is List
        ? (wireguard!['peer_list'] as List).whereType<Map>().toList()
        : const <Map>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(label('서버 관리', 'Server management')),
        actions: [
          IconButton(
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
            tooltip: label('새로고침', 'Refresh'),
          ),
        ],
      ),
      body: ListView(
        padding: pageInsets(context),
        children: [
          if (busy || (assistant == null && error == null))
            const ShioriProgressBar(height: 2),
          if (error != null) ShioriSettingRow(title: error!),
          if (settings != null) ...[
            ShioriSettingsGroup(
              title: label('서버', 'Server'),
              children: [
                ShioriSettingRow(
                  title: label('버전', 'Version'),
                  subtitle: '${assistant!['version']}',
                ),
                ShioriSettingRow(
                  key: const ValueKey('assistant-update-check'),
                  title: label('업데이트 확인', 'Check for updates'),
                  subtitle: '${update?['latest'] ?? ''}',
                  onTap: busy ? null : () => run('/api/update/check', {}),
                ),
                if ((update?['error'] ?? '') != '')
                  ShioriSettingRow(title: '${update!['error']}'),
                if ((update?['stage'] ?? '') != '')
                  ShioriSettingRow(
                    title: '${update!['stage']}',
                    trailing: toastSpinnerGlitch(context),
                  ),
                if (update?['newer'] == true)
                  ShioriSettingRow(
                    key: const ValueKey('assistant-update-install'),
                    title: label('업데이트', 'Update'),
                    enabled: !busy && (update?['stage'] ?? '') == '',
                    onTap: () async {
                      final yes = await showShioriConfirm(
                        context,
                        title: label('어시스턴트 업데이트', 'Update Assistant'),
                        message: label(
                          '업데이트 후 서버가 재시작됩니다.',
                          'The server will restart after updating.',
                        ),
                        confirmLabel: label('업데이트', 'Update'),
                        cancelLabel: label('취소', 'Cancel'),
                        destructive: false,
                      );
                      if (yes == true && mounted) {
                        await run('/api/update/install', {});
                      }
                    },
                  ),
                field('Listen', '수신 주소', 'Listen address'),
                field('Token', '서버 토큰', 'Server token', secret: true),
                if (settings.containsKey('TrayMode'))
                  toggle(
                    'TrayMode',
                    '트레이 모드 (닫으면 트레이로)',
                    'Tray mode (close to tray)',
                  ),
              ],
            ),
            if (settings.containsKey('DownloadMaxBytes'))
              ShioriSettingsGroup(
                title: label('다운로드 위임', 'Delegated downloads'),
                children: [
                  field(
                    'DownloadMaxBytes',
                    '결과 보관 한도(GiB)',
                    'Result storage limit (GiB)',
                    number: true,
                    minimum: 1,
                    unit: 1 << 30,
                  ),
                ],
              ),
            if (settings.containsKey('Cast'))
              ShioriSettingsGroup(
                title: label('캐스트 중계', 'Cast relay'),
                children: [
                  toggle('Cast', '캐스트 중계', 'Cast relay'),
                  field(
                    'CastListen',
                    '중계 수신 주소',
                    'Relay listen address',
                    empty: ':8788',
                  ),
                  field(
                    'CastPublicUrl',
                    'TV가 접근하는 주소',
                    'Address the TV reaches',
                    empty: '${assistant?['castDefaultPublicUrl'] ?? ''}',
                  ),
                  ShioriSettingRow(
                    key: const ValueKey('assistant-cast-status'),
                    title: label('상태', 'Status'),
                    subtitle: cast == null
                        ? label('꺼짐', 'Off')
                        : '${cast['public_url'] ?? ''}'.isEmpty
                        ? label(
                            '실행 중 · ${cast['listen']} · TV가 접근하는 주소 없음',
                            'Running · ${cast['listen']} · no address the TV reaches',
                          )
                        : label(
                            '실행 중 · ${cast['listen']} · ${cast['public_url']}',
                            'Running · ${cast['listen']} · ${cast['public_url']}',
                          ),
                  ),
                ],
              ),
            if (settings.containsKey('SniFragment'))
              ShioriSettingsGroup(
                title: label('네트워크', 'Network'),
                children: [
                  toggle('SniFragment', 'SNI 파편화', 'SNI fragmentation'),
                  field(
                    'SniFragments',
                    '조각 수',
                    'Fragments',
                    number: true,
                    minimum: 2,
                    maximum: 8,
                  ),
                  field(
                    'SniDelayMs',
                    '조각 사이 지연(ms)',
                    'Fragment delay (ms)',
                    number: true,
                    minimum: 0,
                    maximum: 50,
                  ),
                  toggle('Doh', 'DNS over HTTPS', 'DNS over HTTPS'),
                  field('DohUrl', 'DoH 주소', 'DoH address', check: _urlCheck),
                ],
              ),
            if (settings.containsKey('Wireguard'))
              ShioriSettingsGroup(
                title: label('WireGuard 출구 노드', 'WireGuard exit node'),
                children: [
                  toggle('Wireguard', 'WireGuard 출구 노드', 'WireGuard exit node'),
                  field(
                    'WireguardPort',
                    'UDP 포트',
                    'UDP port',
                    number: true,
                    minimum: 1,
                    maximum: 65535,
                  ),
                  field(
                    'WireguardDns',
                    'DNS 서버',
                    'DNS server',
                    check: _dnsCheck,
                    empty: label('시스템 리졸버', 'System resolver'),
                  ),
                  field(
                    'WireguardSubnet',
                    '터널 대역',
                    'Tunnel subnet',
                    check: _subnetCheck,
                  ),
                  toggle(
                    'WireguardAllowPrivate',
                    '사설 대역 접속 허용',
                    'Allow private destinations',
                  ),
                  ShioriSettingRow(
                    key: const ValueKey('assistant-wireguard-status'),
                    title: label('상태', 'Status'),
                    subtitle: wireguard?['enabled'] == true
                        ? label(
                            '실행 중 · UDP ${wireguard!['port']}',
                            'Running · UDP ${wireguard['port']}',
                          )
                        : (wireguard?['error'] ?? '') != ''
                        ? label(
                            '오류 · ${wireguard!['error']}',
                            'Error · ${wireguard['error']}',
                          )
                        : label('꺼짐', 'Off'),
                  ),
                  ShioriSettingRow(
                    key: const ValueKey('assistant-wireguard-peers'),
                    title: label('기기', 'Peers'),
                    subtitle: '${wireguard?['peers'] ?? 0}',
                  ),
                  for (final peer in peers)
                    ShioriSettingRow(
                      title: '${peer['label'] ?? ''}'.isEmpty
                          ? '${peer['address']}'
                          : '${peer['label']}',
                      subtitle: [
                        '${peer['address']}',
                        '${peer['fingerprint'] ?? ''}',
                        _seen(peer['last_seen']),
                      ].where((part) => part.isNotEmpty).join(' · '),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: label('기기 삭제', 'Remove peer'),
                        onPressed: busy ? null : () => _removePeer(peer),
                      ),
                    ),
                ],
              ),
            ShioriSettingsGroup(
              title: label('로그', 'Logs'),
              children: [
                toggle('Log', '요청 로그', 'Request logs'),
                toggle('Trace', '명령 추적', 'Command tracing'),
              ],
            ),
            ShioriSettingsGroup(
              title: label('모델', 'Models'),
              children: [
                for (final tool in assistant!['tools'] as List)
                  ShioriSettingRow(
                    key: ValueKey('assistant-tool-${tool['name']}'),
                    title: '${tool['name']}',
                    trailing: Icon(
                      tool['installed'] == true ? Icons.check : Icons.download,
                    ),
                    enabled: !busy && install?['busy'] != true,
                    onTap: () =>
                        run('/api/tools/install', {'name': tool['name']}),
                  ),
                if ((install?['error'] ?? '') != '')
                  ShioriSettingRow(title: '${install!['error']}'),
                if (install?['busy'] == true)
                  const ShioriProgressBar(height: 2),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
