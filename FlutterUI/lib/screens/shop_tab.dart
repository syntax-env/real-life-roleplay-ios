import 'package:flutter/material.dart';

class _WeaponItem {
  const _WeaponItem({
    required this.name,
    required this.rarity,
    required this.rarityColor,
    required this.description,
    required this.price,
    required this.dmg,
    required this.fireRate,
    required this.accuracy,
    required this.icon,
  });

  final String name;
  final String rarity;
  final Color rarityColor;
  final String description;
  final String price;
  final int dmg;
  final int fireRate;
  final int accuracy;
  final IconData icon;
}

class ShopTabView extends StatefulWidget {
  const ShopTabView({super.key});

  @override
  State<ShopTabView> createState() => _ShopTabViewState();
}

class _ShopTabViewState extends State<ShopTabView> {
  static const _weapons = <_WeaponItem>[
    _WeaponItem(
      name: 'Desert Eagle — Cyber Ice',
      rarity: 'EPIC',
      rarityColor: Color(0xFF38BDF8),
      description: 'Custom 3D Model • Glowing Cyan Trim • Kill Feed Tag',
      price: '\$4.00',
      dmg: 92,
      fireRate: 68,
      accuracy: 86,
      icon: Icons.bolt_rounded,
    ),
    _WeaponItem(
      name: 'AK-47 — Obsidian Gold',
      rarity: 'LEGENDARY',
      rarityColor: Color(0xFFF59E0B),
      description: 'Engraved Gold Receiver • Tactical Stock • VIP Sound',
      price: '\$6.00',
      dmg: 88,
      fireRate: 82,
      accuracy: 78,
      icon: Icons.auto_awesome_rounded,
    ),
    _WeaponItem(
      name: 'M4A1 — Neon Phantom',
      rarity: 'MYTHIC',
      rarityColor: Color(0xFF48DCFF),
      description: 'Holographic Sight • Carbon Stock • Neon Glow Lines',
      price: '\$7.00',
      dmg: 84,
      fireRate: 91,
      accuracy: 93,
      icon: Icons.flare_rounded,
    ),
  ];

  int _selected = 0;

  void _notifyConnectToBuy(BuildContext context, String item) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Connect to server to purchase $item!')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = _weapons[_selected];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0x5538BDF8)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: w.rarityColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: w.rarityColor.withValues(alpha: 0.55)),
                    ),
                    child: Text(
                      w.rarity,
                      style: TextStyle(color: w.rarityColor, fontSize: 11, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const Spacer(),
                  Icon(w.icon, color: w.rarityColor, size: 22),
                ],
              ),
              const SizedBox(height: 10),
              Text(w.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(w.description, style: const TextStyle(color: Colors.white60, fontSize: 12)),
              const SizedBox(height: 14),
              _statBar('DMG', w.dmg, const Color(0xFF38BDF8)),
              const SizedBox(height: 6),
              _statBar('FIRE RATE', w.fireRate, const Color(0xFF48DCFF)),
              const SizedBox(height: 6),
              _statBar('ACCURACY', w.accuracy, const Color(0xFF10B981)),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00A2FF),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () => _notifyConnectToBuy(context, w.name),
                      icon: const Icon(Icons.shopping_cart_outlined, size: 18),
                      label: Text('BUY  ${w.price}', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: List.generate(_weapons.length, (i) {
            final item = _weapons[i];
            final active = i == _selected;
            return Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _selected = i),
                child: Container(
                  margin: EdgeInsets.only(right: i < _weapons.length - 1 ? 8 : 0),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: active ? const Color(0xFF132238) : const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: active ? const Color(0xFF38BDF8) : Colors.white12,
                      width: active ? 1.5 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.rarity,
                        style: TextStyle(color: item.rarityColor, fontSize: 10, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.name.split(' — ').first,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      const SizedBox(height: 2),
                      Text(item.price, style: const TextStyle(color: Colors.white60, fontSize: 11)),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 14),
        _packRow(context, 'VIP GOLD (30 Days)', '\$5.00', '2x Payday • Custom Plate • Priority Queue', const Color(0xFFF59E0B)),
        const SizedBox(height: 8),
        _packRow(context, 'VIP PLATINUM (30 Days)', '\$10.00', '3x Payday • All Binco Skins • Spawn Vehicle', const Color(0xFF38BDF8)),
        const SizedBox(height: 8),
        _packRow(context, 'STARTER CASH PACK', '\$3.00', '\$500,000 In-Game Cash + Instant Delivery', const Color(0xFF10B981)),
      ],
    );
  }

  Widget _statBar(String label, int value, Color color) {
    return Row(
      children: [
        SizedBox(
          width: 78,
          child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: value / 100.0,
              minHeight: 7,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 28,
          child: Text('$value', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
        ),
      ],
    );
  }

  Widget _packRow(BuildContext context, String title, String price, String desc, Color accent) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: accent, fontWeight: FontWeight.w800, fontSize: 14)),
                const SizedBox(height: 3),
                Text(desc, style: const TextStyle(color: Colors.white60, fontSize: 11)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: accent.withValues(alpha: 0.22), foregroundColor: accent),
            onPressed: () => _notifyConnectToBuy(context, title),
            child: Text(price, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}
