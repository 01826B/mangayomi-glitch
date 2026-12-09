import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/chapter.dart';

part 'download.g.dart';

@collection
@Name("Download")
class Download {
  Id? id;

  int? succeeded;

  int? failed;

  int? total;

  @Index()
  bool? isDownload;

  bool? isStartDownload;

  String? transferPlan; // GLITCH
  String? phase;
  int generation = 0;
  int attempts = 0;
  int retryAt = 0;
  String? detail;

  final chapter = IsarLink<Chapter>();

  Download({
    this.id = 0,
    this.generation = 0, // GLITCH
    required this.succeeded,
    required this.failed,
    required this.total,
    required this.isDownload,
    required this.isStartDownload,
  });
  Download.fromJson(Map<String, dynamic> json) {
    failed = json['failed'];
    id = json['id'];
    isDownload = json['isDownload'];
    isStartDownload = json['isStartDownload'];
    succeeded = json['succeeded'];
    total = json['total'];
  }

  Map<String, dynamic> toJson() => {
    'failed': failed,
    'id': id,
    'isDownload': isDownload,
    'isStartDownload': isStartDownload,
    'succeeded': succeeded,
    'total': total,
  };
}
