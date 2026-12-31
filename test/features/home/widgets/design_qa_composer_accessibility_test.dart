import 'dart:math' as math;

import 'package:Kelivo/core/models/chat_input_data.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/features/home/widgets/chat_input_bar.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/shared/widgets/ios_tactile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/business_test_harness.dart';

double _relativeLuminance(Color color) {
  double channel(double value) => value <= 0.04045
      ? value / 12.92
      : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(color.r) +
      0.7152 * channel(color.g) +
      0.0722 * channel(color.b);
}

double _contrastRatio(Color a, Color b) {
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(b);
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

Widget _harness({
  required TextEditingController controller,
  bool loading = false,
  VoidCallback? onStop,
  String? sendButtonTooltip,
}) {
  final settings = SettingsProvider(createBusinessTestPreferences());
  final assistants = AssistantProvider(
    preferences: createBusinessTestPreferences(),
  );
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: assistants),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: ChatInputBar(
          controller: controller,
          loading: loading,
          onStop: onStop,
          sendButtonTooltip: sendButtonTooltip,
          onSend: (_) async => ChatInputSubmissionResult.sent,
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('composer hint meets AA contrast and uses a readable opacity', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_harness(controller: controller));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    final hintColor = field.decoration?.hintStyle?.color;
    expect(hintColor, isNotNull);
    expect(hintColor!.a, greaterThanOrEqualTo(0.64));
    final cs = Theme.of(tester.element(find.byType(TextField))).colorScheme;
    final blended = Color.alphaBlend(hintColor, cs.surface);
    expect(_contrastRatio(blended, cs.surface), greaterThanOrEqualTo(4.5));
  });

  testWidgets('send button is always labeled and a 48dp target', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_harness(controller: controller));
    await tester.pump();

    Semantics sendSemantics() => tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Send message',
      ),
    );
    expect(sendSemantics().properties.label, 'Send message');
    expect(sendSemantics().properties.enabled, isFalse);
    expect(find.bySemanticsLabel('Send message'), findsOneWidget);

    final sendInk = find
        .ancestor(
          of: find.byIcon(Lucide.ArrowUp),
          matching: find.byType(InkWell),
        )
        .first;
    final sendSize = tester.getSize(sendInk);
    expect(sendSize.width, greaterThanOrEqualTo(48));
    expect(sendSize.height, greaterThanOrEqualTo(48));

    await tester.enterText(find.byType(TextField), 'Hello there');
    await tester.pump();
    expect(sendSemantics().properties.enabled, isTrue);

    final iconButtons = find.descendant(
      of: find.byType(ChatInputBar),
      matching: find.byType(IosIconButton),
    );
    expect(iconButtons, findsWidgets);
    for (final element in iconButtons.evaluate()) {
      final button = element.widget as IosIconButton;
      expect(button.minSize, 48);
      expect(button.semanticLabel ?? button.tooltip, isNotNull);
      final size = tester.getSize(find.byWidget(button));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    semantics.dispose();
  });

  testWidgets('loading composer send control announces Stop at 48dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _harness(controller: controller, loading: true, onStop: () {}),
    );
    await tester.pump();

    final stopSemantics = tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'Stop',
      ),
    );
    expect(stopSemantics.properties.label, 'Stop');
    expect(find.bySemanticsLabel('Stop'), findsOneWidget);

    final stopInk = find
        .ancestor(
          of: find.byKey(const ValueKey('stop')),
          matching: find.byType(InkWell),
        )
        .first;
    final size = tester.getSize(stopInk);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    semantics.dispose();
  });
}
