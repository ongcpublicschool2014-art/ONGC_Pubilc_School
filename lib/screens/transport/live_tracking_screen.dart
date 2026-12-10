import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:latlong2/latlong.dart';

import '../../config/supabase_config.dart';
import '../../services/transport_service.dart';
import '../../utils/app_theme.dart';
import '../../utils/friendly_error.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_ui.dart';
import 'transport_master_panel.dart';

/// Live Tracking: every active bus on a map, with its latest position and
/// state (transport_41 -> tr_vehicle_live). Refreshes on its own every
/// [_refreshEvery]. A bus is:
///   * Moving  -- a position in the last 10 minutes, 3 km/h or faster
///   * Stopped -- a position in the last 10 minutes, slower than that
///   * Offline -- no position, or the last one is over 10 minutes old
/// The positions come from the GPS feed or the crew phone; a school with no
/// feed yet sees every bus Offline.
class LiveTrackingScreen extends StatefulWidget {
  /// Overridable for tests; the screen calls [TransportService.vehicleLive].
  final Future<Map<String, dynamic>> Function()? load;
  const LiveTrackingScreen({super.key, this.load});

  /// Off in widget tests, so the map draws no network tiles.
  static bool tilesEnabled = true;

  @override
  State<LiveTrackingScreen> createState() => _LiveTrackingScreenState();
}

const _refreshEvery = Duration(seconds: 15);

/// The two looks the map can show. [satellite] (MapTiler "hybrid": aerial +
/// roads and labels) needs a MapTiler key; without one the map is plain
/// OpenStreetMap and only [streets] is offered.
enum _MapStyle { streets, satellite }

class _LiveTrackingScreenState extends State<LiveTrackingScreen> {
  final _map = MapController();
  Timer? _timer;
  bool _loading = true, _refreshing = false, _mapReady = false, _fittedOnce = false;
  String? _error;
  List<Map<String, dynamic>> _vehicles = const [];
  DateTime? _serverNow;
  int? _selected; // vehicle_id of the selected bus
  _MapStyle _style = _MapStyle.streets;
  String? _mapKey; // MapTiler key from the server (tr_vehicle_live.map_key)

  /// The key the map draws tiles with: the school's key from the server, else
  /// a config.json / build override, else none (then the map is plain OSM).
  String get _tileKey => (_mapKey != null && _mapKey!.isNotEmpty) ? _mapKey! : SupabaseConfig.mapTilerKey.trim();
  bool get _hasMapTiler => _tileKey.isNotEmpty;

  Future<Map<String, dynamic>> Function() get _load => widget.load ?? TransportService.vehicleLive;

  @override
  void initState() {
    super.initState();
    _reload(first: true);
    _timer = Timer.periodic(_refreshEvery, (_) => _reload());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _map.dispose();
    super.dispose();
  }

  static List<Map<String, dynamic>> _maps(dynamic v) => [
        for (final x in (v is List ? v : const []))
          if (x is Map) Map<String, dynamic>.from(x),
      ];

