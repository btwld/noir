import 'dart:ffi';
import 'dart:typed_data';

import 'package:noir/noir.dart';
import 'package:noir/noir_ffi.dart';
import 'package:noir/src/core/terminal_image.dart'
    show decodeTerminalImageForTesting;
import 'package:noir/src/ffi/native_symbols.dart';
import 'package:test/test.dart';

/// A native handle the fake library hands out for every decode.
const int _handle = 7;

void main() {
  group('TerminalImage creation releases an acquired handle', () {
    test('when reading metadata throws, exactly once, keeping that error', () {
      final native = _ImageNativeSymbols(
        info: (_) => throw StateError('info unavailable'),
      );

      expect(
        () => decodeTerminalImageForTesting(
          OpenTuiBindings.fromNativeSymbols(native),
          Uint8List.fromList(<int>[1]),
        ),
        throwsA(
          isA<FFIException>().having(
            (error) => error.message,
            'message',
            contains('info unavailable'),
          ),
        ),
      );
      expect(native.destroyed, <int>[_handle]);
    });

    test('when metadata names an unknown format, exactly once', () {
      final native = _ImageNativeSymbols(
        info: (fields) {
          fields[4] = 99;
          return 0;
        },
      );

      expect(
        () => decodeTerminalImageForTesting(
          OpenTuiBindings.fromNativeSymbols(native),
          Uint8List.fromList(<int>[1]),
        ),
        throwsA(
          isA<TerminalImageException>().having(
            (error) => error.code,
            'code',
            TerminalImageErrorCode.internalError,
          ),
        ),
      );
      expect(native.destroyed, <int>[_handle]);
    });

    test('when metadata reports a failure status, exactly once', () {
      final native = _ImageNativeSymbols(info: (_) => 4);

      expect(
        () => decodeTerminalImageForTesting(
          OpenTuiBindings.fromNativeSymbols(native),
          Uint8List.fromList(<int>[1]),
        ),
        throwsA(
          isA<TerminalImageException>().having(
            (error) => error.code,
            'code',
            TerminalImageErrorCode.malformedData,
          ),
        ),
      );
      expect(native.destroyed, <int>[_handle]);
    });

    test('a release that also fails cannot replace the first error', () {
      final native = _ImageNativeSymbols(
        info: (_) => 4,
        destroy: () => throw StateError('destroy failed'),
      );

      expect(
        () => decodeTerminalImageForTesting(
          OpenTuiBindings.fromNativeSymbols(native),
          Uint8List.fromList(<int>[1]),
        ),
        throwsA(
          isA<TerminalImageException>().having(
            (error) => error.code,
            'code',
            TerminalImageErrorCode.malformedData,
          ),
        ),
      );
      expect(native.destroyed, <int>[_handle]);
    });

    test('a decode failure that still returned a handle releases it', () {
      final native = _ImageNativeSymbols(decodeStatus: 4, info: (_) => 0);

      expect(
        () => decodeTerminalImageForTesting(
          OpenTuiBindings.fromNativeSymbols(native),
          Uint8List.fromList(<int>[1]),
        ),
        throwsA(isA<TerminalImageException>()),
      );
      expect(native.destroyed, <int>[_handle]);
    });

    test('a successful decode keeps the handle until dispose', () {
      final native = _ImageNativeSymbols(info: (_) => 0);
      final image = decodeTerminalImageForTesting(
        OpenTuiBindings.fromNativeSymbols(native),
        Uint8List.fromList(<int>[1]),
      );

      expect(native.destroyed, isEmpty);
      expect(image.info.format, ImageFormat.png);
      image
        ..dispose()
        ..dispose();
      expect(native.destroyed, <int>[_handle]);
    });
  });
}

/// Fakes the image entry points the creation path calls.
///
/// [info] fills the eight metadata fields and returns a status, or throws.
final class _ImageNativeSymbols implements OpenTuiNativeSymbols {
  _ImageNativeSymbols({
    required this.info,
    this.decodeStatus = 0,
    this.destroy,
  });

  final Object? Function(List<int> fields) info;
  final int decodeStatus;
  final void Function()? destroy;
  final List<int> destroyed = <int>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final arguments = invocation.positionalArguments;
    switch (invocation.memberName) {
      case #imageDecode:
        (arguments[2]! as Pointer<Uint32>).value = _handle;
        return decodeStatus;
      case #imageGetInfo:
        final fields = <int>[2, 1, 2, 1, 1, 0, 1, 0];
        final status = info(fields);
        final output = (arguments[1]! as Pointer<Uint32>).asTypedList(8);
        output.setAll(0, fields);
        return status is int ? status : 0;
      case #imageDestroy:
        destroyed.add(arguments[0]! as int);
        destroy?.call();
        return null;
      default:
        throw UnsupportedError(invocation.memberName.toString());
    }
  }
}
