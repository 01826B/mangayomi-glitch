import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

class ShioriPageHeader extends StatelessWidget {
  const ShioriPageHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => AppBar(
    primary: false,
    automaticallyImplyLeading: false,
    centerTitle: false,
    title: Text(
      title,
      style: context.shiori.text.screenTitle.copyWith(
        color: context.shiori.color.fg,
      ),
    ),
  );
}
