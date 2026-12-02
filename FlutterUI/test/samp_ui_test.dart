import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:real_life_roleplay/models/samp_models.dart';
import 'package:real_life_roleplay/overlay/dialog_modal.dart';
import 'package:real_life_roleplay/services/samp_controller.dart';

void main() {
  test('parseSampColorSpans handles embedded {RRGGBB} tags', () {
    final spans = parseSampColorSpans('{FF0000}Alert: {FFFFFF}Welcome to Real Life RP');
    expect(spans.length, 2);
    expect(spans[0].text, 'Alert: ');
    expect(spans[0].style?.color, const Color(0xFFFF0000));
    expect(spans[1].text, 'Welcome to Real Life RP');
    expect(spans[1].style?.color, const Color(0xFFFFFFFF));
    expect(stripSampColors('{00FF00}Green'), 'Green');
  });

  test('SampController applies chat, HUD, scoreboard, and dialog events', () {
    final ctrl = SampController();
    ctrl.applyEventJson({'type': 'chat', 'rgba': 0xFFFFFFFF, 'text': 'Hello RP'});
    ctrl.applyEventJson({'type': 'hud', 'visible': true, 'hp': 75, 'armour': 50, 'money': 5000});
    ctrl.applyEventJson({
      'type': 'dialog_show',
      'id': 42,
      'style': 3,
      'title': 'Login',
      'info': 'Enter password',
      'button1': 'Login',
      'button2': 'Quit',
    });

    expect(ctrl.chatLines.length, 1);
    expect(ctrl.hud.hp, 75);
    expect(ctrl.hud.money, 5000);
    expect(ctrl.activeDialog?.id, 42);
    expect(ctrl.activeDialog?.style, 3);
    ctrl.dispose();
  });

  testWidgets('SampDialogModal renders TABLIST_HEADERS and submits selected row', (tester) async {
    int? gotBtn;
    int? gotRow;
    String? gotInput;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SampDialogModal(
            dialog: const SampDialogData(
              id: 7,
              style: 5,
              title: 'Vehicles',
              info: 'Model\tPrice\n{00FF00}Infernus\t\$100,000\nSultan\t\$50,000',
              button1: 'Select',
              button2: 'Cancel',
            ),
            onRespond: ({required buttonId, listItem = -1, input = ''}) {
              gotBtn = buttonId;
              gotRow = listItem;
              gotInput = input;
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Select'));
    await tester.pump();
    expect(gotBtn, 1);
    expect(gotRow, 0);
    expect(gotInput, 'Infernus');
  });
}
