import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme.dart';
import 'driver_models.dart';

/// The street map behind Al's Driver (OpenStreetMap tiles: free, no API key).
///
/// Shows the driver (blue dot), the store (pizza pin) and the stops: orders in the car are
/// orange and numbered in drop-off order, orders still in the queue are small white pins.
/// The camera keeps everything relevant in view until the driver moves the map;
/// [DriverMapState.recenter] snaps back.
class DriverMap extends StatefulWidget {
  const DriverMap({super.key, required this.state, required this.me, this.focus, this.padding = EdgeInsets.zero, this.onStopTap});

  final DriverState? state;
  final LatLng? me;

  /// Delivery screen: show only this stop (plus the driver and, before pickup, the store).
  final DriverDelivery? focus;

  /// Room taken by overlays (top bar, bottom sheet) so fitted pins stay visible.
  final EdgeInsets padding;
  final void Function(DriverDelivery d)? onStopTap;

  static LatLng? pointOf(DriverDelivery d) {
    final a = d.address;
    return a?.lat != null && a?.lng != null ? LatLng(a!.lat!, a.lng!) : null;
  }

  @override
  State<DriverMap> createState() => DriverMapState();
}

class DriverMapState extends State<DriverMap> {
  final _map = MapController();
  bool _ready = false;
  bool _follow = true; // auto-fit until the driver pans or zooms
  String _fitted = '';

  // Something sensible before we know the store or the phone's position.
  static const _fallback = LatLng(40.8136, -96.7026); // downtown Lincoln, NE

  // Softer, warmer tiles so the map sits behind the cream UI instead of fighting it.
  static const _soft = ColorFilter.matrix(<double>[
    0.80, 0.18, 0.02, 0, 8, //
    0.05, 0.93, 0.02, 0, 4, //
    0.05, 0.18, 0.77, 0, -4, //
    0, 0, 0, 1, 0,
  ]);

  LatLng? get _store {
    final s = widget.state;
    return s?.storeLat != null && s?.storeLng != null ? LatLng(s!.storeLat!, s.storeLng!) : null;
  }

  List<DriverDelivery> get _run => widget.focus == null ? (widget.state?.run ?? const []) : const [];
  List<DriverDelivery> get _queue => widget.focus == null ? (widget.state?.queue ?? const []) : const [];

  /// What the camera should frame. Points far from the driver (e.g. a store address that
  /// isn't set up for this city yet) are left out so the map doesn't zoom out to the world.
  List<LatLng> _framing() {
    final focus = widget.focus;
    final pts = <LatLng?>[
      widget.me,
      if (focus == null || !focus.onTheRoad) _store,
      if (focus != null) DriverMap.pointOf(focus),
      for (final d in _run) DriverMap.pointOf(d),
      if (focus == null && _run.isEmpty) for (final d in _queue) DriverMap.pointOf(d),
    ].whereType<LatLng>().toList();
    final anchor = widget.me ?? _store;
    if (anchor == null) return pts;
    const distance = Distance();
    return pts.where((p) => distance.as(LengthUnit.Kilometer, anchor, p) < 60).toList();
  }

  void _fit({bool force = false}) {
    if (!_ready || !mounted) return;
    final pts = _framing();
    final key = [for (final p in pts) '${p.latitude.toStringAsFixed(3)},${p.longitude.toStringAsFixed(3)}'].join('|');
    if (!force && key == _fitted) return;
    _fitted = key;
    if (pts.isEmpty) return;
    final pad = widget.padding + const EdgeInsets.all(56);
    if (pts.length == 1) {
      // Center it in the part of the map that isn't covered by the top bar or the sheet.
      _map.move(pts.first, 15.5, offset: Offset(0, (widget.padding.top - widget.padding.bottom) / 2));
      return;
    }
    _map.fitCamera(CameraFit.coordinates(coordinates: pts, padding: pad, maxZoom: 16.5));
  }

  /// Back to framing the driver and the stops (the "my location" button).
  void recenter() {
    setState(() => _follow = true);
    _fit(force: true);
  }

