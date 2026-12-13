import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../theme/rl_tokens.dart';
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
      accent: RLTokens.accentCyan,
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
      accent: RLTokens.accentEmerald,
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
      accent: RLTokens.accentAmber,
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
          padding: const EdgeInsets.all(18),
          child: GlassPanel(
            padding: const EdgeInsets.all(18),
            borderRadius: RLTokens.radiusLg,
            tint: const Color(0xE60B1120),
            borderColor: item.accent.withValues(alpha: 0.6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: item.accent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(item.icon, color: item.accent, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            '${item.subtitle}  •  ${item.price}',
                            style: const TextStyle(color: RLTokens.textSecondary, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ...item.perks.map(
                  (p) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3.5),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_rounded, color: item.accent, size: 15),
                        const SizedBox(width: 8),
                        Text(p, style: const TextStyle(color: Colors.white, fontSize: 13)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                ScaleTap(
                  onTap: () {
                    Navigator.of(context).pop();
                    LauncherBridge.instance.openUrl('https://discord.gg/realliferoleplay');
                  },
                  child: Container(
                    width: double.infinity,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      'OPEN STORE IN BROWSER',
                      style: TextStyle(
                        color: RLTokens.textOnLight,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.9,
                      ),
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
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Text(
                'FEATURED STORE PACKAGES',
                style: TextStyle(
                  color: RLTokens.textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.4,
                ),
              ),
              Spacer(),
              Text(
                'Tap any card for details',
                style: TextStyle(
                  color: RLTokens.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Row(
              children: _items.map((item) {
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: ScaleTap(
                      onTap: () => _showItemSheet(context, item),
                      child: GlassPanel(
                        padding: const EdgeInsets.all(14),
                        borderRadius: RLTokens.radiusLg,
                        borderColor: item.accent.withValues(alpha: 0.42),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: item.accent.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(
                                      color: item.accent.withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Icon(item.icon, color: item.accent, size: 19),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                                  decoration: BoxDecoration(
                                    color: item.accent.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(RLTokens.radiusPill),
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
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.4,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: RLTokens.textMuted, fontSize: 11),
                            ),
                            const Spacer(),
                            ...item.perks.take(2).map(
                              (p) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  children: [
                                    Icon(Icons.check_rounded, color: item.accent, size: 13),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        p,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: RLTokens.textSecondary,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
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
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: const Text(
                                    'VIEW',
                                    style: TextStyle(
                                      color: RLTokens.textOnLight,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.6,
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
