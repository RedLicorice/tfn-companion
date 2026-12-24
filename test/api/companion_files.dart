/// The two files of the companions, built as the firmware writes them (tc_master.c, apps/control/rm_store.inc).
library;

import 'dart:convert';
import 'dart:typed_data';

class _Out {
  final _b = BytesBuilder();
  void u8(int v) => _b.addByte(v);
  void u16(int v) => _b.add([v & 255, v >> 8]);
  void u32(int v) => _b.add([v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255]);
  void zeros(int n) => _b.add(Uint8List(n));
  void bytes(List<int> b) => _b.add(b);
  Uint8List take() => _b.takeBytes();
}

const mac = [0xc4, 0x9e, 0x7e, 0x10, 0xbe, 0xbc];

Uint8List companionsFile() {
  final o = _Out()..bytes([0x54, 0x4d, 2, 1]);
  final r = Uint8List(136)
    ..setAll(0, mac)
    ..setAll(6, utf8.encode('LAMP'))
    ..[39] = 3
    ..[48] = 1
    ..[50] = 0x2c
    ..[51] = 0x01
    ..[103] = 2
    ..setAll(104, [4, 2, 0, 0])
    ..setAll(108, [5, 7, 1, 0]);
  o.bytes(r);
  return o.take();
}

Uint8List remotesFile() {
  final o = _Out()
    ..u32(0x524d3102)
    ..u8(1)
    ..name('TV', 24)
    ..bytes(mac)
    ..u8(4)
    ..u8(4);
  void ir(String name, int protocol, List<int> raw) {
    o
      ..name(name, 20)
      ..u8(0)
      ..u8(protocol)
      ..u8(0)
      ..u16(12)
      ..u32(0x1f)
      ..u32(0xa2)
      ..u32(0)
      ..bytes([0xab, 0xc0])
      ..zeros(30)
      ..zeros(12)
      ..u32(38000)
      ..u8(38)
      ..u16(raw.length);
    raw.forEach(o.u16);
  }

  ir('POWER', 1, []);
  ir('ODD', 0, [0x8000 | 900, 450]);
  o
    ..name('LIGHT', 20)
    ..u8(1)
    ..bytes(mac)
    ..u8(5)
    ..u8(3)
    ..name('GATE', 20)
    ..u8(3)
    ..bytes(mac)
    ..u8(9)
    ..u8(0)
    ..u8(1)
    ..u8(6)
    ..u16(24)
    ..bytes([1, 2, 3])
    ..zeros(13)
    ..u16(350)
    ..u16(1050)
    ..u32(10800)
    ..u16(1)
    ..u16(0x8000 | 350);
  return o.take();
}

extension on _Out {
  void name(String s, int n) => bytes(Uint8List(n)..setAll(0, utf8.encode(s)));
}
