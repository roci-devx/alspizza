import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import 'owner_ui.dart';

/// "Your stores" on the dashboard: a map that drills state → city → store, with each level's
/// numbers for the dashboard's date range. A level with only one choice is skipped, so an owner
/// in one state starts at its cities, and an owner in one city starts at the restaurants.
class StoreMapPanel extends StatefulWidget {
  const StoreMapPanel({super.key, required this.stores, required this.rangeLabel, required this.onOpenStore, this.onShowAll});

  /// `stores` from GET /owner/dashboard: id, name, line1, city, state, lat, lng, netSalesCents, orders, aovCents, inProgress.
  final List<Json> stores;
  final String rangeLabel;
  final void Function(String storeId) onOpenStore;

  /// Set while the dashboard is filtered to one store: offers the way back to all of them.
  final VoidCallback? onShowAll;

  @override
  State<StoreMapPanel> createState() => _StoreMapPanelState();
}

enum _Level { states, cities, stores }

class _Group {
  _Group(this.key, this.label, this.stores);

  final String key;
  final String label;
  final List<Json> stores;

  LatLng get center => LatLng(
    stores.map((s) => (s['lat'] as num).toDouble()).reduce((a, b) => a + b) / stores.length,
    stores.map((s) => (s['lng'] as num).toDouble()).reduce((a, b) => a + b) / stores.length,
  );
  int _sum(String k) => stores.fold(0, (t, s) => t + ((s[k] as num?) ?? 0).toInt());
  int get netSales => _sum('netSalesCents');
  int get orders => _sum('orders');
  int get live => _sum('inProgress');
  int get aov => orders == 0 ? 0 : netSales ~/ orders;
  int get cityCount => stores.map((s) => s['city']).toSet().length;
}

class _View {
  const _View(this.level, this.groups, this.stores, this.states, this.state, this.cities, this.city);

  final _Level level;
  final List<_Group> groups; // states or cities on those levels
  final List<Json> stores; // the restaurants on the stores level
  final Map<String, List<Json>> states;
  final String? state;
  final Map<String, List<Json>> cities;
  final String? city;

  List<LatLng> get points => level == _Level.stores ? [for (final s in stores) _pointOf(s)] : [for (final g in groups) g.center];
}

LatLng _pointOf(Json s) => LatLng((s['lat'] as num).toDouble(), (s['lng'] as num).toDouble());

Map<String, List<Json>> _groupBy(Iterable<Json> stores, String key) {
  final out = <String, List<Json>>{};
  for (final s in stores) {
    out.putIfAbsent((s[key] as String? ?? '').trim(), () => []).add(s);
  }
  return out;
}

class _StoreMapPanelState extends State<StoreMapPanel> {
  final _map = MapController();
  bool _ready = false;
  String? _state;
  String? _city;
  String _fitted = '';

  // Same soft, warm tiles as Al's Driver, so the map sits quietly behind the brand colors.
  static const _soft = ColorFilter.matrix(<double>[
    0.80, 0.18, 0.02, 0, 8, //
    0.05, 0.93, 0.02, 0, 4, //
    0.05, 0.18, 0.77, 0, -4, //
    0, 0, 0, 1, 0,
  ]);

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  _View _view() {
    final located = widget.stores.where((s) => s['lat'] != null && s['lng'] != null);
    final states = _groupBy(located, 'state');
    // A drill-down target that disappeared (store moved, filter changed) falls back a level.
    final state = (_state != null && states.containsKey(_state)) ? _state : (states.length == 1 ? states.keys.first : null);
    if (state == null) {
      final groups = [for (final e in states.entries) _Group(e.key, _stateName(e.key), e.value)]..sort((a, b) => b.netSales.compareTo(a.netSales));
      return _View(_Level.states, groups, const [], states, null, const {}, null);
    }
    final cities = _groupBy(states[state]!, 'city');
    final city = (_city != null && cities.containsKey(_city)) ? _city : (cities.length == 1 ? cities.keys.first : null);
    if (city == null) {
      final groups = [for (final e in cities.entries) _Group(e.key, e.key, e.value)]..sort((a, b) => b.netSales.compareTo(a.netSales));
      return _View(_Level.cities, groups, const [], states, state, cities, null);
    }
    final stores = [...cities[city]!]..sort((a, b) => ((b['netSalesCents'] as num?) ?? 0).compareTo((a['netSalesCents'] as num?) ?? 0));
    return _View(_Level.stores, const [], stores, states, state, cities, city);
  }

