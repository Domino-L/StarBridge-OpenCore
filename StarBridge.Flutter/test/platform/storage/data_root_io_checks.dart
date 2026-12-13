import 'dart:convert';
import 'dart:io';

import 'package:starbridge_flutter/platform/storage/starbridge_data_root.dart';

import '../../support/data_root_fixture.dart';

void _equal(Object? actual, Object? expected) {
  if (actual != expected) throw StateError('Expected $expected; got $actual');
}

final class _LocatorProbe implements File {
  _LocatorProbe(this.file, {this.unreadable = false});
  final File file;
  final bool unreadable;
  int reads = 0;
  @override
  FileStat statSync() => file.statSync();
  @override
  String readAsStringSync({Encoding encoding = utf8}) {
    reads++;
    if (unreadable) {
      throw FileSystemException('Synthetic denied read', file.path);
    }
    return file.readAsStringSync(encoding: encoding);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Also runnable with the SDK executable when Flutter's SDK lock is blocked.
Map<String, void Function()> dataRootIoChecks() {
  void fixture(void Function(DataRootFixture) body) {
    final f = DataRootFixture();
    try {
      body(f);
    } finally {
      f.dispose();
    }
  }

  return {
    'leftover file temp is retried and completed copy is retained': () =>
        fixture((f) {
          final source = f.oldFile('ui-sidebar')..writeAsStringSync('complete');
          f.select();
          final temporary = f.newFile('ui-sidebar.carry-tmp')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('trunc');
          _equal(f.newFile('ui-sidebar').existsSync(), false);
          final target = f.resolver.resolveFile(source);
          _equal(target.readAsStringSync(), 'complete');
          _equal(temporary.existsSync(), false);
          source.writeAsStringSync('new bootstrap value');
          final restarted = StarBridgeDataRoot(
            environment: {'LOCALAPPDATA': '${f.temp.path}/local'},
          );
          _equal(restarted.resolveFile(source).readAsStringSync(), 'complete');
        }),
    'partial directory copy retries missing files despite existing folder':
        () => fixture((f) {
          final source = f.oldDirectory('ui-home-shelves')..createSync();
          f.oldFile('ui-home-shelves/first.json').writeAsStringSync('original');
          f
              .oldFile('ui-home-shelves/second.json')
              .writeAsStringSync('complete');
          f.select();
          f.newFile('ui-home-shelves/first.json')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('already published');
          final temporary = f.newFile('ui-home-shelves/second.json.carry-tmp')
            ..writeAsStringSync('trunc');
          f.resolver.resolveDirectory(source);
          _equal(
            f.newFile('ui-home-shelves/first.json').readAsStringSync(),
            'already published',
          );
          _equal(
            f.newFile('ui-home-shelves/second.json').readAsStringSync(),
            'complete',
          );
          _equal(temporary.existsSync(), false);
          _equal(
            f
                .newFile(
                  '.flutter-bootstrap-carry-over-v1/ui-home-shelves.carried',
                )
                .existsSync(),
            true,
          );
        }),
    'bootstrap locator with trailing slash never migrates into itself': () =>
        fixture((f) {
          final source = f.oldFile('ui-sidebar')..writeAsStringSync('saved');
          f.select('${f.bootstrap.path}/');
          _equal(f.resolver.resolveFile(source).path, source.path);
          _equal(
            Directory('${f.bootstrap.path}/.flutter-bootstrap-carry-over-v1')
                .existsSync(),
            false,
          );
        }),
    'nested chosen root does not recursively copy its own destination': () =>
        fixture((f) {
          final source = f.oldDirectory('Diagnostics')..createSync();
          f.oldFile('Diagnostics/log.jsonl').writeAsStringSync('line');
          f.select('${source.path}/moved');
          final target = f.resolver.resolveDirectory(source);
          _equal(File('${target.path}/log.jsonl').readAsStringSync(), 'line');
          _equal(Directory('${target.path}/moved').existsSync(), false);
        }),
    'no locator uses bootstrap': () => fixture((f) {
      _equal(f.resolver.path, f.bootstrap.path);
    }),
    'valid absolute locator and whitespace': () => fixture((f) {
      f.select('  ${f.chosen.path}  \r\n');
      _equal(f.resolver.path, f.chosen.path);
    }),
    'UTF-8 BOM and non-ASCII path': () => fixture((f) {
      f.select('\uFEFF${f.chosen.path}/数据');
      _equal(f.resolver.path, '${f.chosen.path}/数据');
    }),
    'invalid empty relative multiline and UTF-8 use bootstrap': () =>
        fixture((f) {
          for (final value in [
            '',
            ' ',
            'relative/folder',
            '${f.chosen.path}\n${f.temp.path}',
            '${f.chosen.path}\r${f.temp.path}',
            '\uFEFFrelative',
          ]) {
            f.select(value);
            _equal(f.resolver.path, f.bootstrap.path);
          }
          f.locator.writeAsBytesSync([0xff, 0xfe, 0xff]);
          _equal(f.resolver.path, f.bootstrap.path);
          f.select('x' * 32769);
          _equal(f.resolver.path, f.bootstrap.path);
        }),
    'Windows drive-relative rooted device and invalid paths rejected': () =>
        fixture((f) {
          if (!Platform.isWindows) return;
          for (final value in [
            r'C:relative',
            r'\current-drive',
            r'\\server',
            r'\\?\C:\device',
            r'C:\bad|path',
            r'C:\bad:path',
            'C:\\bad\u0000path',
          ]) {
            f.select(value);
            _equal(f.resolver.path, f.bootstrap.path);
          }
          f.select(r'\\server\share\data');
          _equal(f.resolver.path, r'\\server\share\data');
        }),
    'injected unreadable filesystem uses bootstrap': () => fixture((f) {
      f.select();
      final resolver = StarBridgeDataRoot(
        environment: {'LOCALAPPDATA': '${f.temp.path}/local'},
        file: (path) => path.endsWith('data-root.path')
            ? _LocatorProbe(f.locator, unreadable: true)
            : File(path),
      );
      _equal(resolver.path, f.bootstrap.path);
    }),
    'cache avoids rereading and observes mtime length removal and creation':
        () => fixture((f) {
          f.select();
          final probe = _LocatorProbe(f.locator);
          final resolver = StarBridgeDataRoot(
            environment: {'LOCALAPPDATA': '${f.temp.path}/local'},
            file: (path) =>
                path.endsWith('data-root.path') ? probe : File(path),
          );
          _equal(resolver.path, f.chosen.path);
          _equal(resolver.path, f.chosen.path);
          _equal(probe.reads, 1);
          final stamp = f.locator.lastModifiedSync();
          final sameLength = f.chosen.path.replaceFirst('chosen', 'second');
          f.select(sameLength);
          f.locator.setLastModifiedSync(stamp.add(const Duration(seconds: 2)));
          _equal(resolver.path, sameLength);
          f.select('${f.chosen.path}/longer');
          f.locator.setLastModifiedSync(stamp.add(const Duration(seconds: 2)));
          _equal(resolver.path, '${f.chosen.path}/longer');
          f.locator.deleteSync();
          _equal(resolver.path, f.bootstrap.path);
          f.select();
          _equal(resolver.path, f.chosen.path);
        }),
    'missing or relative LOCALAPPDATA disables resolution': () {
      _equal(StarBridgeDataRoot(environment: {}).path, null);
      _equal(
        StarBridgeDataRoot(environment: {'LOCALAPPDATA': 'relative'}).path,
        null,
      );
    },
    'locator directory is invalid': () => fixture((f) {
      Directory(f.locator.path).createSync();
      _equal(f.resolver.path, f.bootstrap.path);
    }),
    'carry receipts prevent resurrection across resolver instances': () =>
        fixture((f) {
          final source = f.oldFile('ui-community-join-pending-v1.json')
            ..writeAsStringSync('pending');
          f.select();
          f.resolver.resolveFile(source).deleteSync();
          final restarted = StarBridgeDataRoot(
            environment: {'LOCALAPPDATA': '${f.temp.path}/local'},
          );
          _equal(restarted.resolveFile(source).existsSync(), false);
          _equal(source.readAsStringSync(), 'pending');
        }),
    'missing file carries into an existing destination folder': () =>
        fixture((f) {
          f.oldDirectory('ui-home-shelves').createSync();
          final source = f.oldFile('ui-home-shelves/synthetic.json')
            ..writeAsStringSync('layout');
          f.select();
          Directory('${f.chosen.path}/ui-home-shelves')
              .createSync(recursive: true);
          f.resolver.resolveDirectory(f.oldDirectory('ui-home-shelves'));
          _equal(f.resolver.resolveFile(source).readAsStringSync(), 'layout');
          _equal(source.readAsStringSync(), 'layout');
        }),
    'carry file once preserve bootstrap and prefer existing destination': () =>
        fixture((f) {
          final source = f.oldFile('ui-sidebar')..writeAsStringSync('original');
          f.select();
          final target = f.resolver.resolveFile(source);
          _equal(target.readAsStringSync(), 'original');
          _equal(source.readAsStringSync(), 'original');
          target.writeAsStringSync('chosen');
          _equal(f.resolver.resolveFile(source).readAsStringSync(), 'chosen');
          target.deleteSync();
          _equal(f.resolver.resolveFile(source).existsSync(), false);
          f.newFile('ui-chat-flash').writeAsStringSync('never');
          f.oldFile('ui-chat-flash').writeAsStringSync('always');
          _equal(
            f.resolver
                .resolveFile(f.oldFile('ui-chat-flash'))
                .readAsStringSync(),
            'never',
          );
        }),
    'carry nested folder logs and markers without deleting bootstrap': () =>
        fixture((f) {
          final source = f.oldDirectory('Diagnostics')..createSync();
          Directory('${source.path}/nested').createSync();
          f.oldFile('Diagnostics/nested/log.jsonl').writeAsStringSync('line');
          f.oldFile('Diagnostics/frame-pace.on').writeAsStringSync('1');
          f.select();
          f.resolver.resolveDirectory(source);
          _equal(
            f.newFile('Diagnostics/nested/log.jsonl').readAsStringSync(),
            'line',
          );
          _equal(f.oldFile('Diagnostics/frame-pace.on').existsSync(), true);
          f.newFile('Diagnostics/frame-pace.on').deleteSync();
          _equal(
            f.resolver
                .resolveFile(f.oldFile('Diagnostics/frame-pace.on'))
                .existsSync(),
            false,
          );
        }),
    'reserved bootstrap paths and unrelated injected files stay unchanged':
        () => fixture((f) {
          f.select();
          for (final name in [
            'MenuBrowser/a',
            'HangarReader/a',
            'Startup/a',
            'Notices/a',
            'data-root.path',
            'ui-sidebar/../a',
          ]) {
            final file = f.oldFile(name);
            _equal(f.resolver.resolveFile(file), file);
          }
          final other = File('${f.temp.path}/ui-sidebar');
          _equal(f.resolver.resolveFile(other), other);
        }),
    'file resolves again after mid-session root switch': () => fixture((f) {
      final file = f.oldFile('ui-tray-left-click')
        ..writeAsStringSync('mainWindow');
      _equal(f.resolver.resolveFile(file).path, file.path);
      f.select();
      _equal(f.resolver.resolveFile(file).readAsStringSync(), 'mainWindow');
      f.select('${f.chosen.path}/next');
      _equal(
        f.resolver.resolveFile(file).parent.path.replaceAll('\\', '/'),
        '${f.chosen.path}/next'.replaceAll('\\', '/'),
      );
    }),
  };
}

void main() {
  var passed = 0;
  for (final entry in dataRootIoChecks().entries) {
    entry.value();
    passed++;
    stdout.writeln('PASS ${entry.key}');
  }
  stdout.writeln('Data-root IO checks: $passed passed, 0 failed');
}
