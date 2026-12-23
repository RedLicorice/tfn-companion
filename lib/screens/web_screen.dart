import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../api/pebble_api.dart';
import '../devices/devices.dart';
import '../web/downloads.dart';
import '../web/loopback.dart';
import 'common.dart';

typedef WebAccess = ({Uri base, PebbleApi api, String? session});

/// Where the web view finds a board: always a 127.0.0.1 port, with a session when the board has a password.
final webAccessProvider = FutureProvider.autoDispose.family<WebAccess, String>((ref, id) async {
  final route = await ref.watch(routeProvider(id).future);
  final session = await route.api.login();
  if (route.bluetooth) return (base: route.api.base, api: route.api, session: session);
  final loopback = await Loopback.open(route.api.base);
  if (ref.mounted) {
    ref.onDispose(loopback.close);
  } else {
    await loopback.close();
  }
  return (base: loopback.base, api: route.api, session: session);
});

/// One section of a board's web pages.
class WebScreen extends ConsumerWidget {
  const WebScreen({required this.deviceId, required this.section, super.key});

  final String deviceId;
  final Section section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(webAccessProvider(deviceId));
    return Scaffold(
      appBar: AppBar(title: Text(section.title)),
      body: switch (access) {
        AsyncValue(:final value?) => _Page(key: ValueKey(value.base), access: value, path: section.path),
        AsyncValue(:final error?) => ErrorPane(
          error: error,
          deviceId: deviceId,
          onRetry: () => ref.invalidate(routeProvider(deviceId)),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _Page extends StatefulWidget {
  const _Page({required this.access, required this.path, super.key});

  final WebAccess access;
  final String path;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late final WebViewController _web;
  int _progress = 0;
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _web = WebViewController.fromPlatformCreationParams(
      WebKitWebViewControllerCreationParams(allowsInlineMediaPlayback: true, mediaTypesRequiringUserAction: const {}),
      // Only the board's own pages load here; iOS still asks the user for the microphone itself.
      onPermissionRequest: (request) => request.grant(),
    );
    unawaited(_open());
  }

  Future<void> _open() async {
    await _web.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _web.setBackgroundColor(const Color(0xff0d0f1e));
    await _web.addJavaScriptChannel(downloadChannel, onMessageReceived: (m) => _download(m.message));
    await _web.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (r) => !r.isMainFrame || Uri.tryParse(r.url)?.authority == widget.access.base.authority
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageStarted: (_) => _set(() => _failed = false),
        onProgress: (p) => _set(() => _progress = p),
        onPageFinished: (_) => _web.runJavaScript(pageScript),
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? false) _set(() => _failed = true);
        },
      ),
    );
    await _web.setOnJavaScriptAlertDialog((r) => _ask(r.message, cancel: false));
    await _web.setOnJavaScriptConfirmDialog((r) => _ask(r.message));
    final session = widget.access.session;
    if (session != null) {
      await WebViewCookieManager().setCookie(
        WebViewCookie(name: 'tfn_s', value: session, domain: widget.access.base.host),
      );
    }
    await _load();
  }

  Future<void> _load() => _web.loadRequest(widget.access.base.resolve(widget.path));

  void _set(VoidCallback change) {
    if (mounted) setState(change);
  }

  Future<bool> _ask(String message, {bool cancel = true}) async {
    if (!mounted) return false;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(message),
        actions: [
          if (cancel) TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('OK')),
        ],
      ),
    );
    return yes ?? false;
  }

  Future<void> _download(String message) async {
    if (_saving) return;
    _set(() => _saving = true);
    try {
      final file = await saveDownload(
        message,
        page: widget.access.base,
        api: widget.access.api,
        directory: await getTemporaryDirectory(),
      );
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
      await file.delete();
    } on Exception catch (e) {
      if (mounted) showError(context, e);
    } finally {
      _set(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('The page did not load.'),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('Try again')),
          ],
        ),
      );
    }
    return Column(
      children: [
        if (_saving)
          const LinearProgressIndicator()
        else if (_progress < 100)
          LinearProgressIndicator(value: _progress / 100),
        Expanded(child: WebViewWidget(controller: _web)),
      ],
    );
  }
}