  void _fit(_View v, {bool force = false}) {
    if (!_ready || !mounted) return;
    final pts = v.points;
    final key = '${v.level}|${pts.map((p) => '${p.latitude.toStringAsFixed(3)},${p.longitude.toStringAsFixed(3)}').join(';')}';
    if (!force && key == _fitted) return;
    _fitted = key;
    if (pts.isEmpty) return;
    if (pts.length == 1) {
      _map.move(pts.first, switch (v.level) {
        _Level.states => 6,
        _Level.cities => 10,
        _Level.stores => 13.5,
      });
    } else {
      _map.fitCamera(CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.fromLTRB(110, 70, 110, 70), maxZoom: v.level == _Level.stores ? 15 : 11));
    }
  }

  void _go({String? state, String? city}) => setState(() {
    _state = state;
    _city = city;
  });

  void _open(_View v, _Group g) => v.level == _Level.states ? _go(state: g.key) : _go(state: v.state, city: g.key);

  @override
  Widget build(BuildContext context) {
    final v = _view();
    WidgetsBinding.instance.addPostFrameCallback((_) => _fit(v));
    final levelLabel = switch (v.level) {
      _Level.states => 'By state',
      _Level.cities => 'Cities in ${_stateName(v.state!)}',
      _Level.stores => 'Restaurants in ${v.city!.isEmpty ? _stateName(v.state!) : v.city}',
    };
    return Panel(
      title: 'Your stores',
      subtitle: '$levelLabel · ${widget.rangeLabel}',
      trailing: widget.onShowAll == null
          ? null
          : TextButton.icon(onPressed: widget.onShowAll, icon: const Icon(Icons.map_rounded), label: const Text('All stores')),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Breadcrumbs(crumbs: _crumbs(v)),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 820;
              final map = SizedBox(height: wide ? 400 : 300, child: _mapView(v));
              final list = _list(v);
              if (!wide) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [map, const SizedBox(height: 14), list]);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: map),
                  const SizedBox(width: 18),
                  Expanded(
                    flex: 2,
                    child: SizedBox(height: 400, child: SingleChildScrollView(child: list)),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  List<(String, VoidCallback?)> _crumbs(_View v) => [
    if (v.states.length > 1) ('All states', v.state == null ? null : () => _go()),
    if (v.state != null) (_stateName(v.state!), v.city == null || v.cities.length == 1 ? null : () => _go(state: v.state)),
    if (v.city != null && v.city!.isNotEmpty) (v.city!, null),
  ];

  Widget _mapView(_View v) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: Stack(
      children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
            initialCenter: v.points.firstOrNull ?? const LatLng(39.5, -98.35),
            initialZoom: 4,
            minZoom: 3,
            maxZoom: 18,
            backgroundColor: AlsColors.creamDeep,
            // No scroll-wheel zoom: on the web the wheel should keep scrolling the dashboard.
            interactionOptions: const InteractionOptions(
              flags:
                  InteractiveFlag.drag | InteractiveFlag.pinchZoom | InteractiveFlag.doubleTapZoom | InteractiveFlag.flingAnimation | InteractiveFlag.pinchMove,
            ),
            onMapReady: () {
              _ready = true;
              _fit(_view(), force: true);
            },
          ),
          children: [
            ColorFiltered(
              colorFilter: _soft,
              child: TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.alspizza.owner', maxNativeZoom: 19),
            ),
            MarkerLayer(
              markers: v.level == _Level.stores
                  ? [
                      for (final s in v.stores)
                        Marker(
                          point: _pointOf(s),
                          width: 230,
                          height: 86,
                          child: _StorePin(store: s, onTap: () => widget.onOpenStore(s['id'] as String)),
                        ),
                    ]
                  : () {
                      final top = v.groups.map((g) => g.netSales).fold(0, math.max);
                      return [
                        for (final g in v.groups)
                          Marker(
                            point: g.center,
                            width: 170,
                            height: 120,
                            child: _GroupBubble(group: g, share: top == 0 ? 0.5 : g.netSales / top, onTap: () => _open(v, g)),
                          ),
                      ];
                    }(),
            ),
          ],
        ),
        Positioned(
          right: 10,
          bottom: 10,
          child: Column(
            children: [
              _MapButton(icon: Icons.add_rounded, tooltip: 'Zoom in', onTap: () => _map.move(_map.camera.center, _map.camera.zoom + 1)),
              const SizedBox(height: 6),
              _MapButton(icon: Icons.remove_rounded, tooltip: 'Zoom out', onTap: () => _map.move(_map.camera.center, _map.camera.zoom - 1)),
              const SizedBox(height: 6),
              _MapButton(icon: Icons.center_focus_strong_rounded, tooltip: 'Fit to stores', onTap: () => _fit(v, force: true)),
            ],
          ),
        ),
        Positioned(
          left: 8,
          bottom: 8,
          child: GestureDetector(
            onTap: () => launchUrl(Uri.parse('https://www.openstreetmap.org/copyright'), mode: LaunchMode.externalApplication),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(6)),
              child: Text('© OpenStreetMap', style: AlsText.body(10, color: AlsColors.muted)),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _list(_View v) {
    if (v.level == _Level.stores) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in v.stores)
            _Row(
              icon: Icons.storefront_rounded,
              title: _shortName(s['name'] as String? ?? ''),
              subtitle: s['line1'] as String? ?? '',
              netSales: (s['netSalesCents'] as num?)?.toInt() ?? 0,
              orders: (s['orders'] as num?)?.toInt() ?? 0,
              aov: (s['aovCents'] as num?)?.toInt() ?? 0,
              live: (s['inProgress'] as num?)?.toInt() ?? 0,
              paused: s['acceptingOrders'] == false,
              action: 'Open',
              onTap: () => widget.onOpenStore(s['id'] as String),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final g in v.groups)
          _Row(
            icon: v.level == _Level.states ? Icons.map_rounded : Icons.location_city_rounded,
            title: g.label,
            subtitle: [
              '${g.stores.length} ${g.stores.length == 1 ? 'restaurant' : 'restaurants'}',
              if (v.level == _Level.states) '${g.cityCount} ${g.cityCount == 1 ? 'city' : 'cities'}',
            ].join(' · '),
            netSales: g.netSales,
            orders: g.orders,
            aov: g.aov,
            live: g.live,
            onTap: () => _open(v, g),
          ),
      ],
    );
  }
}

