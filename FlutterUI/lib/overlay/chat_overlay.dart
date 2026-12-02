import 'package:flutter/material.dart';
import '../models/samp_models.dart';

class ChatOverlay extends StatefulWidget {
  const ChatOverlay({
    super.key,
    required this.lines,
    required this.onSend,
  });

  final List<ChatLine> lines;
  final void Function(String text) onSend;

  @override
  State<ChatOverlay> createState() => _ChatOverlayState();
}

class _ChatOverlayState extends State<ChatOverlay> {
  final _scroll = ScrollController();
  final _input = TextEditingController();
  bool _inputVisible = false;

  @override
  void didUpdateWidget(covariant ChatOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lines.length != oldWidget.lines.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  void _submit() {
    final text = _input.text.trim();
    _input.clear();
    setState(() => _inputVisible = false);
    if (text.isNotEmpty) widget.onSend(text);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: () => setState(() => _inputVisible = !_inputVisible),
          child: Container(
            width: 340,
            height: 150,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.55),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: ListView.builder(
              controller: _scroll,
              itemCount: widget.lines.length,
              itemBuilder: (context, index) {
                final line = widget.lines[index];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: RichText(
                    text: TextSpan(
                      children: parseSampColorSpans(
                        line.text,
                        defaultColor: colorFromSampRgba(line.rgba),
                        baseStyle: const TextStyle(fontSize: 12, height: 1.25),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (_inputVisible)
          Container(
            width: 340,
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xEE0D121D),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF2B7FFF)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    autofocus: true,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: const InputDecoration(
                      hintText: 'Type chat or /command...',
                      hintStyle: TextStyle(color: Colors.white54),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send, color: Color(0xFF2B7FFF), size: 18),
                  onPressed: _submit,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
