import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api/files_api.dart';
import '../api/pebble_api.dart';
import 'common.dart';

/// Lets the user pick files of the iPhone; an empty list when they pick none.
final pickFilesProvider = Provider<Future<List<Outgoing>> Function({String? type})>(
  (ref) =>
      ({type}) async => [
        for (final f in await openFiles(
          acceptedTypeGroups: [
            if (type != null) XTypeGroup(uniformTypeIdentifiers: [type]),
          ],
        ))
          (name: f.name, size: await f.length(), read: f.openRead, changed: await f.lastModified()),
      ],
);

/// Opens the share sheet of iOS with a file: save it to Files, or send it.
final shareProvider = Provider<Future<void> Function(File)>(
  (ref) =>
      (file) => SharePlus.instance.share(ShareParams(files: [XFile(file.path)])),
);

/// A new empty folder for the files of one task.
final scratchProvider = Provider<Future<Directory> Function()>(
  (ref) =>
      () async => (await getTemporaryDirectory()).createTemp('g-os-'),
);

/// A name of the board as a file name of the iPhone.
String safeName(String name) => switch (name.replaceAll(RegExp(r'[/\\:\x00-\x1f]'), '_')) {
  '' || '.' || '..' => 'file',
  final n => n,
};

/// Runs [work] behind a progress dialog, with a Cancel button unless the device must finish what it began. Null when it
/// failed (the reason is shown) or was stopped.
Future<T?> withProgress<T>(BuildContext context, Future<T> Function(Transfer t) work, {bool canCancel = true}) async {
  final transfer = Transfer();
  final navigator = Navigator.of(context, rootNavigator: true);
  final dialog = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TransferDialog(transfer, canCancel: canCancel),
  );
  unawaited(navigator.push(dialog));
  try {
    return await attempt(context, () => work(transfer));
  } finally {
    if (dialog.isActive) navigator.removeRoute(dialog);
  }
}

/// Gets a file with [fetch] and hands it to the share sheet.
Future<void> fetchAndShare(
  BuildContext context,
  WidgetRef ref,
  String name,
  Future<void> Function(File to, Transfer t) fetch,
) async {
  final share = ref.read(shareProvider);
  final folder = await ref.read(scratchProvider)();
  try {
    if (!context.mounted) return;
    final file = await withProgress(context, (t) async {
      final to = File('${folder.path}/${safeName(name)}');
      await fetch(to, t);
      return to;
    });
    if (file != null) await share(file);
  } finally {
    await folder.delete(recursive: true);
  }
}

class _TransferDialog extends StatelessWidget {
  const _TransferDialog(this.transfer, {required this.canCancel});
  final Transfer transfer;
  final bool canCancel;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      content: ValueListenableBuilder(
        valueListenable: transfer.progress,
        builder: (context, now, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(now.what.isEmpty ? 'Working' : now.what, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 16),
            // All sent, and the board still works on it: no end to show.
            LinearProgressIndicator(value: now.done == 1 ? null : now.done),
          ],
        ),
      ),
      actions: [if (canCancel) TextButton(onPressed: transfer.cancel, child: const Text('Cancel'))],
    ),
  );
}
