import 'package:material_ui/material_ui.dart';

class ChapterTitleGlitch extends StatelessWidget {
  const ChapterTitleGlitch({super.key, required this.text, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
}
