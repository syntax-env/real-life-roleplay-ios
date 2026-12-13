import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../widgets/glass_widgets.dart';

class _ShopItem {
  final String title;
  final String subtitle;
  final String price;
  final String badge;
  final Color accent;
  final IconData icon;
  final List<String> perks;

  const _ShopItem({
    required this.title,
    required this.subtitle,
    required this.price,
    required this.badge,
    required this.accent,
    required this.icon,
    required this.perks,
  });
}

class ShopTab extends StatelessWidget {
  const ShopTab({super.key});

  static const List<_ShopItem> _items = [
    _ShopItem(
      title: 'VIP DIAMOND',
      subtitle: '30 Days Full Roleplay Perks',
      price: '\$9.99',
      badge: 'POPULAR',
      accent: Color(0xFF38BDF8),
      icon: Icons.diamond_rounded,
      perks: [
        '2x Payday & Job Earnings',
        'Custom Colored Name & Chat Tag',
        '+3 Extra Vehicle Garage Slots',
        'Priority Server Queue Access',
      ],
    ),
    _ShopItem(
      title: 'STARTER PACK',
      subtitle: 'Fast-Track Your First Week',
      price: '\$4.99',
      badge: 'BEST VALUE',
      accent: Color(0xFF22C55E),
      icon: Icons.rocket_launch_rounded,
      perks: [
        '\$250,000 In-Game Cash Bonus',
        'Starter Sports Car Voucher',
        'Custom Phone & Outfit Set',
        '7 Days VIP Silver Included',
      ],
    ),
    _ShopItem(
      title: '1,200 RL COINS',
      subtitle: 'Instant Store Balance',
      price: '\$12.00',
      badge: '+20% BONUS',
      accent: Color(0xFFF59E0B),
      icon: Icons.monetization_on_rounded,
      perks: [
        'Unlock Custom Weapon Skins',
        'Exclusive Outfits & Accessories',
        'Custom License Plates & Tuning',
        'Never Expires on Account',
      ],
    ),
  ];

  void _showItemSheet(BuildContext context, _ShopItem item) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) {
        return Padding(
          padding: const EdgeInsets.all(16),
          child: GlassPanel(
            padding: const EdgeInsets.all(18),
            borderRadius: 20,
            tint: const Color(0xDD0B1120),
            borderColor: item.accent.withValues(alpha: 0.6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(item.icon, color: item.accent, size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${item.title}  •  ${item.price}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ...item.perks.map(
                  (p) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_rounded, color: item.accent, size: 15),
                        const SizedBox(width: 8),
                        Text(p, style: const TextStyle(color: Colors.white, fontSize: 13)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 42,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      LauncherBridge.instance.openUrl('https://discord.gg/realliferoleplay');
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF0A0E17),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text(
                      'OPEN STORE IN BROWSER',
                      style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'FEATURED STORE PACKAGES',
            style: TextStyle(
              color: Color(0xCCFFFFFF),
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Row(
              children: _items.map((item) {
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: GestureDetector(
                      onTap: () => _showItemSheet(context, item),
                      child: GlassPanel(
                        padding: const EdgeInsets.all(14),
                        borderRadius: 18,
                        borderColor: item.accent.withValues(alpha: 0.45),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: item.accent.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(item.icon, color: item.accent, size: 20),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: item.accent.withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    item.badge,
                                    style: TextStyle(
                                      color: item.accent,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              item.title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.6,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 11),
                            ),
                            const Spacer(),
                            ...item.perks.take(2).map(
                              (p) => Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  '• $p',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Color(0xDDFFFFFF), fontSize: 11),
                                ),
                              ),
                            ),
                            const Spacer(),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  item.price,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'VIEW',
                                    style: TextStyle(
                                      color: Color(0xFF0A0E17),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
