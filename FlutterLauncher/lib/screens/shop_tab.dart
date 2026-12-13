import 'package:material_ui/material_ui.dart';
import '../bridge/launcher_bridge.dart';
import '../theme/rl_tokens.dart';
import '../widgets/glass_widgets.dart';

class _StoreOffer {
  final String title;
  final String subtitle;
  final String price;
  final String tag;
  final Color accent;
  final IconData icon;
  final List<String> perks;

  const _StoreOffer({
    required this.title,
    required this.subtitle,
    required this.price,
    required this.tag,
    required this.accent,
    required this.icon,
    required this.perks,
  });
}

/// AAA Console Split Store: Featured Hero Card (Left) + Package Selector Stack (Right).
class ShopTab extends StatefulWidget {
  const ShopTab({super.key});

  @override
  State<ShopTab> createState() => _ShopTabState();
}

class _ShopTabState extends State<ShopTab> {
  int _selected = 0;

  static const List<_StoreOffer> _offers = [
    _StoreOffer(
      title: 'VIP DIAMOND',
      subtitle: '30 Days Full Roleplay Priority & Boosts',
      price: '\$9.99',
      tag: 'MOST POPULAR',
      accent: RLTokens.accentGold,
      icon: Icons.diamond_rounded,
      perks: [
        '2x Payday & Job Earnings Multiplier',
        'Custom Colored Name & Global Chat Tag',
        '+3 Extra Vehicle Garage Slots',
        'Priority Server Queue Access',
      ],
    ),
    _StoreOffer(
      title: 'STARTER PACK',
      subtitle: 'Fast-Track Your First Week in Los Santos',
      price: '\$4.99',
      tag: 'BEST VALUE',
      accent: RLTokens.accentEmerald,
      icon: Icons.rocket_launch_rounded,
      perks: [
        '\$250,000 In-Game Cash Bonus',
        'Starter Sports Car Dealership Voucher',
        'Custom Phone & Exclusive Outfit Set',
        '7 Days VIP Silver Included',
      ],
    ),
    _StoreOffer(
      title: '1,200 RL COINS',
      subtitle: 'Instant Account Store Balance',
      price: '\$12.00',
      tag: '+20% BONUS',
      accent: RLTokens.accentCyan,
      icon: Icons.monetization_on_rounded,
      perks: [
        'Unlock Custom Weapon Skins & KillFX',
        'Exclusive Outfits & Accessories',
        'Custom License Plates & Tuning',
        'Balance Never Expires on Account',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final active = _offers[_selected];

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'OFFICIAL STORE',
            style: TextStyle(
              color: RLTokens.accentGold,
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.8,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'FEATURED PACKAGES',
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 14),

          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left: Selected Package Spotlight
                Expanded(
                  flex: 12,
                  child: EditorialPanel(
                    padding: const EdgeInsets.all(20),
                    borderRadius: RLTokens.radiusMd,
                    borderColor: active.accent.withValues(alpha: 0.55),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: active.accent.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                active.tag,
                                style: TextStyle(
                                  color: active.accent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.1,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Icon(active.icon, color: active.accent, size: 26),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          active.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          active.subtitle,
                          style: const TextStyle(color: RLTokens.textSecondary, fontSize: 12.5),
                        ),
                        const SizedBox(height: 14),
                        ...active.perks.map(
                          (p) => Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Icon(Icons.check_rounded, color: active.accent, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    p,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12.5,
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
                          children: [
                            Text(
                              active.price,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 26,
                                fontWeight: FontWeight.w900,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const Spacer(),
                            ScaleTap(
                              onTap: () => LauncherBridge.instance.openUrl('https://discord.gg/realliferoleplay'),
                              child: Container(
                                height: 42,
                                padding: const EdgeInsets.symmetric(horizontal: 22),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(RLTokens.radiusSm),
                                ),
                                alignment: Alignment.center,
                                child: const Text(
                                  'GET PACKAGE',
                                  style: TextStyle(
                                    color: RLTokens.textOnLight,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(width: 14),

                // Right: Vertical Package Selector Stack
                Expanded(
                  flex: 8,
                  child: Column(
                    children: List.generate(_offers.length, (i) {
                      final item = _offers[i];
                      final isSel = i == _selected;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(bottom: i < _offers.length - 1 ? 10 : 0),
                          child: ScaleTap(
                            onTap: () => setState(() => _selected = i),
                            child: EditorialPanel(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              borderRadius: RLTokens.radiusMd,
                              color: isSel ? RLTokens.surfaceElevated : RLTokens.surfaceCard,
                              borderColor: isSel ? Colors.white : RLTokens.borderSubtle,
                              child: Row(
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: item.accent.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    alignment: Alignment.center,
                                    child: Icon(item.icon, color: item.accent, size: 20),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        Text(
                                          item.tag,
                                          style: TextStyle(
                                            color: item.accent,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.8,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    item.price,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w900,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
