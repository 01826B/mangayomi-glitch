part of 'live_sync_glitch.dart';

String liveSyncUnsyncedTitleGlitch(bool ko) =>
    ko ? '동기화되지 않는 항목' : 'Items not synced';

String liveSyncUnsyncedReasonTextGlitch(String code, bool ko) {
  switch (code) {
    case 'duplicate':
      return ko ? '같은 작품이 중복되어 있음' : 'Duplicate of another item';
    case 'identity_conflict':
      return ko ? '다른 항목과 주소가 겹칩니다.' : 'The address is used by another item.';
    case 'batch_too_large' || 'request_too_large':
      code = 'local_change_too_large';
    case 'base_revision' ||
        'stale_sequence' ||
        'stale_read_generation' ||
        'protocol_migration_review':
      return ko
          ? '서버 값과 다릅니다. 확인이 필요합니다.'
          : 'Differs from the server value and requires review.';
  }
  final text = _liveSyncErrorTextGlitch(code, ko);
  return text == _liveSyncErrorTextGlitch('', ko)
      ? (ko ? '서버가 거부했습니다: $code' : 'Rejected by the server: $code')
      : text;
}

String? liveSyncUnsyncedBlockedTextGlitch(String blocked, bool ko) =>
    switch (blocked) {
      'server' => ko ? '서버 업데이트 필요' : 'Server update required',
      'report' => ko ? '교체 준비에서 보고됨' : 'Reported by replacement preparation',
      'manual' => ko ? '다시 시도 불가' : 'Retry not available',
      _ => null,
    };

String liveSyncUnsyncedDetailGlitch(LiveSyncUnsyncedItemGlitch item, bool ko) =>
    [
      switch (item.kind) {
        'history' => ko ? '읽기 기록' : 'Reading record',
        'category' => ko ? '카테고리' : 'Category',
        'settings' => ko ? '설정' : 'Settings',
        _ => null,
      },
      item.chapter,
      item.source,
      if (item.other != null)
        ko ? '다른 항목: ${item.other}' : 'Other item: ${item.other}',
      if (item.at != null)
        DateFormat.yMd(ko ? 'ko' : 'en')
            .add_Hm()
            .format(DateTime.fromMillisecondsSinceEpoch(item.at!)),
      liveSyncUnsyncedBlockedTextGlitch(item.blocked, ko),
    ].nonNulls.where((part) => part.isNotEmpty).join(' · ');

class LiveSyncUnsyncedScreenGlitch extends ConsumerWidget {
  const LiveSyncUnsyncedScreenGlitch({super.key, this.retry});
  final Future<void> Function(Set<int> rows)? retry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final loaded = ref.watch(liveSyncUnsyncedProviderGlitch);
    final items = loaded.asData?.value ?? const [];
    final retryable = {
      for (final item in items)
        if (item.retry) item.rowId!,
    };
    Future<void> run(Set<int> rows) async {
      await (retry ??
          (rows) async {
            if (ref.read(liveSyncRuntimeProviderGlitch).busy) {
              botToast(_liveSyncErrorTextGlitch('sync_running', ko));
              return;
            }
            await ref
                .read(liveSyncRuntimeProviderGlitch.notifier)
                .resolveAll(only: rows);
          })(rows);
      ref.invalidate(liveSyncUnsyncedProviderGlitch);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(liveSyncUnsyncedTitleGlitch(ko)),
        actions: [
          if (retryable.isNotEmpty)
            IconButton(
              key: const ValueKey('live-sync-unsynced-retry-all'),
              tooltip: ko ? '모두 다시 시도' : 'Retry all',
              icon: const Icon(Symbols.sync_rounded),
              onPressed: () => run(retryable),
            ),
        ],
      ),
      body: loaded.when(
        skipLoadingOnReload: true,
        loading: () => const ShioriLoading(),
        error: (_, _) => ErrorState(
          message: ko ? '항목을 불러오지 못했습니다.' : 'Could not load the items.',
          onRetry: () => ref.invalidate(liveSyncUnsyncedProviderGlitch),
        ),
        data: (items) {
          if (items.isEmpty) {
            return ShioriEmptyState(
              icon: Symbols.cloud_done_rounded,
              title: ko ? '동기화되지 않는 항목 없음' : 'No unsynced items',
            );
          }
          final rows = <Object>[
            for (final group in liveSyncUnsyncedGroupsGlitch(
              items,
            ).entries) ...[group, ...group.value],
          ];
          return ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) => switch (rows[index]) {
              final LiveSyncUnsyncedItemGlitch item => ShioriListRow(
                key: ValueKey('live-sync-unsynced-$index'),
                title: item.title,
                subtitle: liveSyncUnsyncedDetailGlitch(item, ko),
                onTap: item.mangaId == null
                    ? null
                    : () => context.push(
                        '/manga-reader/detail',
                        extra: item.mangaId,
                      ),
                trailing: item.retry
                    ? IconButton(
                        tooltip: ko ? '다시 시도' : 'Retry',
                        icon: const Icon(Symbols.sync_rounded),
                        onPressed: () => run({item.rowId!}),
                      )
                    : null,
              ),
              final MapEntry<String, List<LiveSyncUnsyncedItemGlitch>> group =>
                ShioriSectionHeader(
                  title: liveSyncUnsyncedReasonTextGlitch(group.key, ko),
                  count: group.value.length,
                ),
              _ => const SizedBox.shrink(),
            },
          );
        },
      ),
    );
  }
}