  static double? _num(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
  static DateTime? _time(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toUtc();

  Future<void> _reload({bool first = false}) async {
    if (!mounted) return;
    setState(() {
      if (first) _loading = true;
      _refreshing = true;
    });
    try {
      final res = await _load();
      if (!mounted) return;
      final vehicles = _maps(res['vehicles']);
      setState(() {
        _vehicles = vehicles;
        _serverNow = _time(res['now']) ?? DateTime.now().toUtc();
        _mapKey = (res['map_key'] as String?)?.trim();
        _error = null;
        _loading = false;
        _refreshing = false;
      });
      _maybeFit(); // first time positions arrive, frame the buses
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e);
        _loading = false;
        _refreshing = false;
      });
    }
  }

  // ── geometry ──────────────────────────────────────────────────────────────
  LatLng? _point(Map<String, dynamic> v) {
    final lat = _num(v['lat']), lon = _num(v['lon']);
    if (lat == null || lon == null || (lat == 0 && lon == 0)) return null;
    return LatLng(lat, lon);
  }

  List<LatLng> get _points => [for (final v in _vehicles) if (_point(v) != null) _point(v)!];

  /// Frame the buses once, the first time both the map is ready and at least
  /// one bus has a position — on the next frame, so the map has its real size
  /// (fitting before layout lands on the whole world).
  void _maybeFit() {
    if (_fittedOnce || !_mapReady || _points.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _fittedOnce || !_mapReady || _points.isEmpty) return;
      if (_fitAll()) _fittedOnce = true; // latch only once it actually landed
    });
  }

  /// Move/zoom so every bus with a position is in view. Safe to call any time
  /// (the "Show all buses" button and [_maybeFit] both use it). Returns true
  /// when the camera was moved.
  bool _fitAll() {
    if (!_mapReady) return false;
    final pts = _points;
    if (pts.isEmpty) return false;
    try {
      if (pts.length == 1) {
        _map.move(pts.first, 15);
      } else {
        _map.fitCamera(CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(48), maxZoom: 16));
      }
      return true;
    } catch (_) {
      return false; // map not sized yet; _maybeFit retries on a later frame
    }
  }

  void _focus(Map<String, dynamic> v) {
    final p = _point(v);
    setState(() => _selected = trId(v['vehicle_id']));
    if (p != null && _mapReady) _map.move(p, 16);
  }

  // ── state of one bus ───────────────────────────────────────────────────────
  static ({String label, AppStatus status, Color color}) _stateOf(Map<String, dynamic> v) =>
      switch (trText(v['state'])) {
        'MOVING' => (label: 'Moving', status: AppStatus.success, color: AppColors.primary),
        'STOPPED' => (label: 'Stopped', status: AppStatus.warning, color: AppColors.goldDark),
        _ => (label: 'Offline', status: AppStatus.neutral, color: AppColors.ink3),
      };

  /// "just now", "2 min ago", "1 h 20 min ago", "3 days ago"; '' when unknown.
  String _ago(dynamic recordedAt) {
    final t = _time(recordedAt);
    final now = _serverNow;
    if (t == null || now == null) return '';
    final s = now.difference(t).inSeconds;
    if (s < 0) return 'just now';
    if (s < 45) return 'just now';
    final m = s ~/ 60;
    if (m < 60) return '$m min ago';
    final h = m ~/ 60;
    if (h < 24) return '$h h ${m % 60} min ago';
    final d = h ~/ 24;
    return '$d day${d == 1 ? '' : 's'} ago';
  }

  // ── build ───────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppUI.card(),
      padding: EdgeInsets.all(AppUI.cardPad),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppUI.cardHeader(
          icon: 'routing-2',
          title: 'Live Tracking',
          subtitle: 'Where every bus is now. Updates on its own; a bus with no recent position is Offline.',
          trailing: [
            if (_refreshing && !_loading)
              SizedBox(width: 16.w, height: 16.w, child: const CircularProgressIndicator(strokeWidth: 2)),
            IconButton(
              tooltip: 'Refresh now',
              onPressed: _refreshing ? null : () => _reload(),
              icon: const AppIcon.linear('refresh', size: 18, color: AppColors.primary),
            ),
          ],
        ),
        SizedBox(height: 10.h),
        Expanded(child: _body()),
      ]),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return AppUI.empty(
        title: 'Could not load live tracking',
        why: _error,
        icon: 'warning-2',
        action: OutlinedButton(onPressed: () => _reload(first: true), style: AppUI.secondary(context), child: const Text('Try again')),
      );
    }
    if (_vehicles.isEmpty) {
      return AppUI.empty(
        title: 'No buses yet',
        why: 'Buses added on the Vehicle Allotment tab show here with their live position.',
        icon: 'bus',
      );
    }
    final moving = _vehicles.where((v) => trText(v['state']) == 'MOVING').length;
    final offline = _vehicles.where((v) => trText(v['state']) == 'OFFLINE').length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${_vehicles.length} bus${_vehicles.length == 1 ? '' : 'es'} · $moving moving · $offline offline', style: AppUI.muted),
      SizedBox(height: 8.h),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(flex: 5, child: _mapCard()),
          SizedBox(width: AppUI.gap),
          SizedBox(width: 320.w, child: _list()),
        ]),
      ),
    ]);
  }

  Widget _mapCard() {
    final pts = _points;
    final center = pts.isNotEmpty ? pts.first : const LatLng(11.0, 78.5); // Tamil Nadu, until a bus reports
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppUI.controlRadius),
      child: Container(
        decoration: BoxDecoration(border: Border.all(color: AppColors.fieldBorder), borderRadius: BorderRadius.circular(AppUI.controlRadius)),
        child: Stack(children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: center,
              initialZoom: pts.isEmpty ? 6 : (pts.length == 1 ? 15 : 11),
              backgroundColor: AppColors.segmentBg,
              onMapReady: () {
                _mapReady = true;
                _maybeFit();
              },
              interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            ),
            children: [
              if (LiveTrackingScreen.tilesEnabled) _tileLayer(),
              MarkerLayer(markers: [
                for (final v in _vehicles)
                  if (_point(v) != null)
                    Marker(
                      point: _point(v)!,
                      width: 92,
                      height: 44,
                      alignment: Alignment.topCenter,
                      child: _BusMarker(
                        label: trText(v['code']).isEmpty ? trText(v['registration_no']) : trText(v['code']),
                        color: _stateOf(v).color,
                        selected: trId(v['vehicle_id']) == _selected,
                        onTap: () => _focus(v),
                      ),
                    ),
              ]),
              if (LiveTrackingScreen.tilesEnabled)
                SimpleAttributionWidget(source: Text(_hasMapTiler ? 'MapTiler · OpenStreetMap' : 'OpenStreetMap contributors')),
            ],
          ),
          // Streets / Satellite switch — only with a MapTiler key (plain OSM
          // has no satellite layer).
          if (_hasMapTiler && LiveTrackingScreen.tilesEnabled)
            Positioned(left: 8, top: 8, child: _styleToggle()),
          Positioned(
            right: 8,
            top: 8,
            child: Column(children: [
              _zoomButton('add', 'Zoom in', () => _nudgeZoom(1)),
              SizedBox(height: 6.h),
              _zoomButton('minus', 'Zoom out', () => _nudgeZoom(-1)),
              SizedBox(height: 6.h),
              _zoomButton('maximize-3', 'Show all buses', () => _fitAll()),
            ]),
          ),
          if (pts.isEmpty)
            Positioned(
              left: 12,
              bottom: 12,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 6.h),
                decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.fieldBorder)),
                child: Text('No bus is sending a position yet.', style: AppUI.muted),
              ),
            ),
        ]),
      ),
    );
  }

  /// The map tiles: MapTiler (streets-v2, or "hybrid" = satellite + roads and
  /// labels) when a key is set, else plain OpenStreetMap.
  TileLayer _tileLayer() {
    final key = _tileKey;
    if (key.isNotEmpty) {
      final sat = _style == _MapStyle.satellite;
      final id = sat ? 'hybrid' : 'streets-v2';
      final ext = sat ? 'jpg' : 'png';
      return TileLayer(
        urlTemplate: 'https://api.maptiler.com/maps/$id/{z}/{x}/{y}.$ext?key=$key',
        userAgentPackageName: 'com.fitschool.school_admin',
        maxNativeZoom: 20,
        tileProvider: NetworkTileProvider(),
      );
    }
    return TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'com.fitschool.school_admin',
    );
  }

  /// A two-way Map / Satellite switch over the map (MapTiler only).
  Widget _styleToggle() {
    Widget seg(String label, _MapStyle style) {
      final on = _style == style;
      return InkWell(
        onTap: on ? null : () => setState(() => _style = style),
        borderRadius: BorderRadius.circular(5),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 6.h),
          decoration: BoxDecoration(
            color: on ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(label,
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w700, color: on ? Colors.white : AppColors.ink2)),
        ),
      );
    }

    return Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(7),
      elevation: 1,
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(7), border: Border.all(color: AppColors.fieldBorder)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          seg('Map', _MapStyle.streets),
          seg('Satellite', _MapStyle.satellite),
        ]),
      ),
    );
  }

  void _nudgeZoom(double by) {
    if (_mapReady) _map.move(_map.camera.center, _map.camera.zoom + by);
  }

  Widget _zoomButton(String icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: Material(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.fieldBorder)),
              child: AppIcon.linear(icon, size: 16, color: AppColors.ink2),
            ),
          ),
        ),
      );

  Widget _list() {
    // moving first, then stopped, then offline; within a group, most recent
    int rank(Map<String, dynamic> v) => switch (trText(v['state'])) { 'MOVING' => 0, 'STOPPED' => 1, _ => 2 };
    final sorted = [..._vehicles]..sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        if (r != 0) return r;
        return trText(a['code']).compareTo(trText(b['code']));
      });
    return Container(
      decoration: BoxDecoration(
        color: AppColors.segmentBg,
        borderRadius: BorderRadius.circular(AppUI.controlRadius),
        border: Border.all(color: AppColors.fieldBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(12.w, 10.h, 12.w, 6.h),
          child: Text('ACTIVE VEHICLES', style: AppUI.caps),
        ),
        const Divider(height: 1, color: AppColors.fieldBorder),
        Expanded(
          child: ListView.separated(
            padding: EdgeInsets.symmetric(vertical: 4.h),
            itemCount: sorted.length,
            separatorBuilder: (_, __) => Divider(height: 1, color: AppColors.fieldBorder.withValues(alpha: 0.6)),
            itemBuilder: (_, i) => _tile(sorted[i]),
          ),
        ),
      ]),
    );
  }

  Widget _tile(Map<String, dynamic> v) {
    final st = _stateOf(v);
    final id = trId(v['vehicle_id']);
    final selected = id == _selected;
    final code = trText(v['code']).isEmpty ? trText(v['registration_no']) : trText(v['code']);
    final speed = _num(v['speed_kmph']);
    final where = [trText(v['route_name']), trText(v['schedule_name'])].where((s) => s.isNotEmpty).join(' · ');
    return InkWell(
      onTap: () => _focus(v),
      child: Container(
        color: selected ? AppColors.primarySoft : Colors.transparent,
        padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 9.h),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(code, style: AppUI.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
            SizedBox(width: 8.w),
            AppUI.chip(st.label, st.status),
          ]),
          if (trText(v['registration_no']).isNotEmpty && trText(v['code']).isNotEmpty) ...[
            SizedBox(height: 2.h),
            Text(trText(v['registration_no']), style: AppUI.muted),
          ],
          SizedBox(height: 4.h),
          Row(children: [
            const AppIcon.linear('speedometer', size: 13, color: AppColors.ink3),
            SizedBox(width: 4.w),
            Text(speed == null ? '—' : '${speed.toStringAsFixed(speed == speed.roundToDouble() ? 0 : 1)} km/h', style: AppUI.muted),
            if (_ago(v['recorded_at']).isNotEmpty) ...[
              SizedBox(width: 10.w),
              const AppIcon.linear('clock', size: 13, color: AppColors.ink3),
              SizedBox(width: 4.w),
              Flexible(child: Text(_ago(v['recorded_at']), style: AppUI.muted, maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
          ]),
          if (where.isNotEmpty) ...[
            SizedBox(height: 3.h),
            Text(where, style: AppUI.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ]),
      ),
    );
  }
}

/// A bus pin on the map: a coloured teardrop with the bus code in a pill.
class _BusMarker extends StatelessWidget {
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  const _BusMarker({required this.label, required this.color, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: EdgeInsets.symmetric(horizontal: 6.w, vertical: 2.h),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: selected ? AppColors.ink : Colors.white, width: selected ? 2 : 1),
            boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1))],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800, height: 1.1),
          ),
        ),
        Icon(Icons.arrow_drop_down, color: color, size: 18, shadows: const [Shadow(color: Color(0x44000000), blurRadius: 2)]),
      ]),
    );
  }
}
