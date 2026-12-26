import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';

import 'interaction_batch3ae_test.dart' show action;
import 'interaction_batch3ai_test.dart' show MotionPort;

/// The organization creation dialog is the draft form these suites use for
/// shared dialog, focus, discard and retirement behaviour. It replaced the
/// removed achievement idea form; nothing here is a stand-in widget.
const draftOpen = Key('community-create-open');
const draftSubmit = Key('community-create-submit');
const draftConfirmSave = Key('community-create-confirm-save');
const draftLeave = Key('community-create-leave');
const draftKeep = Key('community-create-discard-cancel');
const draftDiscard = Key('community-create-discard-confirm');

MotionPort draftPort() {
  final port = MotionPort();
  addTearDown(port.changes.close);
  return port;
}

/// Build once per test: the page keeps this module and port across rebuilds.
Widget draftPage(MotionPort port) {
  final module = CommunitiesModule(port);
  addTearDown(module.dispose);
  return CommunitiesPage(createPort: () => port, module: module);
}

Finder draftField(String name) => find.byKey(ValueKey('create-$name'));

TextEditingController draftController(WidgetTester t, String name) => t
    .widget<EditableText>(
      find.descendant(
        of: draftField(name),
        matching: find.byType(EditableText),
      ),
    )
    .controller;

Future<void> typeDraft(WidgetTester t, String name, String text) async {
  await t.ensureVisible(draftField(name));
  await t.enterText(draftField(name), text);
  await t.pumpAndSettle();
}

/// Submit and confirm; the write is then pending in the port.
Future<void> sendDraft(WidgetTester t, String source) async {
  await action(t, draftSubmit, source);
  await action(t, draftConfirmSave, source, settle: false);
}
