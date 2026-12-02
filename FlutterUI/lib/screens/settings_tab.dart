import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsTabView extends StatefulWidget {
  const SettingsTabView({
    super.key,
    required this.apiController,
    required this.onSaveApi,
  });

  final TextEditingController apiController;
  final Future<void> Function() onSaveApi;

  @override
  State<SettingsTabView> createState() => _SettingsTabViewState();
}

class _SettingsTabViewState extends State<SettingsTabView> {
  static const _versions = ['0.3.DL-R1', '0.3.7', '0.3.7-R5'];
  static const _fpsSteps = [30, 60, 90, 120];
  static const _chatSteps = [6, 9, 12, 15];

  int _versionIndex = 0;
  int _fpsIndex = 1;
  int _chatIndex = 0;
  bool _voiceChat = true;
  bool _cefEnabled = true;
  bool _fpsDisplay = false;
  bool _systemKeyboard = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _versionIndex = (p.getInt('rlrp.versionIdx') ?? 0).clamp(0, _versions.length - 1);
      _fpsIndex = (p.getInt('rlrp.fpsIdx') ?? 1).clamp(0, _fpsSteps.length - 1);
      _chatIndex = (p.getInt('rlrp.chatIdx') ?? 0).clamp(0, _chatSteps.length - 1);
      _voiceChat = p.getBool('rlrp.voiceChat') ?? true;
      _cefEnabled = p.getBool('rlrp.cefEnabled') ?? true;
      _fpsDisplay = p.getBool('rlrp.fpsDisplay') ?? false;
      _systemKeyboard = p.getBool('rlrp.systemKeyboard') ?? true;
    });
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('rlrp.versionIdx', _versionIndex);
    await p.setInt('rlrp.fpsIdx', _fpsIndex);
    await p.setInt('rlrp.chatIdx', _chatIndex);
    await p.setBool('rlrp.voiceChat', _voiceChat);
    await p.setBool('rlrp.cefEnabled', _cefEnabled);
    await p.setBool('rlrp.fpsDisplay', _fpsDisplay);
    await p.setBool('rlrp.systemKeyboard', _systemKeyboard);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sectionCard(
          title: 'CLIENT & NETWORK',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('SA-MP Protocol', style: TextStyle(fontWeight: FontWeight.w700)),
                  DropdownButton<int>(
                    value: _versionIndex,
                    dropdownColor: const Color(0xFF0F172A),
                    items: List.generate(
                      _versions.length,
                      (i) => DropdownMenuItem(value: i, child: Text(_versions[i])),
                    ),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _versionIndex = v);
                      _save();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: widget.apiController,
                decoration: const InputDecoration(
                  labelText: 'Game Data API URL',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => widget.onSaveApi(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          title: 'PERFORMANCE & HUD',
          child: Column(
            children: [
              _sliderRow(
                label: 'FPS Limit',
                valueText: '${_fpsSteps[_fpsIndex]} FPS',
                value: _fpsIndex.toDouble(),
                max: (_fpsSteps.length - 1).toDouble(),
                onChanged: (v) {
                  setState(() => _fpsIndex = v.round());
                  _save();
                },
              ),
              _sliderRow(
                label: 'Chat Lines',
                valueText: '${_chatSteps[_chatIndex]} lines',
                value: _chatIndex.toDouble(),
                max: (_chatSteps.length - 1).toDouble(),
                onChanged: (v) {
                  setState(() => _chatIndex = v.round());
                  _save();
                },
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: const Color(0xFF38BDF8),
                title: const Text('CEF WebView UI (/binco & overlays)'),
                value: _cefEnabled,
                onChanged: (v) {
                  setState(() => _cefEnabled = v);
                  _save();
                },
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: const Color(0xFF38BDF8),
                title: const Text('Voice Chat'),
                value: _voiceChat,
                onChanged: (v) {
                  setState(() => _voiceChat = v);
                  _save();
                },
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: const Color(0xFF38BDF8),
                title: const Text('Show FPS Counter'),
                value: _fpsDisplay,
                onChanged: (v) {
                  setState(() => _fpsDisplay = v);
                  _save();
                },
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeThumbColor: const Color(0xFF38BDF8),
                title: const Text('System Keyboard'),
                value: _systemKeyboard,
                onChanged: (v) {
                  setState(() => _systemKeyboard = v);
                  _save();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sliderRow({
    required String label,
    required String valueText,
    required double value,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(valueText, style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w800)),
          ],
        ),
        Slider(
          value: value,
          min: 0,
          max: max,
          divisions: max.round(),
          activeColor: const Color(0xFF38BDF8),
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _sectionCard({required String title, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}