  @override
  void didUpdateWidget(DriverMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_follow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final me = widget.me;
      // Re-frame when the stops change, or when the driver drives out of view.
      final outOfView = me != null && _ready && !_map.camera.visibleBounds.contains(me);
      _fit(force: outOfView);
    });
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final focus = widget.focus;
    final focusPoint = focus == null ? null : DriverMap.pointOf(focus);
    final runPoints = [for (final d in _run) DriverMap.pointOf(d)].whereType<LatLng>().toList();
    final me = widget.me;

    final route = <LatLng>[
      if (focus != null) ...[
        if (focus.onTheRoad) ?me else ?store,
        ?focusPoint,
      ] else if (runPoints.isNotEmpty) ...[?me, ...runPoints],
    ];

    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: me ?? store ?? focusPoint ?? _fallback,
        initialZoom: 14,
        minZoom: 3,
        maxZoom: 19,
        backgroundColor: AlsColors.creamDeep,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onMapReady: () {
          _ready = true;
          _fit(force: true);
        },
        onPositionChanged: (camera, hasGesture) {
          if (hasGesture && _follow) setState(() => _follow = false);
        },
      ),
      children: [
        ColorFiltered(
          colorFilter: _soft,
          child: TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.alspizza.driver',
            maxNativeZoom: 19,
          ),
        ),
        if (route.length > 1)
          PolylineLayer(
            polylines: [
              Polyline(
                points: route,
                strokeWidth: 5,
                color: AlsColors.orangeDeep.withValues(alpha: 0.85),
                borderStrokeWidth: 2,
                borderColor: Colors.white.withValues(alpha: 0.9),
                pattern: StrokePattern.dashed(segments: const [14, 10]),
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            if (focus == null)
              for (final d in _queue)
                if (DriverMap.pointOf(d) case final p?)
                  Marker(
                    point: p,
                    width: 30,
                    height: 30,
                    child: _Tap(onTap: widget.onStopTap == null ? null : () => widget.onStopTap!(d), child: _QueuePin(ready: d.ready)),
                  ),
            if (store != null) Marker(point: store, width: 46, height: 46, child: const _StorePin()),
            if (focus == null)
              for (final (i, d) in _run.indexed)
                if (DriverMap.pointOf(d) case final p?)
                  Marker(
                    point: p,
                    width: 40,
                    height: 40,
                    child: _Tap(onTap: widget.onStopTap == null ? null : () => widget.onStopTap!(d), child: StopBadge(number: i + 1, size: 40)),
                  ),
            if (focusPoint != null) Marker(point: focusPoint, width: 52, height: 52, child: const _DropoffPin()),
            if (me != null) Marker(point: me, width: 30, height: 30, child: const _MeDot()),
          ],
        ),
        // Fade behind the phone's status bar so the clock and icons stay readable over streets.
        IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            child: Container(
              height: MediaQuery.paddingOf(context).top + 28,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [AlsColors.cream.withValues(alpha: 0.95), AlsColors.cream.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: EdgeInsets.only(top: widget.padding.top + 6, right: 8),
            child: GestureDetector(
              onTap: () => launchUrl(Uri.parse('https://www.openstreetmap.org/copyright'), mode: LaunchMode.externalApplication),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(6)),
                child: Text('© OpenStreetMap', style: AlsText.body(10, color: AlsColors.muted)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Tap extends StatelessWidget {
  const _Tap({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => onTap == null ? child : GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child);
}

/// Orange numbered circle: a stop on the current run (also used on the cards, so they match the map).
class StopBadge extends StatelessWidget {
  const StopBadge({super.key, required this.number, this.size = 32});

  final int number;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AlsColors.orangeDeep,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 3),
      boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 6, offset: Offset(0, 2))],
    ),
    child: Text('$number', style: AlsText.body(size * 0.42, color: Colors.white, weight: FontWeight.w900)),
  );
}

class _QueuePin extends StatelessWidget {
  const _QueuePin({required this.ready});

  final bool ready;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      shape: BoxShape.circle,
      border: Border.all(color: ready ? AlsColors.success : AlsColors.brownSoft, width: 2.5),
      boxShadow: const [BoxShadow(color: Color(0x30000000), blurRadius: 4, offset: Offset(0, 1))],
    ),
    child: Icon(Icons.shopping_bag_rounded, size: 15, color: ready ? AlsColors.success : AlsColors.brownSoft),
  );
}

class _StorePin extends StatelessWidget {
  const _StorePin();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AlsColors.brown,
      shape: BoxShape.circle,
      border: Border.all(color: AlsColors.cheese, width: 3),
      boxShadow: const [BoxShadow(color: Color(0x50000000), blurRadius: 8, offset: Offset(0, 3))],
    ),
    child: const Icon(Icons.local_pizza_rounded, color: AlsColors.cheese, size: 24),
  );
}

class _DropoffPin extends StatelessWidget {
  const _DropoffPin();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AlsColors.red,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 4),
      boxShadow: const [BoxShadow(color: Color(0x50000000), blurRadius: 10, offset: Offset(0, 3))],
    ),
    child: const Icon(Icons.home_rounded, color: Colors.white, size: 26),
  );
}

class _MeDot extends StatelessWidget {
  const _MeDot();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF2F80ED).withValues(alpha: 0.22)),
    alignment: Alignment.center,
    child: Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: const Color(0xFF2F80ED),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4)],
      ),
    ),
  );
}
