import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// A row that opens the one place where a Glitch feature is configured.
///
/// In-context panels (the reader, a series sheet, the Assistant screen) link
/// here instead of repeating the feature's global rows. [section] is an id of
/// `GlitchSectionGlitch` (`upscale`, `upscale-manga`, `translate`, ...) and
/// opens `/glitchSection`; [route] opens a dedicated screen such as
/// `/glitchModels`. Give exactly one of them.
class GlitchSettingsLinkRowGlitch extends StatelessWidget {
  const GlitchSettingsLinkRowGlitch({
    super.key,
    required this.title,
    this.section,
    this.route,
    this.subtitle,
    this.icon,
  }) : assert((section == null) != (route == null));

  final String title;
  final String? section, route, subtitle;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => ShioriSettingRow(
    title: title,
    subtitle: subtitle,
    icon: icon,
    trailing: const Icon(Symbols.chevron_right_rounded),
    onTap: () => section != null
        ? context.push('/glitchSection', extra: section)
        : context.push(route!),
  );
}
