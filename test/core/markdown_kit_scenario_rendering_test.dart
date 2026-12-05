import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/markdown_kit/markdown_kit.dart';

Widget _wrapTest(Widget child) {
  return UiThemeScope(
    theme: UiTheme.dark(),
    child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))),
  );
}

void main() {
  group('AI & Notes scenario / JSON card rendering', () {
    test('recognizes singular scenario, scenario_matrix, and bull/bear JSON', () {
      expect(PerplexityBlockTags.perplexityCards.contains('scenario'), isTrue);
      expect(
        PerplexityBlockTags.perplexityCards.contains('scenario_matrix'),
        isTrue,
      );
      expect(
        PerplexityBlockTags.perplexityCards.contains('scenario_tree'),
        isTrue,
      );

      const String singularKeyJson =
          '{"title": "NIFTY Scenarios", "scenario": [{"scenario": "Bull Case", "probability": 40, "target": "26,000", "summary": "Breakout above resistance."}]}';
      expect(isStructuredPerplexityJson(singularKeyJson), isTrue);

      const String bullBearMapJson =
          '{"title": "NVDA Outlook", "bull": {"target": "\$220", "summary": "AI capex accelerates."}, "bear": {"target": "\$130", "summary": "Margin compression."}}';
      expect(isStructuredPerplexityJson(bullBearMapJson), isTrue);

      // Trailing comma (flexible JSON) must also be detected so notes/AI do not dump raw JSON
      const String trailingCommaJson =
          '{"scenario": [{"scenario": "Base Case", "summary": "Range bound",}],}';
      expect(isStructuredPerplexityJson(trailingCommaJson), isTrue);
    });

    testWidgets(
      'renders singular scenario key and bull/bear map payloads as Scenario Matrix cards instead of raw JSON',
      (WidgetTester tester) async {
        const String markdown = '''
```scenario
{
  "title": "Post-Earnings Scenario Matrix",
  "scenario": [
    {
      "scenario": "Bull Case",
      "probability": 45,
      "target": "\$215",
      "upside": "+18%",
      "summary": "Data-center demand beats guidance."
    },
    {
      "scenario": "Bear Case",
      "probability": 25,
      "target": "\$145",
      "upside": "-16%",
      "summary": "Gross margin compression."
    }
  ]
}
```
''';

        await tester.pumpWidget(_wrapTest(const RichMarkdownPreview(data: markdown)));
        await tester.pumpAndSettle();

        expect(find.text('Post-Earnings Scenario Matrix'), findsOneWidget);
        expect(find.text('Bull Case'), findsWidgets);
        expect(find.text('Data-center demand beats guidance.'), findsOneWidget);
        // Must NOT render raw JSON keys
        expect(find.textContaining('"probability": 45'), findsNothing);
      },
    );

    testWidgets(
      'renders top-level bull/base/bear JSON map as interactive Scenario Matrix card',
      (WidgetTester tester) async {
        const String markdown = '''
```json
{
  "title": "Macro Rate Path",
  "bull": {
    "probability": 35,
    "target": "50 bps cut",
    "summary": "Disinflation continues smoothly."
  },
  "bear": {
    "probability": 25,
    "target": "Higher for longer",
    "summary": "Sticky services inflation."
  }
}
```
''';

        await tester.pumpWidget(_wrapTest(const RichMarkdownPreview(data: markdown)));
        await tester.pumpAndSettle();

        expect(find.text('Macro Rate Path'), findsOneWidget);
        expect(find.text('Bull'), findsWidgets);
        expect(find.text('Disinflation continues smoothly.'), findsOneWidget);
        expect(find.textContaining('"bull"'), findsNothing);
      },
    );
  });
}
