import 'package:html/parser.dart' as html;

import 'files_api.dart';
import 'pebble_api.dart';

/// Whether an installed app can run.
enum AppState {
  ok(''),
  dev('Developer'),
  badSig('No valid signature'),
  badAbi('Needs another firmware'),
  badKind('For another device'),
  badFile('Damaged'),
  stopped('Stopped the device');

  const AppState(this.words);
  final String words;

  bool get runs => this == ok || this == dev;

  static AppState parse(String? s) => switch (s) {
    'dev' => dev,
    'bad_sig' => badSig,
    'bad_abi' => badAbi,
    'bad_kind' => badKind,
    'bad_file' => badFile,
    'stopped' => stopped,
    _ => ok,
  };
}

class InstalledApp {
  InstalledApp.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String? ?? '',
      version = j['ver'] as String? ?? '',
      group = j['group'] as String? ?? '',
      place = j['place'] == 'card' ? Storage.card : Storage.board,
      state = AppState.parse(j['state'] as String?),
      size = j['bytes'] as int? ?? 0,
      memory = j['ram'] as int? ?? 0,
      required = j['req'] as bool? ?? false,
      hasAccount = j['form'] as bool? ?? false;

  final String id;
  final String name;
  final String version;
  final String group;
  final Storage place;
  final AppState state;
  final int size;
  final int memory;

  /// The board's profile needs it: it cannot be removed.
  final bool required;

  /// It has a form for an account.
  final bool hasAccount;
}

typedef Space = ({int total, int free});

/// `/api/apps`: the app files installed on a board.
class BoardApps {
  BoardApps.fromJson(Map<String, dynamic> j)
    : kind = j['kind'] as String? ?? '',
      developer = j['dev'] as bool? ?? false,
      board = _space(j['board'])!,
      card = (j['card'] as Map?)?['in'] == true ? _space(j['card']) : null,
      apps = [for (final a in j['apps'] as List? ?? const []) InstalledApp.fromJson(a as Map<String, dynamic>)]
        ..sort((a, b) => a.name.compareTo(b.name));

  static Space? _space(Object? j) => (total: (j as Map?)?['total'] as int? ?? 0, free: j?['free'] as int? ?? 0);

  /// The board kind that its app files are made for.
  final String kind;

  /// Apps with no trusted signature may run.
  final bool developer;
  final Space board;

  /// Null without a card.
  final Space? card;
  final List<InstalledApp> apps;
}

/// One value of the account of an app. A secret is never sent back: only that it is [set].
typedef AccountField = ({String key, String label, bool secret, bool set, String value, List<String> choices});

/// The account of an app: what it says, its fields, and the login page of its service when it has one.
class AppAccount {
  AppAccount({required this.title, required this.status, required this.help, required this.fields, this.login});

  /// Reads the form of `/app/<id>` (tfn_web.c form_get), the only place that has it.
  factory AppAccount.parse(String page) {
    final body = html.parse(page).body!;
    final notes = body.querySelectorAll('p.i').map((p) => p.text.trim()).toList();
    final title = body.querySelector('h2')?.text ?? '';
    final form = body.querySelector('form');
    final login = body.querySelectorAll('a.b').where((a) => a.text == 'LOG IN').firstOrNull;
    if (title.isEmpty || (form == null && login == null)) {
      throw BoardError(notes.firstOrNull ?? 'This app has no account.');
    }
    const says = 'The app says: ';
    return AppAccount(
      title: title.replaceFirst(RegExp(r': the account$'), ''),
      status: notes.where((n) => n.startsWith(says)).firstOrNull?.substring(says.length) ?? '',
      help: notes.where((n) => !n.startsWith(says)).join('\n\n'),
      login: Uri.tryParse(login?.attributes['href'] ?? ''),
      fields: [
        for (final row in form?.querySelectorAll('div.f') ?? const [])
          if (row.querySelector('input[name],select[name]') case final input?)
            (
              key: input.attributes['name']!,
              label: row.querySelector('span.n')?.text ?? input.attributes['name']!,
              secret: input.attributes['type'] == 'password',
              set: (input.attributes['placeholder'] ?? '').isNotEmpty,
              value: input.localName == 'select'
                  ? (input.querySelector('option[selected]') ?? input.querySelector('option'))?.text ?? ''
                  : input.attributes['value'] ?? '',
              choices: [for (final o in input.querySelectorAll('option')) o.text],
            ),
      ],
    );
  }

