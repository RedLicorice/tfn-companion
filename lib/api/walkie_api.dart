import 'pebble_api.dart';

/// The TALKIE app of a board: open or not, and with whom.
class Walkie {
  const Walkie({
    required this.open,
    required this.paired,
    required this.peer,
    required this.talking,
    required this.hearThem,
    required this.theyHearMe,
  });

  factory Walkie.fromJson(Map<String, dynamic> j) => Walkie(
    open: j['open'] as bool? ?? false,
    paired: j['paired'] as bool? ?? false,
    peer: j['peer'] as String? ?? '',
    talking: j['talk'] == 'none' ? '' : j['talk'] as String? ?? '',
    hearThem: j['hear_them'] == 1,
    theyHearMe: j['they_hear_me'] == 1,
  );

  final bool open;
  final bool paired;
  final String peer;

  /// Who talks now ("this board", "the other board"), "" for nobody.
  final String talking;
  final bool hearThem;
  final bool theyHearMe;

  Walkie copyWith({bool? hearThem, bool? theyHearMe}) => Walkie(
    open: open,
    paired: paired,
    peer: peer,
    talking: talking,
    hearThem: hearThem ?? this.hearThem,
    theyHearMe: theyHearMe ?? this.theyHearMe,
  );
}

typedef Friend = ({String name, String mac, bool near});
typedef Friends = ({String name, String mac, List<Friend> friends});

/// `/api/walkie`, `/api/friends` and `/ws/audio` (web_walkie.c).
extension WalkieApi on PebbleApi {
  Future<Walkie> walkie() async => Walkie.fromJson(await getJson('/api/walkie'));

  /// The app on the board takes the change a moment later: the answer can still have the old value.
  Future<void> setHearThem(bool on) => getJson('/api/walkie', {'set': 'hear_them', 'on': on ? '1' : '0'});
  Future<void> setTheyHearMe(bool on) => getJson('/api/walkie', {'set': 'they_hear_me', 'on': on ? '1' : '0'});

  Future<Friends> friends() async => _friends(await getJson('/api/friends'));

  Future<Friends> removeFriend(String mac) async => _friends(await getJson('/api/friends', {'rm': mac}));

  static Friends _friends(Map<String, dynamic> j) => (
    name: j['name'] as String? ?? '',
    mac: j['mac'] as String? ?? '',
    friends: [
      for (final f in (j['friends'] as List? ?? const []).cast<Map<String, dynamic>>())
        (name: f['name'] as String? ?? '', mac: f['mac'] as String? ?? '', near: f['near'] as bool? ?? false),
    ],
  );

  /// Sound both ways: 16-bit mono PCM at 8 kHz, 400 samples in each binary message.
  Uri get audioSocket => uri('/ws/audio').replace(scheme: 'ws');
}
