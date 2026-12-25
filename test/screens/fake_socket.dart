import 'dart:async';

import 'package:async/async.dart' show DelegatingStreamSink;
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class FakeSocket extends StreamChannelMixin<Object?> implements WebSocketChannel {
  final incoming = StreamController<Object?>();
  final outgoing = StreamController<Object?>();
  late final List<Object?> sent = [];

  /// The device has no such socket.
  final bool broken;

  FakeSocket({this.broken = false}) {
    outgoing.stream.listen(sent.add);
  }

  @override
  Future<void> get ready async {
    if (broken) throw WebSocketChannelException('404');
  }

  @override
  Stream<Object?> get stream => incoming.stream;
  @override
  WebSocketSink get sink => _Sink(outgoing.sink);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
}

class _Sink extends DelegatingStreamSink<Object?> implements WebSocketSink {
  _Sink(super.sink);
  @override
  Future<void> close([int? closeCode, String? closeReason]) => super.close();
}
