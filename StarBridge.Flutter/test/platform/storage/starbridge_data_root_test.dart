import 'package:flutter_test/flutter_test.dart';

import 'data_root_io_checks.dart';

void main() {
  for (final entry in dataRootIoChecks().entries) {
    test(entry.key, entry.value);
  }
}