  final String title;
  final String status;
  final String help;
  final List<AccountField> fields;
  final Uri? login;
}

/// The files of one app, checked before the first byte goes out.
class AppPackage {
  AppPackage._(this.id, this.files);

  /// In the order the board wants them.
  static const _names = ['manifest.txt', 'app.elf', 'icon.bin', 'sig', 'watch.elf', _moreSignatures];

  /// Optional: the device installs the app also when it does not take this file.
  static const _moreSignatures = 'sigs';

  final String id;
  final List<Outgoing> files;

  /// Throws a [BoardError] when [picked] are not one app for a board of this [kind].
  static Future<AppPackage> open(List<Outgoing> picked, String kind) async {
    final by = {for (final f in picked) f.name: f};
    final manifest = by['manifest.txt'];
    if (manifest == null || !by.containsKey('app.elf')) {
      throw const BoardError('Pick at least manifest.txt and app.elf of one app.');
    }
    final text = String.fromCharCodes([await for (final b in manifest.read()) ...b]);
    String? value(String key) => RegExp('^$key=(\\w+)\\s*\$', multiLine: true).firstMatch(text)?.group(1);
    final id = value('id');
    if (id == null) throw const BoardError('manifest.txt has no id.');
    final made = value('kind');
    if (made != null && kind.isNotEmpty && made != kind) {
      throw BoardError('This app is for $made, the device is $kind.');
    }
    return AppPackage._(id, [for (final n in _names) ?by[n]]);
  }
}

/// `/api/apps` and `/app/<id>` (tfn_web.c).
extension AppsApi on PebbleApi {
  /// The board checks every file of an app before it installs or moves it.
  static const _checking = Duration(minutes: 2);

  Future<BoardApps> installedApps() async => BoardApps.fromJson(await getJson('/api/apps'));

  Future<String> _op(Map<String, String> query, {Duration work = Duration.zero}) async =>
      (await post('/api/apps', query: query, work: work))['msg'] as String? ?? '';

  /// These answer with the board's own words.
  Future<String> moveApp(String id, Storage to) =>
      _op({'op': 'move', 'id': id, 'place': to == Storage.card ? 'card' : 'board'}, work: _checking);

  Future<String> removeApp(String id) => _op({'op': 'rm', 'id': id});

  /// There is no way to turn it on from here: the board wants a finger on its own screen.
  Future<String> developerOff() => _op({'op': 'dev', 'on': '0'});

  Future<String> installApp(AppPackage app, Storage to, {Transfer? transfer}) async {
    final place = to == Storage.card ? 'card' : 'board';
    for (final f in app.files) {
      try {
        await post(
          '/api/apps',
          query: {'op': 'put', 'id': app.id, 'file': f.name, 'place': place},
          body: f.read(),
          length: f.size,
          what: f.name,
          transfer: transfer,
        );
      } on BoardError {
        if (f.name != AppPackage._moreSignatures) rethrow;
      }
    }
    return _op({'op': 'commit', 'id': app.id, 'place': place}, work: _checking);
  }

  Future<AppAccount> account(String id) async => AppAccount.parse(await getPage('/app/$id'));

  /// The board keeps the value of a field that comes empty.
  Future<void> saveAccount(String id, Map<String, String> values) => command('/app/$id', form: values);

  Future<void> logOut(String id) => command('/app/$id', form: {'op': 'logout'});
}
