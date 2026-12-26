import '../../features/game_log/game_log_controller.dart';

extension MenuGameContext on GameLogView {
  bool get menuInGame =>
      visible &&
      match == 'match' &&
      state == 'identified' &&
      sessionState == 'ready';

  // D1172: Keep each channel name distinct and untranslated in every locale.
  String? get menuServerChannel {
    if (!menuInGame) return null;
    return switch (confirmedVersion?.trim().toUpperCase()) {
      '' => null,
      final channel => channel,
    };
  }
}
