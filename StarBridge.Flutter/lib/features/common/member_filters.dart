class MemberFacts {
  const MemberFacts(
    this.ref,
    this.name, {
    this.days,
    this.connected,
    this.rank = '',
    this.roles,
    this.online = false,
  });
  final String ref, name, rank;
  final int? days;
  final bool? connected;
  final bool online;

  /// Null means no binding has been read. Empty means no active grants.
  final Map<String, String>? roles;

  int compare(MemberFacts other, String field) {
    int time(MemberFacts m) => m.online ? -1 : m.days ?? 31;
    final order = switch (field) {
      'last' => time(this).compareTo(time(other)),
      'roles' => (roles?.values.join(',') ?? '').compareTo(
        other.roles?.values.join(',') ?? '',
      ),
      _ => name.toLowerCase().compareTo(other.name.toLowerCase()),
    };
    return order == 0 ? ref.compareTo(other.ref) : order;
  }
}

class MemberFilters {
  MemberFilters({this.days, this.connected});
  final roles = <String, String>{};
  final ranks = <String>{};
  int? days;
  bool? connected;
  MemberFilters copy() => MemberFilters(days: days, connected: connected)
    ..roles.addAll(roles)
    ..ranks.addAll(ranks);
  bool get empty =>
      roles.isEmpty && ranks.isEmpty && days == null && connected == null;
  bool matches(MemberFacts m) =>
      (days == null || !m.online && (m.days ?? -1) >= days!) &&
      (connected == null || connected == m.connected) &&
      (ranks.isEmpty || ranks.contains(m.rank)) &&
      (roles.isEmpty ||
          m.roles != null && m.roles!.keys.any(roles.containsKey));
  Map<String, String> labels(String Function(String) t) => {
    for (final e in roles.entries) 'r:${e.key}': '${t("roles")} · ${e.value}',
    for (final rank in ranks) 'p:$rank': '${t("rank")} · $rank',
    if (days != null) 'days': t('away$days'),
    if (connected != null)
      'connected': t(connected! ? 'connected' : 'disconnected'),
  };
  void remove(String key) {
    if (key.startsWith('r:')) roles.remove(key.substring(2));
    if (key.startsWith('p:')) ranks.remove(key.substring(2));
    if (key == 'days') days = null;
    if (key == 'connected') connected = null;
  }
}