class _Breadcrumbs extends StatelessWidget {
  const _Breadcrumbs({required this.crumbs});

  final List<(String, VoidCallback?)> crumbs;

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 4,
    children: [
      for (final (i, (label, onTap)) in crumbs.indexed) ...[
        if (i > 0) const Icon(Icons.chevron_right_rounded, size: 18, color: AlsColors.muted),
        onTap == null
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Text(
                  label,
                  style: AlsText.body(14, weight: FontWeight.w900, color: AlsColors.brown),
                ),
              )
            : InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Text(
                    label,
                    style: AlsText.body(14, weight: FontWeight.w800, color: AlsColors.orangeDeep),
                  ),
                ),
              ),
      ],
    ],
  );
}

/// A state or city on the map: bubble sized by its share of sales, number of restaurants inside.
class _GroupBubble extends StatelessWidget {
  const _GroupBubble({required this.group, required this.share, required this.onTap});

  final _Group group;
  final double share;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final size = 40 + 32 * math.sqrt(share.clamp(0, 1));
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AlsColors.orangeDeep.withValues(alpha: 0.92),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 8, offset: Offset(0, 3))],
            ),
            child: Text('${group.stores.length}', style: AlsText.display(size * 0.4, color: Colors.white)),
          ),
          const SizedBox(height: 4),
          _Label(title: group.label, value: money(group.netSales), live: group.live),
        ],
      ),
    );
  }
}

class _StorePin extends StatelessWidget {
  const _StorePin({required this.store, required this.onTap});

  final Json store;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AlsColors.brown,
            shape: BoxShape.circle,
            border: Border.all(color: AlsColors.cheese, width: 3),
            boxShadow: const [BoxShadow(color: Color(0x50000000), blurRadius: 8, offset: Offset(0, 3))],
          ),
          child: const Icon(Icons.local_pizza_rounded, color: AlsColors.cheese, size: 22),
        ),
        const SizedBox(height: 4),
        _Label(
          title: _shortName(store['name'] as String? ?? ''),
          value: money((store['netSalesCents'] as num?) ?? 0),
          live: (store['inProgress'] as num?)?.toInt() ?? 0,
        ),
      ],
    ),
  );
}

