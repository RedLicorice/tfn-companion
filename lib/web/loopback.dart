import 'dart:async';
import 'dart:io';

/// A 127.0.0.1 port that leads to a board on the network, as the relay's proxy does over Bluetooth. Web views treat
/// 127.0.0.1 as a secure origin, so the board's plain HTTP pages may use the microphone (the walkie).
class Loopback {
  Loopback._(this._server, this._host, this._port) {
    _server.listen(_serve);
  }

  static Future<Loopback> open(Uri board) async =>
      Loopback._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), board.host, board.port);

  final ServerSocket _server;
  final String _host;
  final int _port;
  final _open = <Socket>{};

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> _serve(Socket page) async {
    _open.add(page);
    final Socket board;
    try {
      board = await Socket.connect(_host, _port, timeout: const Duration(seconds: 10));
    } on SocketException {
      _drop(page);
      return;
    }
    _open.add(board);
    void end() {
      _drop(page);
      _drop(board);
    }

    // addStream keeps the pace of the slower side; the sockets close when either side ends.
    unawaited(board.addStream(page).then((_) => board.close(), onError: (_) => end()));
    unawaited(page.addStream(board).whenComplete(end).catchError((_) {}));
    unawaited(page.done.catchError((_) {}));
    unawaited(board.done.catchError((_) {}));
  }

  /// Whether the port still accepts connections.
  Future<bool> alive() async {
    try {
      (await Socket.connect(InternetAddress.loopbackIPv4, _server.port, timeout: const Duration(seconds: 2))).destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  void _drop(Socket s) {
    if (_open.remove(s)) s.destroy();
  }

  Future<void> close() async {
    await _server.close();
    [..._open].forEach(_drop);
  }
}
