import 'package:flutter/material.dart';

import '../../../data/notifications/notification_content_policy.dart';
import '../../../data/notifications/notification_ingest.dart';
import '../../../data/notifications/notification_review_repository.dart';

class NotificationReviewPage extends StatefulWidget {
  const NotificationReviewPage({super.key, required this.ingest});
  final NotificationIngest ingest;

  @override
  State<NotificationReviewPage> createState() => _NotificationReviewPageState();
}

class _NotificationReviewPageState extends State<NotificationReviewPage> {
  late Future<List<HeldNotification>> _items;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => _items = widget.ingest.reviewRepository!.load();

  Future<void> _restore(HeldNotification item) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.ingest.restoreHeld(item);
      if (!mounted) return;
      setState(_reload);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已加入待处理消息')));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('恢复失败，请稍后重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(HeldNotification item) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('永久删除这条通知？'),
        content: const Text('删除后无法从这里恢复。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.ingest.reviewRepository!.remove(item.id);
      if (mounted) setState(_reload);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('删除失败，请稍后重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('待确认与已过滤通知')),
    body: FutureBuilder<List<HeldNotification>>(
      future: _items,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Center(child: Text('读取失败，请返回后重试'));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final items = snapshot.data!;
        if (items.isEmpty) return const Center(child: Text('暂无待确认或已过滤通知'));
        return ListView.builder(
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            final draft = draftOf(item.captured);
            final body = draft?.body ?? '';
            final content = NotificationContentPolicy.contentWithoutSource(
              body,
              sender: draft?.origin.sender,
              groupName: draft?.origin.groupName,
              notificationTitle: draft?.notificationTitle,
            );
            return Card(
              child: ListTile(
                title: Text(
                  content.isEmpty ? '通知正文不可用' : content,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${item.disposition == NotificationDisposition.review ? '待确认' : '已过滤'} · ${item.reason}',
                ),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('消息内容'),
                    content: SingleChildScrollView(
                      child: SelectableText(content),
                    ),
                    actions: <Widget>[
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
                trailing: Wrap(
                  children: <Widget>[
                    IconButton(
                      tooltip: '恢复到待处理',
                      onPressed: _busy ? null : () => _restore(item),
                      icon: const Icon(Icons.unarchive_outlined),
                    ),
                    IconButton(
                      tooltip: '删除',
                      onPressed: _busy ? null : () => _delete(item),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
