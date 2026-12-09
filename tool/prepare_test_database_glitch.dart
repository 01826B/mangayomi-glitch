import 'dart:ffi';
import 'dart:io';

import 'package:isar_community/isar.dart';

Future<void> main(List<String> args) async {
  final library = File(args.single).absolute;
  await library.parent.create(recursive: true);
  await Isar.initializeIsarCore(
    libraries: {Abi.current(): library.path},
    download: true,
  );
  stdout.writeln('Isar test library ready');
}
