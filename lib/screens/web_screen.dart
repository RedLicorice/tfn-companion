import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../api/pebble_api.dart';
import '../devices/devices.dart';
import '../web/downloads.dart';
import '../web/loopback.dart';
import 'common.dart';

typedef WebAccess = ({Uri base, PebbleApi api, Session? session});

/// Where the web view finds a board: always a 127.0.0.1 port, with a session when the board has a password.
final webAccessProvider = FutureProvider.autoDispose.family<WebAccess, String>((ref, id) async {
  final route = await ref.watch(routeProvider(id).future);
  // The way may be minutes old: check who answers before the password goes there.
  if (await route.api.identity() != id) throw const Unreachable();
  final session = await route.api.login();
  if (route.bluetooth) return (base: route.api.base, api: route.api, session: session);
  final loopback = await Loopback.open(route.api.base);
  if (!ref.mounted) {
    await loopback.close();
    return (base: loopback.base, api: route.api, session: session);
  }
  // iOS can close the listening sockets of a suspended app: open a new one then.
  final events = ref.watch(networkEventsProvider).listen((_) async {
    if (!await loopback.alive() && ref.mounted) ref.invalidateSelf();
  });
  ref.onDispose(() {
    events.cancel();
    loopback.close();
  });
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
      body: DevicePane(
        deviceId: deviceId,
        value: access,
        builder: (value) => _Page(
          key: ValueKey(value.base),
          access: value,
          path: section.path,
          onRetry: () => ref.invalidate(routeProvider(deviceId)),
        ),
      ),
    );
  }
}

class _Page extends StatefulWidget {
  const _Page({required this.access, required this.path, required this.onRetry, super.key});

  final WebAccess access;
  final String path;

  /// Finds another way to the device; the page then starts over.
  final VoidCallback onRetry;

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
        onNavigationRequest: _allow,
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
    // Cookies ignore the port, and every board is at 127.0.0.1: never leave one board's session to another.
    await WebViewCookieManager().clearCookies();
    final session = widget.access.session;
    if (session != null) {
      await WebViewCookieManager().setCookie(
        WebViewCookie(name: session.name, value: session.value, domain: widget.access.base.host),
      );
    }
    await _load();
  }

  /// Only the board's pages open here, in any frame: the page may use the microphone and has the board's session.
  /// Links to elsewhere open in the browser.
  NavigationDecision _allow(NavigationRequest r) {
    final url = Uri.tryParse(r.url);
    if (url == null) return NavigationDecision.prevent;
    if (url.authority == widget.access.base.authority) return NavigationDecision.navigate;
    if (r.isMainFrame && (url.scheme == 'https' || url.scheme == 'http')) {
      unawaited(launchUrl(url, mode: LaunchMode.externalApplication));
    }
    return NavigationDecision.prevent;
  }

  Future<void> _load() => _web.loadRequest(widget.access.base.resolve(widget.path));

  @override
  void dispose() {
    unawaited(WebViewCookieManager().clearCookies());
    super.dispose();
  }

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
            FilledButton(onPressed: widget.onRetry, child: const Text('Try again')),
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
