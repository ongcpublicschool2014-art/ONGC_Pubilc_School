/// Who has a TC, and from when -- the rule the DCB Statement counts by
/// (rpt_dcb_classwise, setup parts 105 + 108), so the Admission Register's
/// Class Strength, Student Details, the Dashboard and the DCB give the same
/// TC figure.
///
/// * The latest tc_entry row per admission no. decides: a re-activation
///   appends a row with status 1, which cancels the earlier TC.
/// * A TC counts once its certificate is APPROVED (not cancelled), or once
///   the student has left (printed, or loaded as left from the old software).
///   A TC Entry alone does not count yet (user, 2026-12-14: "when tc is
///   approved count should change everywhere"). The student is still marked
///   left only at print -- the counts do not wait for it.
/// * A TC dated before the year starts but entered under this year (the old
///   software's year-end TCs, dated 31-03 and booked to the new year) counts
///   from the year's first day, not as "left before the year".
library;

String _s(Object? v) => (v ?? '').toString().trim();
int _n(Object? v) => v is num ? v.toInt() : (int.tryParse(_s(v)) ?? 0);

DateTime? _day(Object? v) {
  final s = _s(v);
  if (s.length < 10) return null;
  return DateTime.tryParse(s.substring(0, 10));
}

/// The latest tc_entry row per admission no. (upper-cased, trimmed) that is
/// a TC, i.e. not cancelled.
Map<String, Map<String, dynamic>> latestTcRows(Iterable<Map<String, dynamic>> rows) {
  final latest = <String, Map<String, dynamic>>{};
  for (final t in rows) {
    final k = _s(t['stuadmno']).toUpperCase();
    if (k.isEmpty) continue;
    final prev = latest[k];
    if (prev == null || _n(t['tc_id']) > _n(prev['tc_id'])) latest[k] = t;
  }
  latest.removeWhere((_, t) => _n(t['status']) == 1);
  return latest;
}

/// The date each TC counts from, per admission no. (upper-cased): the TC
/// date, moved up to [yearStart] when it is earlier but the row is entered
/// under [yearLabel]. A TC without a date maps to null.
Map<String, DateTime?> tcCountDates(
  Iterable<Map<String, dynamic>> rows, {
  required DateTime yearStart,
  required String yearLabel,
}) {
  final start = DateTime(yearStart.year, yearStart.month, yearStart.day);
  final label = yearLabel.trim();
  return latestTcRows(rows).map((k, t) {
    final d = _day(t['tcdate']);
    final thisYear = label.isNotEmpty && _s(t['yrlabel']) == label;
    return MapEntry(k, d != null && thisYear && d.isBefore(start) ? start : d);
  });
}

/// Admission nos. (upper-cased, trimmed) whose TC certificate is APPROVED and
/// not cancelled, from TcService.list() rows ({stuadmno, cert, ...}).
Set<String> approvedTcAdmnos(Iterable<Map<String, dynamic>> listRows) => {
      for (final r in listRows)
        if (r['cert'] is Map &&
            _n((r['cert'] as Map)['approval']) == 1 &&
            _n((r['cert'] as Map)['cancelled']) == 0 &&
            _s(r['stuadmno']).isNotEmpty)
          _s(r['stuadmno']).toUpperCase(),
    };

/// Whether a student with a live TC row counts as a TC: already left, or the
/// certificate is approved.
bool tcCounts({required bool onRolls, required bool approved}) => !onRolls || approved;