class _Label extends StatelessWidget {
  const _Label({required this.title, required this.value, required this.live});

  final String title;
  final String value;
  final int live;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.95),
      borderRadius: BorderRadius.circular(10),
      boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 6, offset: Offset(0, 2))],
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: AlsText.body(12, weight: FontWeight.w900, color: AlsColors.ink),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          value,
          style: AlsText.body(12, weight: FontWeight.w800, color: AlsColors.orangeDeep),
        ),
        if (live > 0) ...[
          const SizedBox(width: 6),
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(color: AlsColors.success, shape: BoxShape.circle),
          ),
        ],
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.netSales,
    required this.orders,
    required this.aov,
    required this.live,
    required this.onTap,
    this.action,
    this.paused = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final int netSales;
  final int orders;
  final int aov;
  final int live;
  final VoidCallback onTap;
  final String? action;
  final bool paused;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AlsColors.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: AlsColors.orangeDeep),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: AlsText.body(15, weight: FontWeight.w900)),
                        Text(subtitle, style: AlsText.body(12, color: AlsColors.muted)),
                      ],
                    ),
                  ),
                  Text(
                    money(netSales),
                    style: AlsText.body(16, weight: FontWeight.w900, color: AlsColors.ink),
                  ),
                  const SizedBox(width: 4),
                  Icon(action == null ? Icons.chevron_right_rounded : Icons.open_in_new_rounded, color: AlsColors.muted, size: 18),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _Chip('$orders orders'),
                  _Chip('avg ${money(aov)}'),
                  if (live > 0) _Chip('$live in the kitchen now', color: AlsColors.success),
                  if (paused) const _Chip('Paused', color: AlsColors.red),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, {this.color = AlsColors.brownSoft});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
    child: Text(
      text,
      style: AlsText.body(12, weight: FontWeight.w800, color: color),
    ),
  );
}

class _MapButton extends StatelessWidget {
  const _MapButton({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: 20, color: AlsColors.brown),
        ),
      ),
    ),
  );
}

String _shortName(String name) => name.contains('—') ? name.split('—').last.trim() : name;

String _stateName(String code) => _usStates[code.toUpperCase()] ?? (code.isEmpty ? 'Unknown' : code);

const _usStates = {
  'AL': 'Alabama',
  'AK': 'Alaska',
  'AZ': 'Arizona',
  'AR': 'Arkansas',
  'CA': 'California',
  'CO': 'Colorado',
  'CT': 'Connecticut',
  'DE': 'Delaware',
  'DC': 'Washington, D.C.',
  'FL': 'Florida',
  'GA': 'Georgia',
  'HI': 'Hawaii',
  'ID': 'Idaho',
  'IL': 'Illinois',
  'IN': 'Indiana',
  'IA': 'Iowa',
  'KS': 'Kansas',
  'KY': 'Kentucky',
  'LA': 'Louisiana',
  'ME': 'Maine',
  'MD': 'Maryland',
  'MA': 'Massachusetts',
  'MI': 'Michigan',
  'MN': 'Minnesota',
  'MS': 'Mississippi',
  'MO': 'Missouri',
  'MT': 'Montana',
  'NE': 'Nebraska',
  'NV': 'Nevada',
  'NH': 'New Hampshire',
  'NJ': 'New Jersey',
  'NM': 'New Mexico',
  'NY': 'New York',
  'NC': 'North Carolina',
  'ND': 'North Dakota',
  'OH': 'Ohio',
  'OK': 'Oklahoma',
  'OR': 'Oregon',
  'PA': 'Pennsylvania',
  'RI': 'Rhode Island',
  'SC': 'South Carolina',
  'SD': 'South Dakota',
  'TN': 'Tennessee',
  'TX': 'Texas',
  'UT': 'Utah',
  'VT': 'Vermont',
  'VA': 'Virginia',
  'WA': 'Washington',
  'WV': 'West Virginia',
  'WI': 'Wisconsin',
  'WY': 'Wyoming',
  'PR': 'Puerto Rico',
};
