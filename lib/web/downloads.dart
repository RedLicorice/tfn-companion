import 'dart:convert';
import 'dart:io';

import '../api/pebble_api.dart';

/// The name of the JavaScript channel of [pageScript].
const downloadChannel = 'TfnDownload';

/// Added to each page of a board: hides the page's own menu (the app shows it), and hands downloads to the app, which
/// a web view cannot save by itself. A link to a file sends its address; a file the page made (a blob) its bytes.
const pageScript =
    '''
(() => {
  if (window.__tfn) return;
  window.__tfn = true;
  const css = document.createElement('style');
  css.textContent = 'body>header,body>nav{display:none}';
  document.head.appendChild(css);
  const send = m => $downloadChannel.postMessage(JSON.stringify(m));
  const save = async a => {
    const name = a.download || '';
    if (!/^(blob|data):/.test(a.href)) return send({name, url: a.href});
    const blob = await (await fetch(a.href)).blob();
    const reader = new FileReader();
    reader.onload = () => send({name, data: reader.result.split(',')[1] || ''});
    reader.readAsDataURL(blob);
  };
  document.addEventListener('click', e => {
    const a = e.target.closest && e.target.closest('a[download]');
    if (a && a.href) { e.preventDefault(); save(a); }
  }, true);
  const click = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (this.hasAttribute('download')) save(this); else click.call(this);
  };
})();
''';

/// Saves what a page wants to download into [directory]. [message] comes from [pageScript] of a page at [page]; a
/// file is fetched from the board only, never from another address the page names.
Future<File> saveDownload(
  String message, {
  required Uri page,
  required PebbleApi api,
  required Directory directory,
}) async {
  final m = jsonDecode(message) as Map<String, dynamic>;
  final data = m['data'] as String?;
  if (data != null) {
    return File('${directory.path}/${fileName(m['name'] as String? ?? '')}').writeAsBytes(base64Decode(data));
  }
  final url = Uri.parse(m['url'] as String);
  if (url.authority != page.authority) throw const BoardError('The page points to a file elsewhere.');
  final response = await api.download(api.base.replace(path: url.path, query: url.hasQuery ? url.query : null));
  final query = url.queryParameters['path'];
  final named = m['name'] as String? ?? '';
  final file = File(
    '${directory.path}/${fileName(named.isNotEmpty ? named : (query ?? Uri.decodeComponent(url.path)))}',
  );
  try {
    await response.stream.timeout(api.timeout).pipe(file.openWrite());
  } on Exception {
    throw const Unreachable('The device stopped in the middle of the file.');
  }
  return file;
}

/// The last part of a path, safe as a file name.
String fileName(String path) {
  final name = path.split(RegExp(r'[/\\]')).last.replaceAll(RegExp(r'[\x00-\x1f:]'), '_');
  return name.isEmpty || name == '.' || name == '..' ? 'download' : name;
}
