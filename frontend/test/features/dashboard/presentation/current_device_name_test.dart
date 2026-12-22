import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/data/current_device_name_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.syncter/device_name');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('macOSComputerName', () {
    test('uses the Sharing name from the native channel', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'computerName');
        return "  Alex's MacBook Pro  ";
      });
      expect(await macOSComputerName(channel: channel), "Alex's MacBook Pro");
    });

    test('returns null when the name is empty', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => '  ');
      expect(await macOSComputerName(channel: channel), isNull);
    });

    test('returns null when the channel fails', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'failed');
      });
      expect(await macOSComputerName(channel: channel), isNull);
    });
  });

  group('phoneDeviceName', () {
    test('uses the native device name and trims it', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'deviceName');
        return '  Pixel 9  ';
      });
      expect(await phoneDeviceName(channel: channel), 'Pixel 9');
    });

    test('returns null when the name is empty or the channel fails', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => '  ');
      expect(await phoneDeviceName(channel: channel), isNull);
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'failed');
      });
      expect(await phoneDeviceName(channel: channel), isNull);
    });
  });

  group('prettyHostnameFromMachineInfo', () {
    test('reads quoted and unquoted pretty host names', () {
      expect(
        prettyHostnameFromMachineInfo('PRETTY_HOSTNAME="Alex Laptop"\n'),
        'Alex Laptop',
      );
      expect(
        prettyHostnameFromMachineInfo("PRETTY_HOSTNAME='Alex Laptop'\n"),
        'Alex Laptop',
      );
      expect(
        prettyHostnameFromMachineInfo('PRETTY_HOSTNAME=Alex-Laptop\n'),
        'Alex-Laptop',
      );
      expect(
        prettyHostnameFromMachineInfo('# comment\nCHASSIS=laptop\n'),
        isNull,
      );
      expect(prettyHostnameFromMachineInfo('PRETTY_HOSTNAME=""\n'), isNull);
    });
  });

  group('linuxComputerName', () {
    late Directory temp;
    setUp(() {
      temp = Directory.systemTemp.createTempSync('syncter_device_name_');
    });
    tearDown(() {
      temp.deleteSync(recursive: true);
    });

    test('prefers the pretty host name', () async {
      final file = File('${temp.path}/machine-info');
      await file.writeAsString('PRETTY_HOSTNAME="Alex Laptop"\n');
      expect(
        await linuxComputerName(
          machineInfoPath: file.path,
          hostname: 'alex-laptop',
        ),
        'Alex Laptop',
      );
    });

    test('uses the host name as is when no pretty name is set', () async {
      final missing = '${temp.path}/missing';
      expect(
        await linuxComputerName(machineInfoPath: missing, hostname: 'alex-box'),
        'alex-box',
      );
      final file = File('${temp.path}/machine-info');
      await file.writeAsString('CHASSIS=laptop\n');
      expect(
        await linuxComputerName(
          machineInfoPath: file.path,
          hostname: 'alex-box',
        ),
        'alex-box',
      );
    });

    test('returns null when the host name is empty', () async {
      expect(
        await linuxComputerName(
          machineInfoPath: '${temp.path}/missing',
          hostname: '  ',
        ),
        isNull,
      );
    });
  });

  group('windowsComputerName', () {
    test('shows the host name as is', () {
      expect(windowsComputerName(hostname: 'DESKTOP-AB12CD'), 'DESKTOP-AB12CD');
      expect(
        windowsComputerName(hostname: '  DESKTOP-AB12CD  '),
        'DESKTOP-AB12CD',
      );
      expect(windowsComputerName(hostname: ''), isNull);
    });
  });
}
