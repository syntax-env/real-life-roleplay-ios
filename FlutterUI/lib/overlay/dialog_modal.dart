import 'package:flutter/material.dart';
import '../models/samp_models.dart';

class SampDialogModal extends StatefulWidget {
  const SampDialogModal({
    super.key,
    required this.dialog,
    required this.onRespond,
  });

  final SampDialogData dialog;
  final void Function({required int buttonId, int listItem, String input}) onRespond;

  @override
  State<SampDialogModal> createState() => _SampDialogModalState();
}

class _SampDialogModalState extends State<SampDialogModal> {
  final _input = TextEditingController();
  int _selectedRow = 0;
  int _lastTappedRow = -1;
  DateTime _lastTap = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _isList => widget.dialog.style == 2 || widget.dialog.style == 4 || widget.dialog.style == 5;
  bool get _isInput => widget.dialog.style == 1 || widget.dialog.style == 3;
  bool get _isPassword => widget.dialog.style == 3;

  late List<String> _rows;
  String? _headerRow;

  @override
  void initState() {
    super.initState();
    _parseRows();
  }

  @override
  void didUpdateWidget(covariant SampDialogModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dialog.id != widget.dialog.id || oldWidget.dialog.info != widget.dialog.info) {
      _input.clear();
      _selectedRow = 0;
      _parseRows();
    }
  }

  void _parseRows() {
    if (!_isList) {
      _rows = const [];
      _headerRow = null;
      return;
    }
    final lines = widget.dialog.info
        .replaceAll('\r\n', '\n')
        .split('\n')
        .where((l) => l.isNotEmpty)
        .toList();
    if (widget.dialog.style == 5 && lines.isNotEmpty) {
      _headerRow = lines.removeAt(0);
    } else {
      _headerRow = null;
    }
    _rows = lines;
  }

  void _submit(int buttonId) {
    if (_isInput) {
      widget.onRespond(buttonId: buttonId, listItem: -1, input: _input.text);
    } else if (_isList) {
      final idx = _selectedRow.clamp(0, _rows.isEmpty ? 0 : _rows.length - 1);
      final raw = _rows.isNotEmpty ? _rows[idx] : '';
      final firstCol = stripSampColors(raw.split('\t').first);
      widget.onRespond(buttonId: buttonId, listItem: idx, input: firstCol);
    } else {
      widget.onRespond(buttonId: buttonId, listItem: -1, input: '');
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black54,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 340),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xF5111622),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xAA2B7FFF)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RichText(
                text: TextSpan(
                  children: parseSampColorSpans(
                    widget.dialog.title.isEmpty ? 'Real Life Roleplay' : widget.dialog.title,
                    baseStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (_headerRow != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: RichText(
                    text: TextSpan(
                      children: parseSampColorSpans(
                        _headerRow!.replaceAll('\t', '   |   '),
                        defaultColor: const Color(0xFF90C4FF),
                        baseStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
              if (_isList)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _rows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white12),
                    itemBuilder: (context, index) {
                      final selected = index == _selectedRow;
                      return InkWell(
                        onTap: () {
                          final now = DateTime.now();
                          if (_lastTappedRow == index &&
                              now.difference(_lastTap).inMilliseconds < 450) {
                            setState(() => _selectedRow = index);
                            _submit(1);
                            return;
                          }
                          setState(() {
                            _selectedRow = index;
                            _lastTappedRow = index;
                            _lastTap = now;
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                          color: selected ? const Color(0x662B7FFF) : Colors.transparent,
                          child: RichText(
                            text: TextSpan(
                              children: parseSampColorSpans(
                                _rows[index].replaceAll('\t', '   |   '),
                                baseStyle: const TextStyle(fontSize: 13),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: RichText(
                      text: TextSpan(
                        children: parseSampColorSpans(
                          widget.dialog.info,
                          baseStyle: const TextStyle(fontSize: 13, height: 1.35),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_isInput) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _input,
                  obscureText: _isPassword,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: Colors.white10,
                    hintText: _isPassword ? 'Enter password...' : 'Enter text...',
                    hintStyle: const TextStyle(color: Colors.white54),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _submit(1),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1A6BFF)),
                      onPressed: () => _submit(1),
                      child: Text(widget.dialog.button1.isEmpty ? 'OK' : widget.dialog.button1),
                    ),
                  ),
                  if (widget.dialog.button2.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _submit(0),
                        child: Text(widget.dialog.button2),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
